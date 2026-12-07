// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

// Timeline item for one game entry.
//
// A game is one card that sits at its newest entry: when a move, an
// answer or a resignation arrives, the card moves to the bottom with the
// conversation, and every older entry of the same game leaves a one-line
// summary in words ("Sam played column 4"). The card's state is derived
// from the whole entry log by `sipPlayInstanceStateProvider`.
//
// Honest states only: a move the user made reads "Your move: sending"
// while the router has it and then "Waiting for Sam's move". Nothing
// claims the other player received a move or an offer. Withdraw and
// Dismiss remove the game from this phone and send nothing.
//
// Render layer only: every send goes through `handshakeGameActionsProvider`.

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/logging.dart';
import '../../../core/safety/lifecycle_mixin.dart';
import '../../../core/theme.dart';
import '../../../core/widgets/app_bottom_sheet.dart';
import '../../../core/widgets/primary_gradient_button.dart';
import '../../../providers/peer_safety_providers.dart';
import '../../../providers/sip_play_providers.dart';
import '../../../providers/sip_providers.dart';
import '../../../services/haptic_service.dart';
import '../../../services/protocol/sip/play/games/connectfour/c4_payload.dart';
import '../../../services/protocol/sip/play/games/tictactoe/ttt_payload.dart';
import '../../../services/protocol/sip/play/sip_play_constants.dart';
import '../../../services/protocol/sip/play/sip_play_engine.dart';
import '../../../services/protocol/sip/play/sip_play_registry.dart';
import '../../../services/protocol/sip/sip_dm.dart';
import '../providers/handshake_people_providers.dart';
import '../widgets/handshake_send_feedback.dart';
import 'handshake_game_actions.dart';
import 'handshake_game_adapters.dart';
import 'play_status_caption.dart';

class SipPlayBubble extends ConsumerWidget {
  /// Conversation this game belongs to.
  final int sessionTag;

  /// The other player.
  final int peerNodeId;

  /// Wire payload of the history entry this item renders.
  final Uint8List entryPayload;

  /// Time of the history entry this item renders. With [entryPayload]
  /// it identifies the entry in the conversation history.
  final int entryTimestampMs;

  /// Called after the user withdrew or dismissed this game. The game's
  /// entries are already removed from this phone when it runs.
  final VoidCallback? onDismiss;

  const SipPlayBubble({
    super.key,
    required this.sessionTag,
    required this.peerNodeId,
    required this.entryPayload,
    required this.entryTimestampMs,
    this.onDismiss,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final header = parsePlayHeaderForUi(entryPayload);
    if (header == null) {
      AppLogging.sipPlay(
        'BUBBLE_FALLBACK reason=malformedHeader '
        'sessionTag=$sessionTag peer=0x${peerNodeId.toRadixString(16)} '
        'payloadBytes=${entryPayload.length}',
      );
      return const _MalformedFallback();
    }

    ref.watch(sipDmEpochProvider);
    final history = ref.read(sipDmManagerProvider)?.getHistory(sessionTag);
    final placement = HandshakeGamePlacement.locate(
      history: history ?? const [],
      instanceId: header.instanceId,
      entryPayload: entryPayload,
      entryTimestampMs: entryTimestampMs,
    );
    // A game whose offer is gone from this phone (withdrawn, dismissed or
    // deleted) leaves nothing behind.
    if (!placement.offerPresent || placement.self == null) {
      return const SizedBox.shrink();
    }

    if (!SipPlayRegistry.isSupported(header.gameTypeCode)) {
      AppLogging.sipPlay(
        'BUBBLE_FALLBACK reason=unsupportedGame '
        'gameType=0x${header.gameTypeCode.toRadixString(16)} '
        'instance=0x${header.instanceId.toRadixString(16)}',
      );
      return placement.isNewest
          ? const _UnsupportedFallback()
          : const SizedBox.shrink();
    }

    final peerName = ref.watch(handshakeDisplayNameProvider(peerNodeId));
    if (!placement.isNewest) {
      final decoded = decodeHandshakePlayEntry(placement.self!);
      final summary = decoded == null
          ? null
          : handshakeGameEntrySummary(
              context.l10n,
              envelope: decoded.envelope,
              outbound: decoded.direction == SipPlayEntryDirection.outbound,
              peerName: peerName,
            );
      if (summary == null) return const SizedBox.shrink();
      return HandshakeGameSummaryRow(
        text: summary,
        gameTypeCode: header.gameTypeCode,
      );
    }

    final stateKey = (sessionTag: sessionTag, instanceId: header.instanceId);
    final state = ref.watch(sipPlayInstanceStateProvider(stateKey));
    if (state == null) {
      AppLogging.sipPlay(
        'BUBBLE_FALLBACK reason=stateNull sessionTag=$sessionTag '
        'instance=0x${header.instanceId.toRadixString(16)}',
      );
      return const _MalformedFallback();
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!context.mounted) return;
      observeHandshakeGameCue(ref, sessionTag: sessionTag, state: state);
    });

