// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

// Sketch composer for a Handshake conversation. Owns the in-progress
// stroke; the finished strokes live in the parent's draft list so they
// survive the tool tray closing. Every gesture tick re-runs the
// simplifier to find the largest prefix of the stroke that still fits one
// message; anything past it is the dashed overflow tail, dropped when the
// finger lifts. The canvas shows exactly what would be sent.

import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/logging.dart';
import '../../../core/safety/lifecycle_mixin.dart';
import '../../../core/theme.dart';
import '../../../core/widgets/app_bottom_sheet.dart';
import '../../../core/widgets/primary_gradient_button.dart';
import '../../../providers/app_providers.dart';
import '../../../providers/sip_dm_secure_router.dart';
import '../../../services/haptic_service.dart';
import '../../../services/protocol/sip/sip_ink_constants.dart';
import '../../../services/protocol/sip/sip_ink_encoder.dart';
import '../../../services/protocol/sip/sip_ink_payload.dart';
import '../../../services/protocol/sip/sip_ink_simplifier.dart';
import '../conversation/handshake_tool_sends.dart';
import '../conversation/handshake_tool_tray.dart';
import '../widgets/handshake_send_feedback.dart';
import 'sip_ink_canvas.dart';

class SipInkComposer extends ConsumerStatefulWidget {
  /// Active SIP DM session this sketch will be sent to.
  final int sessionTag;

  /// Whether the underlying session is in a state that accepts sends.
  final bool enabled;

  /// Hoisted stroke buffer - the parent passes the same list across
  /// rebuilds and across composer-mode toggles so the sketch draft
  /// survives a switch back to the text tab.
  final List<SipInkRawStroke> draft;

  /// Called whenever [draft] is mutated so the parent re-renders.
  final void Function() onDraftChanged;

  /// Called once a sketch has been successfully sent - the parent
  /// usually scrolls to the latest message.
  final VoidCallback onSent;

  const SipInkComposer({
    super.key,
    required this.sessionTag,
    required this.enabled,
    required this.draft,
    required this.onDraftChanged,
    required this.onSent,
  });

  @override
  ConsumerState<SipInkComposer> createState() => _SipInkComposerState();
}