    // A blocked player's game freezes: the router refuses their moves
    // and the protocol drops theirs; the card matches that.
    ref.watch(peerSafetyManagerProvider);
    final peerBlocked = ref
        .read(peerSafetyManagerProvider.notifier)
        .isBlocked(peerNodeId);

    AppLogging.sipPlay(
      'BUBBLE_BUILD sessionTag=$sessionTag '
      'peer=0x${peerNodeId.toRadixString(16)} '
      'instance=0x${state.instanceId.toRadixString(16)} '
      'status=${state.status.name} isLocalTurn=${state.isLocalTurn} '
      'lastAppliedSeq=${state.lastAppliedSeq} peerBlocked=$peerBlocked',
    );

    return _CardFrame(
      timestampMs: entryTimestampMs,
      child: _GameCardBody(
        state: state,
        sessionTag: sessionTag,
        peerName: peerName,
        peerBlocked: peerBlocked,
        offerOutbound: placement.offerOutbound,
        onDismiss: onDismiss,
      ),
    );
  }
}

/// Where one entry sits within its game: whether the game's offer is
/// still on this phone, which entry is the game's newest (the one that
/// shows the card), and the entry itself.
@immutable
class HandshakeGamePlacement {
  const HandshakeGamePlacement._({
    required this.offerPresent,
    required this.offerOutbound,
    required this.self,
    required this.newest,
  });

  final bool offerPresent;
  final bool offerOutbound;
  final SipDmHistoryEntry? self;
  final SipDmHistoryEntry? newest;

  bool get isNewest => self != null && identical(self, newest);

  static HandshakeGamePlacement locate({
    required List<SipDmHistoryEntry> history,
    required int instanceId,
    required Uint8List entryPayload,
    required int entryTimestampMs,
  }) {
    var offerPresent = false;
    var offerOutbound = false;
    SipDmHistoryEntry? self;
    SipDmHistoryEntry? newest;
    for (final entry in history) {
      final decoded = decodeHandshakePlayEntry(entry);
      if (decoded == null || decoded.envelope.instanceId != instanceId) {
        continue;
      }
      if (decoded.envelope.action == SipPlayAction.offer && !offerPresent) {
        offerPresent = true;
        offerOutbound = decoded.direction == SipPlayEntryDirection.outbound;
      }
      newest = entry;
      if (self == null &&
          entry.timestampMs == entryTimestampMs &&
          listEquals(entry.payload, entryPayload)) {
        self = entry;
      }
    }
    return HandshakeGamePlacement._(
      offerPresent: offerPresent,
      offerOutbound: offerOutbound,
      self: self,
      newest: newest,
    );
  }
}

/// Whether the offer that started [instanceId] was sent from this phone.
bool handshakeGameOfferIsOutbound(
  List<SipDmHistoryEntry> history,
  int instanceId,
) {
  for (final entry in history) {
    final decoded = decodeHandshakePlayEntry(entry);
    if (decoded == null ||
        decoded.envelope.instanceId != instanceId ||
        decoded.envelope.action != SipPlayAction.offer) {
      continue;
    }
    return decoded.direction == SipPlayEntryDirection.outbound;
  }
  return false;
}

/// The one line an older game entry leaves in the conversation.
class HandshakeGameSummaryRow extends StatelessWidget {
  const HandshakeGameSummaryRow({
    super.key,
    required this.text,
    required this.gameTypeCode,
  });

  final String text;
  final int gameTypeCode;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppTheme.spacing4),
      child: MergeSemantics(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(handshakeGameIcon(gameTypeCode), color: context.textSecondary),
            const SizedBox(width: AppTheme.spacing8),
            Expanded(
              child: Text(
                text,
                style: context.bodySecondaryStyle?.copyWith(
                  color: context.textSecondary,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CardFrame extends StatelessWidget {
  const _CardFrame({required this.timestampMs, required this.child});

  final int timestampMs;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.symmetric(vertical: AppTheme.spacing6),
      padding: const EdgeInsets.all(AppTheme.spacing12),
      decoration: BoxDecoration(
        color: context.card,
        borderRadius: BorderRadius.circular(AppTheme.radius12),
        border: Border.all(color: context.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          child,
          const SizedBox(height: AppTheme.spacing8),
          Text(
            // The user's locale and 12 or 24 hour preference.
            TimeOfDay.fromDateTime(
              DateTime.fromMillisecondsSinceEpoch(timestampMs),
            ).format(context),
            style: context.bodySmallStyle?.copyWith(
              color: context.textSecondary,
            ),
          ),
        ],
      ),
    );
  }
}

class _GameCardBody extends StatelessWidget {
  const _GameCardBody({
    required this.state,
    required this.sessionTag,
    required this.peerName,
    required this.peerBlocked,
    required this.offerOutbound,
    required this.onDismiss,
  });

  final SipPlayInstanceState state;
  final int sessionTag;
  final String peerName;
  final bool peerBlocked;
  final bool offerOutbound;
  final VoidCallback? onDismiss;

  @override
  Widget build(BuildContext context) {
    final state = this.state;
    if (state is UnsupportedInstanceState) return const _UnsupportedFallback();
    if (state.status == SipPlayInstanceStatus.pendingOffer) {
      return offerOutbound
          ? _OutgoingOfferCard(
              state: state,
              sessionTag: sessionTag,
              peerName: peerName,
              onDismiss: onDismiss,
            )
          : _IncomingOfferCard(
              state: state,
              sessionTag: sessionTag,
              peerName: peerName,
              peerBlocked: peerBlocked,
            );
    }
    return switch (state) {
      TttInstanceState s => _BoardSection<TttInstanceState, TttMove>(
        key: ValueKey<int>(s.instanceId),
        state: s,
        adapter: const TttGameAdapter(),
        sessionTag: sessionTag,
        peerName: peerName,
        peerBlocked: peerBlocked,
        onDismiss: onDismiss,
      ),
      C4InstanceState s => _BoardSection<C4InstanceState, C4Move>(
        key: ValueKey<int>(s.instanceId),
        state: s,
        adapter: const C4GameAdapter(),
        sessionTag: sessionTag,
        peerName: peerName,
        peerBlocked: peerBlocked,
        onDismiss: onDismiss,
      ),
      UnsupportedInstanceState _ => const _UnsupportedFallback(),
    };
  }
}

/// Title row shared by every card: the game's icon and a title that
/// wraps, with an optional 48dp action on the right.
class _CardTitle extends StatelessWidget {
  const _CardTitle({
    required this.gameTypeCode,
    required this.title,
    this.subtitle,
    this.action,
  });

  final int gameTypeCode;
  final String title;
  final String? subtitle;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: AppTheme.spacing2),
          child: ExcludeSemantics(
            child: Icon(
              handshakeGameIcon(gameTypeCode),
              color: context.accentColor,
            ),
          ),
        ),
        const SizedBox(width: AppTheme.spacing8),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: context.titleSmallStyle?.copyWith(
                  color: context.textPrimary,
                ),
              ),
              if (subtitle != null)
                Text(
                  subtitle!,
                  style: context.bodySecondaryStyle?.copyWith(
                    color: context.textSecondary,
                  ),
                ),
            ],
          ),
        ),
        ?action,
      ],
    );
  }
}