class _SipInkComposerState extends ConsumerState<SipInkComposer>
    with LifecycleSafeMixin {
  static const int _strokeWidth = 2;
  static const int _canvasSize = SipInkConstants.canvas64;

  /// Raw float points of the in-progress stroke.
  List<({double x, double y})> _activeRaw = const [];

  /// Index of the last point in [_activeRaw] that still fits the
  /// budget. -1 means "no committed prefix yet".
  int _committedBoundary = -1;

  /// Set on the first overflow event of a stroke so the haptic only
  /// fires once per stroke.
  bool _overflowHapticFiredThisStroke = false;

  /// Cached simplifier output for whatever is currently committed
  /// (completed strokes + active prefix up to [_committedBoundary]).
  SipInkSketch? _simplifiedSketch;
  Uint8List? _encodedBytes;

  bool _sending = false;

  /// Why the last send was refused before it left the phone, if it was.
  HandshakeNotSentReason? _notSent;

  /// Largest side of the drawing area; it shrinks to fit narrow sheets.
  static const double _maxCanvasSide = 320;

  @override
  void initState() {
    super.initState();
    _resimplifyCommitted();
  }

  // ---------------------------------------------------------------
  // Simplifier evaluation
  // ---------------------------------------------------------------

  /// Re-run the simplifier on whatever is currently committed.
  /// Drives the live byte/point counters between strokes.
  void _resimplifyCommitted() {
    final committedStrokes = _committedRawStrokes();
    if (committedStrokes.isEmpty) {
      _simplifiedSketch = null;
      _encodedBytes = null;
      return;
    }
    final result = SipInkSimplifier.simplify(
      rawStrokes: committedStrokes,
      canvasSize: _canvasSize,
    );
    if (result.isOk) {
      _simplifiedSketch = result.sketch;
      _encodedBytes = SipInkEncoder.encode(result.sketch!).bytes;
    } else {
      _simplifiedSketch = null;
      _encodedBytes = null;
    }
  }

  /// Build the raw stroke list that's currently committed: the
  /// finalised draft plus the active stroke's committed prefix (when
  /// it has at least 2 points).
  List<SipInkRawStroke> _committedRawStrokes() {
    final committedActiveLen = _committedBoundary + 1;
    if (committedActiveLen < SipInkConstants.minPointsPerStroke) {
      return widget.draft;
    }
    return [
      ...widget.draft,
      SipInkRawStroke(
        width: _strokeWidth,
        points: _activeRaw.sublist(0, committedActiveLen),
      ),
    ];
  }

  /// Try to extend the committed prefix to include all of [_activeRaw].
  /// Updates [_committedBoundary] and the cached simplified state.
  ///
  /// Three outcomes:
  /// 1. Candidate accepted - simplifier kept the in-progress stroke
  ///    in its output. Advance the boundary; cache the sketch.
  /// 2. Candidate dropped (typically a 1-point gesture-start that
  ///    fails the simplifier's `minPointsPerStroke` check) but the
  ///    simplifier otherwise succeeded - boundary stays put, sketch
  ///    is cached. Crucially we do NOT advance the boundary here:
  ///    the dropped candidate's points are NOT in the cached sketch,
  ///    so claiming they're committed would let `_resimplifyCommitted`
  ///    feed them back into the simplifier on the next over-budget
  ///    frame, where they can fail and null out the sketch.
  /// 3. Real failure (`budgetExceeded` / `tooManyStrokes`) - fire
  ///    the medium-impact haptic once per stroke and re-derive the
  ///    simplified state from completed-only strokes. The
  ///    `_overflowHapticFiredThisStroke` flag is the single source of
  ///    truth for "user crossed the budget on this stroke" - both the
  ///    haptic and the red-state UI gate on it, so a candidate drop
  ///    on the first frame can't falsely trip the red banner.
  void _evaluateActiveStroke() {
    final candidate = SipInkRawStroke(width: _strokeWidth, points: _activeRaw);
    final fullResult = SipInkSimplifier.simplify(
      rawStrokes: [...widget.draft, candidate],
      canvasSize: _canvasSize,
    );

    final expectedStrokeCount = widget.draft.length + 1;
    final candidateAccepted =
        fullResult.isOk &&
        fullResult.sketch!.strokes.length == expectedStrokeCount;

    if (candidateAccepted) {
      _committedBoundary = _activeRaw.length - 1;
      _simplifiedSketch = fullResult.sketch;
      _encodedBytes = SipInkEncoder.encode(fullResult.sketch!).bytes;
      return;
    }

    if (fullResult.isOk) {
      // Candidate dropped (too short / degenerate). Boundary stays.
      // Counters reflect the completed-only state.
      _simplifiedSketch = fullResult.sketch;
      _encodedBytes = SipInkEncoder.encode(fullResult.sketch!).bytes;
      return;
    }

    final error = fullResult.error;
    final isRealOverflow =
        error == SipInkSimplifyError.budgetExceeded ||
        error == SipInkSimplifyError.tooManyStrokes;

    if (isRealOverflow && !_overflowHapticFiredThisStroke) {
      _overflowHapticFiredThisStroke = true;
      ref.read(hapticServiceProvider).trigger(HapticType.medium);
      AppLogging.sipInk(
        'overflow_started raw_points=${_activeRaw.length} '
        'committed_boundary=$_committedBoundary error=${error?.name}',
      );
    }
    _resimplifyCommitted();
  }

  // ---------------------------------------------------------------
  // Stroke gesture handlers (called by SipInkCanvas)
  // ---------------------------------------------------------------

  void _onStrokeStart(({double x, double y}) p) {
    if (_notSent != null) _notSent = null;
    if (widget.draft.length >= SipInkConstants.maxStrokes) {
      // Already at max strokes - gesture is consumed but produces no
      // committed output. Visualise immediately as overflow.
      setState(() {
        _activeRaw = [p];
        _committedBoundary = -1;
        _overflowHapticFiredThisStroke = true;
      });
      ref.read(hapticServiceProvider).trigger(HapticType.medium);
      return;
    }
    setState(() {
      _activeRaw = [p];
      _committedBoundary = -1;
      _overflowHapticFiredThisStroke = false;
      _evaluateActiveStroke();
    });
  }

  void _onStrokeUpdate(({double x, double y}) p) {
    if (_activeRaw.isEmpty) return;
    if (widget.draft.length >= SipInkConstants.maxStrokes) {
      setState(() {
        _activeRaw = [..._activeRaw, p];
      });
      return;
    }
    setState(() {
      _activeRaw = [..._activeRaw, p];
      _evaluateActiveStroke();
    });
  }

  void _onStrokeEnd() {
    setState(() {
      // Single-tap dot: only one raw point was captured. Synthesize a
      // 1-pixel companion so the simplifier (which requires
      // [SipInkConstants.minPointsPerStroke]) keeps it as a 2-point
      // stroke. The painter draws a 2-point near-zero-length line as
      // a small dot via its rounded stroke caps.
      if (_activeRaw.length == 1 &&
          widget.draft.length < SipInkConstants.maxStrokes) {
        final p = _activeRaw.first;
        final canvasMax = (_canvasSize - 1).toDouble();
        final companion = (x: p.x + 1 <= canvasMax ? p.x + 1 : p.x - 1, y: p.y);
        _activeRaw = [..._activeRaw, companion];
        _evaluateActiveStroke();
      }
      final commitLen = _committedBoundary + 1;
      if (commitLen >= SipInkConstants.minPointsPerStroke &&
          widget.draft.length < SipInkConstants.maxStrokes) {
        widget.draft.add(
          SipInkRawStroke(
            width: _strokeWidth,
            points: List.of(_activeRaw.sublist(0, commitLen)),
          ),
        );
      }
      _activeRaw = const [];
      _committedBoundary = -1;
      _overflowHapticFiredThisStroke = false;
      _resimplifyCommitted();
    });
    widget.onDraftChanged();
  }

  // ---------------------------------------------------------------
  // Toolbar handlers
  // ---------------------------------------------------------------

  void _onUndo() {
    if (widget.draft.isEmpty) return;
    ref.read(hapticServiceProvider).trigger(HapticType.light);
    setState(() {
      widget.draft.removeLast();
      _resimplifyCommitted();
    });
    widget.onDraftChanged();
  }

  Future<void> _onClear() async {
    if (widget.draft.isEmpty && _activeRaw.isEmpty) return;
    final l10n = context.l10n;
    ref.read(hapticServiceProvider).trigger(HapticType.medium);
    final confirmed = await AppBottomSheet.showConfirm(
      context: context,
      title: l10n.handshakeSketchClearTitle,
      message: l10n.handshakeSketchClearBody,
      confirmLabel: l10n.sipInkClear,
      cancelLabel: l10n.commonCancel,
      isDestructive: true,
    );
    if (confirmed != true || !mounted) return;
    setState(() {
      widget.draft.clear();
      _activeRaw = const [];
      _committedBoundary = -1;
      _overflowHapticFiredThisStroke = false;
      _notSent = null;
      _resimplifyCommitted();
    });
    widget.onDraftChanged();
  }

  Future<void> _onSend() async {
    final bytes = _encodedBytes;
    if (bytes == null || _busy) return;
    final haptics = ref.read(hapticServiceProvider);
    if (!ref.read(isLinkConnectedProvider)) {
      haptics.trigger(HapticType.error);
      setState(() => _notSent = HandshakeNotSentReason.notConnected);
      return;
    }

    // Captured before the await: the sheet can close on success, or be
    // closed by the user while the router has the sketch, and the draft
    // and the send state outlive it.
    final navigator = Navigator.of(context);
    final router = ref.read(sipDmRouterProvider);
    final sends = ref.read(handshakeToolSendsProvider.notifier);
    final tag = widget.sessionTag;
    final draft = widget.draft;
    final onDraftChanged = widget.onDraftChanged;
    final sent = List.of(draft);
    if (!sends.begin(tag, HandshakeTool.sketch)) return;

    setState(() {
      _sending = true;
      _notSent = null;
    });
    AppLogging.sipInk(
      'composer_send_attempt tag=0x${tag.toRadixString(16)} '
      'strokes=${_simplifiedSketch?.strokes.length ?? 0} '
      'points=${_simplifiedSketch?.totalPointCount ?? 0} '
      'bytes=${bytes.length}',
    );

    final outcome = await router.sendSketch(sessionTag: tag, inkPayload: bytes);
    sends.end(tag, HandshakeTool.sketch);
    // Only the strokes that went out leave the draft; any drawn since
    // stay.
    if (outcome.isOk) {
      draft.removeWhere((s) => sent.any((t) => identical(s, t)));
      onDraftChanged();
    }

    if (!mounted) return;

    if (!outcome.isOk) {
      haptics.trigger(HapticType.error);
      setState(() {
        _sending = false;
        _notSent = outcome.inkBlockReason != null
            ? HandshakeNotSentReason.unsupported
            : handshakeNotSentReasonFor(outcome.error);
      });
      return;
    }

    haptics.trigger(HapticType.light);
    setState(() {
      _sending = false;
      _activeRaw = const [];
      _committedBoundary = -1;
      _overflowHapticFiredThisStroke = false;
      _resimplifyCommitted();
    });
    widget.onSent();
    // The composer closes its own sheet; onSent must not pop.
    navigator.maybePop();
  }

  static bool _canRetry(HandshakeNotSentReason reason) => switch (reason) {
    HandshakeNotSentReason.blocked ||
    HandshakeNotSentReason.ended ||
    HandshakeNotSentReason.unsupported ||
    HandshakeNotSentReason.tooLong => false,
    _ => true,
  };

  // ---------------------------------------------------------------
  // Build
  // ---------------------------------------------------------------

  /// Slice of the active stroke that doesn't fit - drawn dashed in
  /// red. Includes the boundary point so the line stays connected.
  /// The committed prefix lives in `_simplifiedSketch` (already
  /// rendered by the canvas) so we no longer paint it as raw points.
  List<({double x, double y})> get _activeOverflowSlice {
    if (_committedBoundary >= _activeRaw.length - 1) return const [];
    final start = _committedBoundary < 0 ? 0 : _committedBoundary;
    return _activeRaw.sublist(start);
  }

  /// True only when the simplifier has explicitly rejected the active
  /// stroke for budget reasons on this gesture (`budgetExceeded` /
  /// `tooManyStrokes` - see `_evaluateActiveStroke`). Tracking this
  /// via the haptic flag avoids a false-positive that the geometric
  /// `boundary < activeRaw.length - 1` predicate trips on the first
  /// point of a fresh stroke: the simplifier needs at least
  /// [SipInkConstants.minPointsPerStroke] before it can decide either
  /// way, so during gesture-start the boundary lags behind activeRaw
  /// purely by definition - that's not "over budget".
  bool get _isOverBudget =>
      _overflowHapticFiredThisStroke && _activeRaw.isNotEmpty;

  /// A send from this sheet, or from an earlier one closed while its send
  /// was with the router, is under way.
  bool get _busy =>
      _sending ||
      ref.read(handshakeToolSendsProvider).contains((
        widget.sessionTag,
        HandshakeTool.sketch,
      ));

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final textTheme = Theme.of(context).textTheme;
    // An earlier sheet's send that finishes while this one is open
    // removes the strokes it sent from the shared draft.
    ref.listen<bool>(
      handshakeToolSendsProvider.select(
        (sends) => sends.contains((widget.sessionTag, HandshakeTool.sketch)),
      ),
      (was, now) {
        if (was == true && !now) setState(_resimplifyCommitted);
      },
    );
    final busy = _busy;
    final hasDraft = widget.draft.isNotEmpty;
    final canSend = widget.enabled && _encodedBytes != null;
    final byteCount = _encodedBytes?.length ?? 0;
    final overBudget = _isOverBudget;
    final notSent = _notSent;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(
              AppTheme.spacing16,
              AppTheme.spacing8,
              AppTheme.spacing16,
              AppTheme.spacing8,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Over the limit the words change, so the state is never
                // carried by the border colour alone.
                Semantics(
                  liveRegion: overBudget,
                  child: Text(
                    overBudget
                        ? l10n.sipInkComposerHintOver
                        : l10n.sipInkComposerHint,
                    style: textTheme.bodyMedium?.copyWith(
                      color: overBudget
                          ? context.errorTextColor
                          : context.textSecondary,
                    ),
                  ),
                ),
                const SizedBox(height: AppTheme.spacing12),
                LayoutBuilder(
                  builder: (context, constraints) {
                    final side = constraints.maxWidth < _maxCanvasSide
                        ? constraints.maxWidth
                        : _maxCanvasSide;
                    return Center(
                      child: SizedBox(
                        width: side,
                        height: side,
                        child: SipInkCanvas(
                          simplifiedSketch: _simplifiedSketch,
                          activeOverflow: _activeOverflowSlice,
                          isOverBudget: overBudget,
                          enabled: widget.enabled && !busy,
                          strokeWidth: _strokeWidth,
                          canvasSize: _canvasSize,
                          onStrokeStart: _onStrokeStart,
                          onStrokeUpdate: _onStrokeUpdate,
                          onStrokeEnd: _onStrokeEnd,
                        ),
                      ),
                    );
                  },
                ),
              ],
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(
            AppTheme.spacing16,
            AppTheme.spacing4,
            AppTheme.spacing16,
            AppTheme.spacing8,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              HandshakeFillMeter(
                used: byteCount,
                max: SipInkConstants.maxPayloadBytes,
              ),
              if (notSent != null)
                HandshakeNotSentNotice(
                  reason: notSent,
                  onRetry: _canRetry(notSent) ? () => _onSend() : null,
                ),
              // Clear sits on the far side from Send and asks first.
              OverflowBar(
                alignment: MainAxisAlignment.spaceBetween,
                overflowSpacing: AppTheme.spacing4,
                children: [
                  TextButton.icon(
                    onPressed: (hasDraft || _activeRaw.isNotEmpty) && !busy
                        ? _onClear
                        : null,
                    icon: const Icon(Icons.delete_outline),
                    label: Text(l10n.sipInkClear),
                    style: TextButton.styleFrom(
                      foregroundColor: context.errorTextColor,
                      minimumSize: const Size(0, kMinInteractiveDimension),
                    ),
                  ),
                  OutlinedButton.icon(
                    onPressed: hasDraft && !busy ? _onUndo : null,
                    icon: const Icon(Icons.undo),
                    label: Text(l10n.sipInkUndo),
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(0, kMinInteractiveDimension),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: AppTheme.spacing8),
              PrimaryGradientButton(
                label: l10n.sipInkSend,
                icon: Icons.send_rounded,
                enabled: canSend,
                isLoading: busy,
                onPressed: _onSend,
              ),
            ],
          ),
        ),
      ],
    );
  }
}