/// The user's own offer, waiting for an answer. Withdraw is local.
class _OutgoingOfferCard extends ConsumerWidget {
  const _OutgoingOfferCard({
    required this.state,
    required this.sessionTag,
    required this.peerName,
    required this.onDismiss,
  });

  final SipPlayInstanceState state;
  final int sessionTag;
  final String peerName;
  final VoidCallback? onDismiss;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _CardTitle(
          gameTypeCode: state.gameTypeCode,
          title: l10n.handshakeGameWaitingForAccept(peerName),
          subtitle: handshakeGameName(l10n, state.gameTypeCode),
        ),
        const SizedBox(height: AppTheme.spacing12),
        OutlinedButton(
          onPressed: () {
            ref.read(hapticServiceProvider).trigger(HapticType.light);
            ref
                .read(handshakeGameActionsProvider)
                .removeLocally(
                  sessionTag: sessionTag,
                  instanceId: state.instanceId,
                );
            onDismiss?.call();
          },
          style: OutlinedButton.styleFrom(
            minimumSize: const Size.fromHeight(kMinInteractiveDimension),
            foregroundColor: context.textPrimary,
            side: BorderSide(color: context.border),
          ),
          child: Text(l10n.handshakeGameWithdraw),
        ),
        const SizedBox(height: AppTheme.spacing4),
        Text(
          l10n.handshakeGameWithdrawHint(peerName),
          style: context.bodySmallStyle?.copyWith(color: context.textSecondary),
        ),
      ],
    );
  }
}

/// Someone else's offer: Decline (left) and Accept (right).
class _IncomingOfferCard extends ConsumerStatefulWidget {
  const _IncomingOfferCard({
    required this.state,
    required this.sessionTag,
    required this.peerName,
    required this.peerBlocked,
  });

  final SipPlayInstanceState state;
  final int sessionTag;
  final String peerName;
  final bool peerBlocked;

  @override
  ConsumerState<_IncomingOfferCard> createState() => _IncomingOfferCardState();
}

class _IncomingOfferCardState extends ConsumerState<_IncomingOfferCard>
    with LifecycleSafeMixin {
  /// True while an answer is with the router. Both buttons lock.
  bool _responding = false;

  /// True when the answer in flight is Accept.
  bool _respondingAccept = false;

  /// Why the last answer was refused, with its retry.
  HandshakeNotSentReason? _refusal;
  bool _refusedAccept = false;

  /// Text scale above which the two answers stack.
  static const double _stackAboveScale = 1.5;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final disabled = widget.peerBlocked || _responding;
    final game = handshakeGameName(l10n, widget.state.gameTypeCode);
    final decline = OutlinedButton(
      onPressed: disabled ? null : () => _respond(accept: false),
      style: OutlinedButton.styleFrom(
        minimumSize: const Size.fromHeight(kMinInteractiveDimension),
        foregroundColor: context.textPrimary,
        side: BorderSide(color: context.border),
      ),
      child: Text(l10n.sipPlayOfferDecline),
    );
    final accept = PrimaryGradientButton(
      label: l10n.sipPlayOfferAccept,
      icon: Icons.check,
      isLoading: _responding && _respondingAccept,
      enabled: !disabled,
      onPressed: disabled ? null : () => _respond(accept: true),
    );
    final stacked =
        MediaQuery.textScalerOf(context).scale(1) > _stackAboveScale;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _CardTitle(
          gameTypeCode: widget.state.gameTypeCode,
          title: l10n.handshakeGameIncomingTitle(widget.peerName, game),
        ),
        const SizedBox(height: AppTheme.spacing12),
        if (stacked) ...[
          accept,
          const SizedBox(height: AppTheme.spacing8),
          decline,
        ] else
          Row(
            children: [
              Expanded(child: decline),
              const SizedBox(width: AppTheme.spacing8),
              Expanded(child: accept),
            ],
          ),
        if (_refusal != null) ...[
          const SizedBox(height: AppTheme.spacing8),
          HandshakeNotSentNotice(
            reason: _refusal!,
            onRetry: _refusal == HandshakeNotSentReason.blocked
                ? null
                : () => _respond(accept: _refusedAccept),
          ),
        ],
      ],
    );
  }

  Future<void> _respond({required bool accept}) async {
    if (_responding) return;
    final peerHex = '0x${widget.state.instanceId.toRadixString(16)}';
    AppLogging.sipPlay(
      accept
          ? 'PLAY_ACCEPT_TAP instance=$peerHex'
          : 'PLAY_DECLINE_TAP instance=$peerHex',
    );
    setState(() {
      _responding = true;
      _respondingAccept = accept;
      _refusal = null;
    });
    ref.read(hapticServiceProvider).trigger(HapticType.medium);
    final result = await ref
        .read(handshakeGameActionsProvider)
        .respond(
          sessionTag: widget.sessionTag,
          state: widget.state,
          accept: accept,
        );
    if (!mounted) return;
    if (result.isAccepted) {
      AppLogging.sipPlay(
        accept
            ? 'PLAY_ACCEPT_SUCCESS instance=$peerHex'
            : 'PLAY_DECLINE_SUCCESS instance=$peerHex',
      );
      // The game's state advances and this card is replaced; keep the
      // buttons locked until then.
      return;
    }
    AppLogging.sipPlay(
      accept
          ? 'PLAY_ACCEPT_FAIL reason=${result.reason?.name} instance=$peerHex'
          : 'PLAY_DECLINE_FAIL reason=${result.reason?.name} instance=$peerHex',
    );
    ref.read(hapticServiceProvider).trigger(HapticType.error);
    setState(() {
      _responding = false;
      _refusal = result.reason ?? HandshakeNotSentReason.failed;
      _refusedAccept = accept;
    });
  }
}

/// The board for any game, in play or finished. Game specifics come from
/// [adapter]; this section owns the move being sent, the refusal notice
/// and the Resign and Dismiss actions.
class _BoardSection<S extends SipPlayInstanceState, M extends Object>
    extends ConsumerStatefulWidget {
  const _BoardSection({
    super.key,
    required this.state,
    required this.adapter,
    required this.sessionTag,
    required this.peerName,
    required this.peerBlocked,
    required this.onDismiss,
  });

  final S state;
  final HandshakeGameAdapter<S, M> adapter;
  final int sessionTag;
  final String peerName;
  final bool peerBlocked;
  final VoidCallback? onDismiss;

  @override
  ConsumerState<_BoardSection<S, M>> createState() =>
      _BoardSectionState<S, M>();
}

class _BoardSectionState<S extends SipPlayInstanceState, M extends Object>
    extends ConsumerState<_BoardSection<S, M>>
    with LifecycleSafeMixin {
  static final ButtonStyle _actionStyle = IconButton.styleFrom(
    minimumSize: const Size.square(kMinInteractiveDimension),
  );

  /// The move with the router. It never enters the entry log; it clears
  /// when the router answers or the game's state advances.
  M? _pendingMove;

  /// Locks taps while a move or resignation is with the router.
  bool _interactionLock = false;

  /// Why the last action was refused, and how to retry it.
  HandshakeNotSentReason? _refusal;
  VoidCallback? _retry;

  @override
  void didUpdateWidget(covariant _BoardSection<S, M> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.state.lastAppliedSeq != widget.state.lastAppliedSeq &&
        _pendingMove != null) {
      AppLogging.sipPlay(
        'PLAY_MOVE_RESOLVED '
        'instance=0x${widget.state.instanceId.toRadixString(16)} '
        'seq=${widget.state.lastAppliedSeq}',
      );
      _pendingMove = null;
      _interactionLock = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final state = widget.state;
    final adapter = widget.adapter;
    final active = state.status == SipPlayInstanceStatus.active;
    final declined =
        state.status == SipPlayInstanceStatus.declinedByLocal ||
        state.status == SipPlayInstanceStatus.declinedByRemote;
    final boardEnabled =
        !widget.peerBlocked &&
        active &&
        state.isLocalTurn &&
        _pendingMove == null &&
        !_interactionLock;
    final localWon = adapter.localWon(state);
    final caption = playStatusCaption(
      l10n,
      status: state.status,
      isLocalTurn: state.isLocalTurn,
      localWon: localWon,
      sending: _pendingMove != null,
      peerName: widget.peerName,
    );
    final legend = adapter.legend(l10n, state, widget.peerName);

    Widget? action;
    if (active && !widget.peerBlocked) {
      action = IconButton(
        onPressed: _interactionLock ? null : _confirmResign,
        tooltip: l10n.sipPlayResign,
        style: _actionStyle,
        icon: Icon(Icons.flag_outlined, color: context.errorTextColor),
      );
    } else if (state.isTerminal) {
      action = IconButton(
        onPressed: _dismiss,
        tooltip: l10n.handshakeGameDismiss,
        style: _actionStyle,
        icon: Icon(Icons.close_rounded, color: context.textSecondary),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _CardTitle(
          gameTypeCode: state.gameTypeCode,
          title: handshakeGameName(l10n, state.gameTypeCode),
          action: action,
        ),
        const SizedBox(height: AppTheme.spacing4),
        PlayStatusBanner(
          caption: caption,
          isLocalTurn: active && state.isLocalTurn && _pendingMove == null,
          outcome: playOutcomeStyle(
            context,
            status: state.status,
            localWon: localWon,
          ),
        ),
        if (!declined) ...[
          const SizedBox(height: AppTheme.spacing8),
          adapter.board(
            state: state,
            peerName: widget.peerName,
            enabled: boardEnabled,
            pending: _pendingMove,
            onTarget: _onTarget,
          ),
          if (legend != null) ...[
            const SizedBox(height: AppTheme.spacing4),
            Text(
              legend,
              style: context.bodySmallStyle?.copyWith(
                color: context.textSecondary,
              ),
            ),
          ],
        ],
        if (_refusal != null) ...[
          const SizedBox(height: AppTheme.spacing8),
          HandshakeNotSentNotice(reason: _refusal!, onRetry: _retry),
        ],
      ],
    );
  }

  void _onTarget(int target) {
    final state = widget.state;
    final instanceHex = '0x${state.instanceId.toRadixString(16)}';
    if (_interactionLock || !state.isLocalTurn) {
      AppLogging.sipPlay(
        'PLAY_MOVE_TAP_IGNORED instance=$instanceHex target=$target '
        'lock=$_interactionLock isLocalTurn=${state.isLocalTurn}',
      );
      return;
    }
    final move = widget.adapter.moveAt(state, target);
    if (move == null) {
      AppLogging.sipPlay(
        'PLAY_MOVE_TAP_IGNORED reason=illegal instance=$instanceHex '
        'target=$target',
      );
      return;
    }
    AppLogging.sipPlay(
      'PLAY_MOVE_TAP instance=$instanceHex target=$target pending=true',
    );
    _sendMove(move);
  }

  Future<void> _sendMove(M move) async {
    final state = widget.state;
    setState(() {
      _pendingMove = move;
      _interactionLock = true;
      _refusal = null;
      _retry = null;
    });
    ref.read(hapticServiceProvider).trigger(HapticType.selection);
    final bytes = widget.adapter.encode(move);
    final result = bytes == null
        ? const HandshakeGameSendResult.notSent(HandshakeNotSentReason.failed)
        : await ref
              .read(handshakeGameActionsProvider)
              .move(
                sessionTag: widget.sessionTag,
                state: state,
                movePayload: bytes,
              );
    if (!mounted) return;
    if (result.isAccepted) {
      // The local entry is appended and the card moves to it; the
      // pending move clears when the state advances.
      return;
    }
    AppLogging.sipPlay(
      'move_blocked reason=${result.reason?.name} '
      'instance=0x${state.instanceId.toRadixString(16)}',
    );
    ref.read(hapticServiceProvider).trigger(HapticType.error);
    _refuse(result, () => _sendMove(move));
  }

  void _refuse(HandshakeGameSendResult result, VoidCallback retry) {
    final reason = result.reason ?? HandshakeNotSentReason.failed;
    setState(() {
      _pendingMove = null;
      _interactionLock = false;
      _refusal = reason;
      // Retrying is always the user's tap, and never offered when the
      // person is blocked.
      _retry = reason == HandshakeNotSentReason.blocked ? null : retry;
    });
  }

  Future<void> _confirmResign() async {
    final l10n = context.l10n;
    ref.read(hapticServiceProvider).trigger(HapticType.heavy);
    final confirmed = await AppBottomSheet.showConfirm(
      context: context,
      title: l10n.sipPlayResignConfirmTitle,
      message: l10n.sipPlayResignConfirmBody,
      confirmLabel: l10n.sipPlayResignConfirmAction,
      cancelLabel: l10n.sipPlayResignConfirmCancel,
      isDestructive: true,
    );
    if (confirmed != true || !mounted) return;
    await _sendResign();
  }

  Future<void> _sendResign() async {
    setState(() {
      _interactionLock = true;
      _refusal = null;
      _retry = null;
    });
    final result = await ref
        .read(handshakeGameActionsProvider)
        .resign(sessionTag: widget.sessionTag, state: widget.state);
    if (!mounted) return;
    if (result.isAccepted) return;
    AppLogging.sipPlay(
      'resign_blocked reason=${result.reason?.name} '
      'instance=0x${widget.state.instanceId.toRadixString(16)}',
    );
    _refuse(result, _sendResign);
  }

  void _dismiss() {
    ref.read(hapticServiceProvider).trigger(HapticType.light);
    ref
        .read(handshakeGameActionsProvider)
        .removeLocally(
          sessionTag: widget.sessionTag,
          instanceId: widget.state.instanceId,
        );
    widget.onDismiss?.call();
  }
}

class _MalformedFallback extends StatelessWidget {
  const _MalformedFallback();

  @override
  Widget build(BuildContext context) {
    return _FallbackCard(
      icon: Icons.error_outline,
      title: context.l10n.sipPlayMalformedTitle,
    );
  }
}

class _UnsupportedFallback extends StatelessWidget {
  const _UnsupportedFallback();

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return _FallbackCard(
      icon: Icons.help_outline,
      title: l10n.sipPlayUnsupportedGame,
      body: l10n.sipPlayUnsupportedGameBody,
    );
  }
}

class _FallbackCard extends StatelessWidget {
  const _FallbackCard({required this.icon, required this.title, this.body});

  final IconData icon;
  final String title;
  final String? body;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.symmetric(vertical: AppTheme.spacing6),
      padding: const EdgeInsets.all(AppTheme.spacing12),
      decoration: BoxDecoration(
        color: context.card,
        borderRadius: BorderRadius.circular(AppTheme.radius12),
        border: Border.all(color: context.border),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ExcludeSemantics(child: Icon(icon, color: context.textSecondary)),
          const SizedBox(width: AppTheme.spacing8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: context.titleSmallStyle?.copyWith(
                    color: context.textPrimary,
                  ),
                ),
                if (body != null)
                  Text(
                    body!,
                    style: context.bodySecondaryStyle?.copyWith(
                      color: context.textSecondary,
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
