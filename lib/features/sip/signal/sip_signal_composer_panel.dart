// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

// Morse and tune composers for a Handshake conversation. The tool tray
// picks the kind, so neither panel nests a mode switch. Drafts live in
// [sipSignalDraftsProvider] and survive the tray closing. Preview plays
// on this phone only; Send goes through `sipDmRouterProvider.sendSignal`
// so every safety and airtime gate applies, and a refusal reads
// "Not sent: reason" with the draft kept.

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/logging.dart';
import '../../../core/safety/lifecycle_mixin.dart';
import '../../../core/theme.dart';
import '../../../core/widgets/app_bottom_sheet.dart';
import '../../../core/widgets/auto_scroll_text.dart';
import '../../../core/widgets/chip_selector.dart';
import '../../../core/widgets/primary_gradient_button.dart';
import '../../../l10n/app_localizations.dart';
import '../../../providers/app_providers.dart';
import '../../../providers/sip_dm_secure_router.dart';
import '../../../providers/sip_play_providers.dart';
import '../../../services/haptic_service.dart';
import '../../../services/protocol/sip/signal/morse_table.dart';
import '../../../services/protocol/sip/signal/sip_signal_codec.dart';
import '../../../services/protocol/sip/signal/sip_signal_constants.dart';
import '../../../services/protocol/sip/signal/sip_signal_payload.dart';
import '../conversation/handshake_tool_sends.dart';
import '../conversation/handshake_tool_tray.dart';
import '../widgets/handshake_send_feedback.dart';
import 'sip_signal_bubble.dart';
import 'sip_signal_drafts.dart';

/// Which composer the tool tray opened.
enum SipSignalComposerKind { morse, tune }

/// Morse or tune composer for one conversation.
class SipSignalComposerPanel extends ConsumerStatefulWidget {
  const SipSignalComposerPanel({
    super.key,
    required this.sessionTag,
    required this.kind,
    this.onSent,
  });

  final int sessionTag;

  /// Morse or tune; the tool tray chooses.
  final SipSignalComposerKind kind;

  /// Called after a successful send, before the panel pops its route.
  /// Must not pop the route itself.
  final VoidCallback? onSent;

  @override
  ConsumerState<SipSignalComposerPanel> createState() =>
      _SipSignalComposerPanelState();
}

class _SipSignalComposerPanelState extends ConsumerState<SipSignalComposerPanel>
    with LifecycleSafeMixin {
  // Fixed sane defaults: the wire carries speed and timbre, the composer
  // does not offer them.
  static const SipSignalInstrument _morseInstrument = SipSignalInstrument.sine;
  static const int _morseWpm = SipSignalConstants.defaultMorseWpm;

  /// Note length used for every tune note (about 360 ms).
  static const int _tuneNoteTicks = 18;

  /// Short audible chirp when a note key is tapped (about 240 ms).
  static const int _tapChirpTicks = 12;
  static const int _noteVelocity = 100;
  static const int _notesPerOctave = 12;

  /// The text scale above which key rows stack or thin out so labels
  /// keep their size instead of clipping.
  static const double _largeTextScale = 1.4;
  static const double _largestTextScale = 2.2;

  late final TextEditingController _typedController;
  bool _sending = false;
  HandshakeNotSentReason? _notSent;

  @override
  void initState() {
    super.initState();
    final draft = _readDraft();
    _typedController = TextEditingController(text: draft.morseTyped);
    AppLogging.sipSignal(
      'composer_opened tag=0x${widget.sessionTag.toRadixString(16)} '
      'kind=${widget.kind.name}',
    );
  }

  @override
  void dispose() {
    _typedController.dispose();
    super.dispose();
  }

  SipSignalDraft _readDraft() =>
      ref.read(sipSignalDraftsProvider)[widget.sessionTag] ??
      const SipSignalDraft();

  void _updateDraft(SipSignalDraft Function(SipSignalDraft draft) change) {
    ref
        .read(sipSignalDraftsProvider.notifier)
        .update(widget.sessionTag, change);
    if (_notSent != null) setState(() => _notSent = null);
  }

  double _textScale(BuildContext context) =>
      MediaQuery.textScalerOf(context).scale(1);

  HandshakeTool get _tool => widget.kind == SipSignalComposerKind.morse
      ? HandshakeTool.morse
      : HandshakeTool.tune;

  /// A send from this panel, or from an earlier one closed while its send
  /// was with the router, is under way.
  bool get _busy =>
      _sending ||
      ref.read(handshakeToolSendsProvider).contains((widget.sessionTag, _tool));

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    ref.watch(handshakeToolSendsProvider);
    final draft =
        ref.watch(
          sipSignalDraftsProvider.select((drafts) => drafts[widget.sessionTag]),
        ) ??
        const SipSignalDraft();
    final textTheme = Theme.of(context).textTheme;
    final isMorse = widget.kind == SipSignalComposerKind.morse;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(
              AppTheme.spacing16,
              AppTheme.spacing12,
              AppTheme.spacing16,
              AppTheme.spacing12,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  isMorse
                      ? l10n.handshakeMorseSubtitle
                      : l10n.handshakeTuneSubtitle(
                          SipSignalConstants.maxPhraseNotes,
                        ),
                  style: textTheme.bodyMedium?.copyWith(
                    color: context.textSecondary,
                  ),
                ),
                const SizedBox(height: AppTheme.spacing12),
                if (isMorse)
                  _buildMorseBody(context, draft)
                else
                  _buildTuneBody(context, draft),
              ],
            ),
          ),
        ),
        _buildActionBar(context, draft),
      ],
    );
  }

  // ---------------------------------------------------------------
  // Tune
  // ---------------------------------------------------------------

  /// Lowest MIDI note of each octave choice: C3, C4, C5.
  static int _octaveBaseMidi(SipTuneOctave octave) => switch (octave) {
    SipTuneOctave.low => 48,
    SipTuneOctave.middle => 60,
    SipTuneOctave.high => 72,
  };

  Widget _buildTuneBody(BuildContext context, SipSignalDraft draft) {
    final l10n = context.l10n;
    final textTheme = Theme.of(context).textTheme;
    final isFull = draft.tuneNotes.length >= SipSignalConstants.maxPhraseNotes;
    final base = _octaveBaseMidi(draft.tuneOctave);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _DraftBox(
          child: draft.tuneNotes.isEmpty
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      l10n.sipSignalToneEmpty,
                      style: textTheme.bodyMedium?.copyWith(
                        color: context.textSecondary,
                      ),
                    ),
                    const SizedBox(height: AppTheme.spacing4),
                    Text(
                      l10n.sipSignalToneExampleHint,
                      style: textTheme.bodySmall?.copyWith(
                        color: context.textSecondary,
                      ),
                    ),
                    TextButton.icon(
                      onPressed: () => _loadCloseEncountersExample(draft),
                      icon: const Icon(Icons.auto_awesome),
                      label: Text(l10n.sipSignalToneExampleCloseEncounters),
                      style: TextButton.styleFrom(
                        foregroundColor: context.accentTextColor,
                        minimumSize: const Size(0, kMinInteractiveDimension),
                        padding: EdgeInsets.zero,
                      ),
                    ),
                  ],
                )
              : Wrap(
                  spacing: AppTheme.spacing6,
                  runSpacing: AppTheme.spacing4,
                  children: [
                    for (final midi in draft.tuneNotes)
                      _NoteChip(label: midiNoteName(midi)),
                  ],
                ),
        ),
        const SizedBox(height: AppTheme.spacing8),
        Text(
          isFull
              ? l10n.handshakeTuneFull
              : l10n.handshakeTuneCount(
                  draft.tuneNotes.length,
                  SipSignalConstants.maxPhraseNotes,
                ),
          style: textTheme.bodySmall?.copyWith(color: context.textSecondary),
        ),
        const SizedBox(height: AppTheme.spacing12),
        _SectionLabel(text: l10n.handshakeTuneOctaveLabel),
        ChipSelector<SipTuneOctave>(
          fullHeightTargets: true,
          value: draft.tuneOctave,
          alignment: WrapAlignment.start,
          options: [
            ChipOption(
              value: SipTuneOctave.low,
              label: l10n.handshakeTuneOctaveLow,
              color: context.accentColor,
            ),
            ChipOption(
              value: SipTuneOctave.middle,
              label: l10n.handshakeTuneOctaveMiddle,
              color: context.accentColor,
            ),
            ChipOption(
              value: SipTuneOctave.high,
              label: l10n.handshakeTuneOctaveHigh,
              color: context.accentColor,
            ),
          ],
          onChanged: (octave) {
            ref.read(hapticServiceProvider).trigger(HapticType.selection);
            _updateDraft((d) => d.copyWith(tuneOctave: octave));
          },
        ),
        const SizedBox(height: AppTheme.spacing12),
        _buildNoteKeys(context, base: base, enabled: !isFull && !_busy),
        const SizedBox(height: AppTheme.spacing12),
        _SectionLabel(text: l10n.sipSignalToneInstrument),
        ChipSelector<SipSignalInstrument>(
          fullHeightTargets: true,
          value: draft.tuneInstrument,
          alignment: WrapAlignment.start,
          options: [
            for (final instrument in SipSignalInstrument.values)
              ChipOption(
                value: instrument,
                label: instrumentLabel(context, instrument),
                color: context.accentColor,
              ),
          ],
          onChanged: (instrument) {
            ref.read(hapticServiceProvider).trigger(HapticType.selection);
            _updateDraft((d) => d.copyWith(tuneInstrument: instrument));
          },
        ),
      ],
    );
  }

  /// Twelve note keys for the chosen octave. Fewer columns at large text
  /// so a note name never clips inside its key.
  Widget _buildNoteKeys(
    BuildContext context, {
    required int base,
    required bool enabled,
  }) {
    final scale = _textScale(context);
    final columns = scale > _largestTextScale
        ? 2
        : scale > _largeTextScale
        ? 3
        : 4;
    final rows = <Widget>[];
    for (var start = 0; start < _notesPerOctave; start += columns) {
      final end = math.min(start + columns, _notesPerOctave);
      rows.add(
        Padding(
          padding: const EdgeInsets.only(bottom: AppTheme.spacing8),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (var i = start; i < start + columns; i++) ...[
                if (i > start) const SizedBox(width: AppTheme.spacing8),
                Expanded(
                  child: i < end
                      ? _ComposerKey(
                          label: midiNoteName(base + i),
                          semanticLabel: _noteSemanticLabel(
                            context.l10n,
                            base + i,
                          ),
                          enabled: enabled,
                          onTap: () => _onNoteTap(base + i),
                        )
                      : const SizedBox.shrink(),
                ),
              ],
            ],
          ),
        ),
      );
    }
    return Column(children: rows);
  }

  static String _noteSemanticLabel(AppLocalizations l10n, int midi) {
    final name = midiNoteName(midi);
    if (!name.contains('#')) return name;
    final octave = (midi ~/ _notesPerOctave) - 1;
    return l10n.handshakeTuneNoteSharp(name.substring(0, 1), octave);
  }

  void _onNoteTap(int midi) {
    final draft = _readDraft();
    if (draft.tuneNotes.length >= SipSignalConstants.maxPhraseNotes) return;
    ref.read(hapticServiceProvider).trigger(HapticType.selection);
    _updateDraft((d) => d.copyWith(tuneNotes: [...d.tuneNotes, midi]));
    ref
        .read(sipSignalSynthServiceProvider)
        .playToneTap(
          midi: midi,
          instrument: draft.tuneInstrument,
          durationTicks: _tapChirpTicks,
        );
  }

  /// The five-note motif from Close Encounters of the Third Kind, with
  /// the second Do an octave below as in the original score.
  static const List<int> _closeEncountersMidi = [62, 64, 60, 48, 55];

  /// Example note length (about 480 ms), longer than the default so the
  /// motif is recognisable.
  static const int _exampleNoteTicks = 24;

  void _loadCloseEncountersExample(SipSignalDraft draft) {
    ref.read(hapticServiceProvider).trigger(HapticType.medium);
    _updateDraft((d) => d.copyWith(tuneNotes: _closeEncountersMidi));
    AppLogging.sipSignal(
      'tone_example_loaded name=close_encounters '
      'notes=${_closeEncountersMidi.length}',
    );
    ref
        .read(sipSignalSynthServiceProvider)
        .playPhrase(
          SipSignalPhraseBody(
            instrument: draft.tuneInstrument,
            notes: [
              for (final m in _closeEncountersMidi)
                SipSignalNote(
                  midiNote: m,
                  durationTicks: _exampleNoteTicks,
                  velocity: _noteVelocity,
                ),
            ],
          ),
        );
  }

  // ---------------------------------------------------------------
  // Morse
  // ---------------------------------------------------------------

  Widget _buildMorseBody(BuildContext context, SipSignalDraft draft) {
    final l10n = context.l10n;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ChipSelector<SipMorseInput>(
          fullHeightTargets: true,
          value: draft.morseInput,
          alignment: WrapAlignment.start,
          options: [
            ChipOption(
              value: SipMorseInput.tap,
              label: l10n.sipSignalMorseInputTap,
              color: context.accentColor,
            ),
            ChipOption(
              value: SipMorseInput.type,
              label: l10n.sipSignalMorseInputType,
              color: context.accentColor,
            ),
          ],
          onChanged: (input) {
            ref.read(hapticServiceProvider).trigger(HapticType.selection);
            _updateDraft((d) => d.copyWith(morseInput: input));
          },
        ),
        const SizedBox(height: AppTheme.spacing12),
        if (draft.morseInput == SipMorseInput.tap)
          _buildMorseTapBody(context, draft)
        else
          _buildMorseTypeBody(context, draft),
      ],
    );
  }

  Widget _buildMorseTapBody(BuildContext context, SipSignalDraft draft) {
    final l10n = context.l10n;
    final textTheme = Theme.of(context).textTheme;
    final pattern = draft.morseTapped;
    final decoded = MorseTable.decode(pattern);
    final hasInvalid = _hasUnknownSequence(pattern);
    final enabled = !_busy;
    final keyRows = <List<Widget>>[
      [
        _ComposerKey(
          // The glyph is visual only; the key reads as "Dot".
          label: '\u00B7', // lint-allow: hardcoded-string
          semanticLabel: l10n.sipSignalMorseTapDot,
          emphasised: true,
          enabled: enabled,
          onTap: () => _appendTapSymbol('.'),
        ),
        _ComposerKey(
          label: '-', // lint-allow: hardcoded-string
          semanticLabel: l10n.sipSignalMorseTapDash,
          emphasised: true,
          enabled: enabled,
          onTap: () => _appendTapSymbol('-'),
        ),
      ],
      [
        _ComposerKey(
          label: l10n.sipSignalMorseTapLetter,
          semanticLabel: l10n.sipSignalMorseTapLetter,
          enabled: enabled && pattern.isNotEmpty && !pattern.endsWith(' '),
          onTap: _appendTapLetterGap,
        ),
        _ComposerKey(
          label: l10n.sipSignalMorseTapSpace,
          semanticLabel: l10n.sipSignalMorseTapSpace,
          enabled: enabled && pattern.isNotEmpty,
          onTap: _appendTapWordGap,
        ),
        _ComposerKey(
          icon: Icons.backspace_outlined,
          semanticLabel: l10n.handshakeMorseDelete,
          enabled: enabled && pattern.isNotEmpty,
          onTap: _tapBackspace,
        ),
      ],
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _DraftBox(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _SectionLabel(text: l10n.sipSignalMorseTapDecodedLabel),
              Semantics(
                liveRegion: true,
                child: Text(
                  decoded.isEmpty ? l10n.sipSignalMorseTapEmpty : decoded,
                  style: decoded.isEmpty
                      ? textTheme.bodyMedium?.copyWith(
                          color: context.textSecondary,
                        )
                      : textTheme.titleMedium?.copyWith(
                          color: context.textPrimary,
                          fontWeight: FontWeight.w600,
                        ),
                ),
              ),
              if (pattern.isNotEmpty) ...[
                const SizedBox(height: AppTheme.spacing6),
                // The decoded text above is what a screen reader reads;
                // the dot-dash pattern would be read as punctuation.
                ExcludeSemantics(
                  child: Text(
                    pattern,
                    style: textTheme.bodyMedium?.copyWith(
                      color: context.textSecondary,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: AppTheme.spacing12),
        for (final row in keyRows) _KeyRow(keys: row),
        Text(
          l10n.handshakeMorseTapHint,
          style: textTheme.bodySmall?.copyWith(color: context.textSecondary),
        ),
        if (hasInvalid) ...[
          const SizedBox(height: AppTheme.spacing4),
          Text(
            l10n.sipSignalMorseTapInvalidNote,
            style: textTheme.bodySmall?.copyWith(color: context.errorTextColor),
          ),
        ],
      ],
    );
  }

  Widget _buildMorseTypeBody(BuildContext context, SipSignalDraft draft) {
    final l10n = context.l10n;
    final textTheme = Theme.of(context).textTheme;
    final filtered = MorseTable.filtered(draft.morseTyped);
    final hasUnsupported = filtered.length != draft.morseTyped.length;
    final pattern = filtered.isEmpty ? '' : MorseTable.render(filtered);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          controller: _typedController,
          enabled: !_busy,
          maxLength: SipSignalConstants.maxMorseChars,
          textCapitalization: TextCapitalization.characters,
          inputFormatters: [
            FilteringTextInputFormatter.deny(RegExp('[\n\r\t]')),
          ],
          decoration: InputDecoration(
            border: const OutlineInputBorder(),
            hint: AutoScrollText(
              l10n.handshakeMorseTypePlaceholder,
              style: textTheme.bodyLarge?.copyWith(
                color: context.textSecondary,
              ),
            ),
            counterText: '',
          ),
          onChanged: (text) =>
              _updateDraft((d) => d.copyWith(morseTyped: text.toUpperCase())),
        ),
        const SizedBox(height: AppTheme.spacing4),
        Text(
          l10n.handshakeMorseTypeHint,
          style: textTheme.bodySmall?.copyWith(color: context.textSecondary),
        ),
        if (hasUnsupported) ...[
          const SizedBox(height: AppTheme.spacing4),
          Text(
            l10n.handshakeMorseUnsupportedNote,
            style: textTheme.bodySmall?.copyWith(color: context.errorTextColor),
          ),
        ],
        if (pattern.isNotEmpty) ...[
          const SizedBox(height: AppTheme.spacing8),
          _DraftBox(
            child: ExcludeSemantics(
              child: Text(
                pattern,
                style: textTheme.bodyMedium?.copyWith(
                  color: context.textSecondary,
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }

  void _appendTapSymbol(String symbol) {
    ref
        .read(hapticServiceProvider)
        .trigger(symbol == '.' ? HapticType.light : HapticType.medium);
    _updateDraft((d) => d.copyWith(morseTapped: '${d.morseTapped}$symbol'));
  }

  /// Ends the current letter. A pattern that already ends in a gap is
  /// left alone so gaps never double up.
  void _appendTapLetterGap() {
    final pattern = _readDraft().morseTapped;
    if (pattern.isEmpty || pattern.endsWith(' ')) return;
    ref.read(hapticServiceProvider).trigger(HapticType.selection);
    _updateDraft((d) => d.copyWith(morseTapped: '${d.morseTapped} '));
  }

  /// Ends the current word with [MorseTable.wordSeparator], so the
  /// pattern matches what [MorseTable.render] would produce.
  void _appendTapWordGap() {
    final pattern = _readDraft().morseTapped;
    if (pattern.isEmpty) return;
    ref.read(hapticServiceProvider).trigger(HapticType.selection);
    final trimmed = pattern.trimRight();
    _updateDraft(
      (d) => d.copyWith(morseTapped: '$trimmed${MorseTable.wordSeparator}'),
    );
  }

  /// Removes one word gap, one letter gap or one symbol.
  void _tapBackspace() {
    final pattern = _readDraft().morseTapped;
    if (pattern.isEmpty) return;
    ref.read(hapticServiceProvider).trigger(HapticType.selection);
    final cut = pattern.endsWith(MorseTable.wordSeparator)
        ? MorseTable.wordSeparator.length
        : 1;
    _updateDraft(
      (d) =>
          d.copyWith(morseTapped: pattern.substring(0, pattern.length - cut)),
    );
  }

  // ---------------------------------------------------------------
  // Shared actions
  // ---------------------------------------------------------------

  String _morseText(SipSignalDraft draft) => switch (draft.morseInput) {
    SipMorseInput.tap => MorseTable.filtered(
      MorseTable.decode(draft.morseTapped),
    ),
    SipMorseInput.type => MorseTable.filtered(draft.morseTyped),
  };

  bool _hasContent(SipSignalDraft draft) => switch (widget.kind) {
    SipSignalComposerKind.tune => draft.tuneNotes.isNotEmpty,
    SipSignalComposerKind.morse => _morseText(draft).isNotEmpty,
  };

  /// A tapped sequence that is no letter. The decoded text shows it as
  /// `?`, which would otherwise go out as a question mark.
  static bool _hasUnknownSequence(String pattern) =>
      MorseTable.decode(pattern, unknown: '').length !=
      MorseTable.decode(pattern).length;

  /// The Morse entry holds something that would not be sent as shown: an
  /// unknown tapped sequence or a typed character Morse cannot carry.
  static bool _hasUnsendableMorse(SipSignalDraft draft) =>
      switch (draft.morseInput) {
        SipMorseInput.tap => _hasUnknownSequence(draft.morseTapped),
        SipMorseInput.type =>
          MorseTable.filtered(draft.morseTyped).length !=
              draft.morseTyped.length,
      };

  bool _isMorseTooLong(SipSignalDraft draft) =>
      _morseText(draft).length > SipSignalConstants.maxMorseChars;

  /// Send is offered only when exactly what is shown can go out.
  bool _canSend(SipSignalDraft draft) => switch (widget.kind) {
    SipSignalComposerKind.tune => _hasContent(draft),
    SipSignalComposerKind.morse =>
      _hasContent(draft) &&
          !_hasUnsendableMorse(draft) &&
          !_isMorseTooLong(draft),
  };

  /// Clear acts on the entry on screen only, never on the one made the
  /// other way.
  bool _hasAnythingToClear(SipSignalDraft draft) => switch (widget.kind) {
    SipSignalComposerKind.tune => draft.tuneNotes.isNotEmpty,
    SipSignalComposerKind.morse => switch (draft.morseInput) {
      SipMorseInput.tap => draft.morseTapped.isNotEmpty,
      SipMorseInput.type => draft.morseTyped.isNotEmpty,
    },
  };

  Widget _buildActionBar(BuildContext context, SipSignalDraft draft) {
    final l10n = context.l10n;
    final textTheme = Theme.of(context).textTheme;
    final hasContent = _hasContent(draft);
    final isMorse = widget.kind == SipSignalComposerKind.morse;
    final tooLong = isMorse && _isMorseTooLong(draft);
    final busy = _busy;
    final notSent = _notSent;
    return Padding(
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
          if (isMorse)
            Text(
              l10n.handshakeMorseCount(
                _morseText(draft).length,
                SipSignalConstants.maxMorseChars,
              ),
              style: textTheme.bodySmall?.copyWith(
                color: tooLong ? context.errorTextColor : context.textSecondary,
              ),
            ),
          if (notSent != null)
            HandshakeNotSentNotice(
              reason: notSent,
              onRetry: _canRetry(notSent) ? () => _onSend() : null,
            ),
          OverflowBar(
            alignment: MainAxisAlignment.spaceBetween,
            overflowSpacing: AppTheme.spacing4,
            children: [
              TextButton.icon(
                onPressed: _hasAnythingToClear(draft) && !busy
                    ? _onClear
                    : null,
                icon: const Icon(Icons.delete_outline),
                label: Text(l10n.sipSignalActionClear),
                style: TextButton.styleFrom(
                  foregroundColor: context.errorTextColor,
                  minimumSize: const Size(0, kMinInteractiveDimension),
                ),
              ),
              OutlinedButton.icon(
                onPressed: hasContent ? () => _onPreview(draft) : null,
                icon: const Icon(Icons.play_arrow_rounded),
                label: Text(l10n.sipSignalActionPreview),
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(0, kMinInteractiveDimension),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppTheme.spacing8),
          PrimaryGradientButton(
            label: l10n.sipSignalActionSend,
            icon: Icons.send_rounded,
            enabled: _canSend(draft),
            isLoading: busy,
            onPressed: _onSend,
          ),
        ],
      ),
    );
  }

  static bool _canRetry(HandshakeNotSentReason reason) => switch (reason) {
    HandshakeNotSentReason.blocked ||
    HandshakeNotSentReason.ended ||
    HandshakeNotSentReason.unsupported ||
    HandshakeNotSentReason.tooLong => false,
    _ => true,
  };

  Future<void> _onClear() async {
    final l10n = context.l10n;
    final isMorse = widget.kind == SipSignalComposerKind.morse;
    ref.read(hapticServiceProvider).trigger(HapticType.medium);
    final confirmed = await AppBottomSheet.showConfirm(
      context: context,
      title: isMorse
          ? l10n.handshakeMorseClearTitle
          : l10n.handshakeTuneClearTitle,
      message: isMorse
          ? l10n.handshakeMorseClearBody
          : l10n.handshakeTuneClearBody,
      confirmLabel: l10n.sipSignalActionClear,
      cancelLabel: l10n.commonCancel,
      isDestructive: true,
    );
    if (confirmed != true || !mounted) return;
    final drafts = ref.read(sipSignalDraftsProvider.notifier);
    if (widget.kind == SipSignalComposerKind.morse) {
      final input = _readDraft().morseInput;
      drafts.clearMorse(widget.sessionTag, input);
      if (input == SipMorseInput.type) _typedController.clear();
    } else {
      drafts.clearTune(widget.sessionTag);
    }
    setState(() => _notSent = null);
  }

  /// Clears what [sent] carried, and only while the draft still holds it.
  void _clearSent(SipSignalDrafts drafts, SipSignalDraft sent) {
    final tag = widget.sessionTag;
    switch (widget.kind) {
      case SipSignalComposerKind.tune:
        drafts.clearTune(tag, onlyIf: sent.tuneNotes);
      case SipSignalComposerKind.morse:
        final input = sent.morseInput;
        drafts.clearMorse(
          tag,
          input,
          onlyIf: input == SipMorseInput.tap
              ? sent.morseTapped
              : sent.morseTyped,
        );
    }
  }

  void _onPreview(SipSignalDraft draft) {
    ref.read(hapticServiceProvider).trigger(HapticType.medium);
    final synth = ref.read(sipSignalSynthServiceProvider);
    switch (widget.kind) {
      case SipSignalComposerKind.tune:
        synth.playPhrase(_phraseBody(draft));
        AppLogging.sipSignal(
          'preview phrase notes=${draft.tuneNotes.length} '
          'instrument=${draft.tuneInstrument.name}',
        );
      case SipSignalComposerKind.morse:
        synth.playMorse(
          SipSignalMorseBody(
            speedWpm: _morseWpm,
            toneInstrument: _morseInstrument,
            text: _morseText(draft),
          ),
        );
        AppLogging.sipSignal(
          'preview morse chars=${_morseText(draft).length} '
          'input=${draft.morseInput.name}',
        );
    }
  }

  SipSignalPhraseBody _phraseBody(SipSignalDraft draft) => SipSignalPhraseBody(
    instrument: draft.tuneInstrument,
    notes: [
      for (final midi in draft.tuneNotes)
        SipSignalNote(
          midiNote: midi,
          durationTicks: _tuneNoteTicks,
          velocity: _noteVelocity,
        ),
    ],
  );

  Uint8List? _encode(SipSignalDraft draft) {
    final sequenceId = math.Random.secure().nextInt(0x10000);
    switch (widget.kind) {
      case SipSignalComposerKind.tune:
        if (draft.tuneNotes.isEmpty) return null;
        return SipSignalCodec.encodePhrase(
          sequenceId: sequenceId,
          instrument: draft.tuneInstrument,
          notes: _phraseBody(draft).notes,
        );
      case SipSignalComposerKind.morse:
        final text = _morseText(draft);
        if (text.isEmpty) return null;
        return SipSignalCodec.encodeMorse(
          sequenceId: sequenceId,
          speedWpm: _morseWpm,
          toneInstrument: _morseInstrument,
          text: text,
        );
    }
  }

  Future<void> _onSend() async {
    if (_busy) return;
    final draft = _readDraft();
    if (!_canSend(draft)) return;
    final haptics = ref.read(hapticServiceProvider);
    if (!ref.read(isLinkConnectedProvider)) {
      haptics.trigger(HapticType.error);
      setState(() => _notSent = HandshakeNotSentReason.notConnected);
      return;
    }
    final bytes = _encode(draft);
    if (bytes == null) {
      AppLogging.sipSignal('send_blocked reason=encode_failed');
      haptics.trigger(HapticType.error);
      setState(() => _notSent = HandshakeNotSentReason.tooLong);
      return;
    }
    final router = ref.read(sipDmRouterProvider);
    final navigator = Navigator.of(context);
    // Read before the await: the sheet may close while the router has the
    // send, and the draft and the send state outlive it.
    final drafts = ref.read(sipSignalDraftsProvider.notifier);
    final sends = ref.read(handshakeToolSendsProvider.notifier);
    final tag = widget.sessionTag;
    final tool = _tool;
    if (!sends.begin(tag, tool)) return;
    haptics.trigger(HapticType.medium);
    setState(() {
      _sending = true;
      _notSent = null;
    });
    AppLogging.sipSignal(
      'send_attempt kind=${widget.kind.name} bytes=${bytes.length}',
    );
    final outcome = await router.sendSignal(
      sessionTag: tag,
      signalPayload: bytes,
    );
    sends.end(tag, tool);
    if (outcome.isOk) _clearSent(drafts, draft);
    if (!mounted) return;
    if (!outcome.isOk) {
      AppLogging.sipSignal('send_failed reason=${outcome.error?.name}');
      haptics.trigger(HapticType.error);
      setState(() {
        _sending = false;
        _notSent = handshakeNotSentReasonFor(outcome.error);
      });
      return;
    }
    if (_readDraft().morseTyped.isEmpty) _typedController.clear();
    setState(() => _sending = false);
    widget.onSent?.call();
    navigator.maybePop();
  }
}

/// Small uppercase-free label above a group of controls.
class _SectionLabel extends StatelessWidget {
  const _SectionLabel({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: AppTheme.spacing4),
      child: Semantics(
        header: true,
        child: Text(
          text,
          style: Theme.of(context).textTheme.labelLarge
              ?.copyWith(color: context.textSecondary),
        ),
      ),
    );
  }
}

/// Bordered box that shows the current draft.
class _DraftBox extends StatelessWidget {
  const _DraftBox({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(AppTheme.spacing12),
      decoration: BoxDecoration(
        color: context.background,
        borderRadius: BorderRadius.circular(AppTheme.radius8),
        border: Border.all(color: context.textTertiary),
      ),
      child: child,
    );
  }
}

/// A row of equal keys that stacks into a column at large text, so a
/// label never clips inside a key.
class _KeyRow extends StatelessWidget {
  const _KeyRow({required this.keys});

  final List<Widget> keys;

  /// Above this text scale the keys stack.
  static const double _stackAboveScale = 1.6;

  @override
  Widget build(BuildContext context) {
    final stacked =
        MediaQuery.textScalerOf(context).scale(1) > _stackAboveScale;
    if (stacked) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final key in keys)
            Padding(
              padding: const EdgeInsets.only(bottom: AppTheme.spacing8),
              child: key,
            ),
        ],
      );
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: AppTheme.spacing8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (var i = 0; i < keys.length; i++) ...[
            if (i > 0) const SizedBox(width: AppTheme.spacing8),
            Expanded(child: keys[i]),
          ],
        ],
      ),
    );
  }
}

/// One key on the Morse or tune keypad: a labelled button at least 48dp
/// high that grows with the text. The visible glyph is excluded from
/// semantics so the key reads once, by [semanticLabel].
class _ComposerKey extends StatelessWidget {
  const _ComposerKey({
    this.label,
    this.icon,
    required this.semanticLabel,
    required this.onTap,
    this.enabled = true,
    this.emphasised = false,
  });

  final String? label;
  final IconData? icon;
  final String semanticLabel;
  final VoidCallback onTap;
  final bool enabled;
  final bool emphasised;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final fg = !enabled
        ? context.textTertiary
        : emphasised
        ? context.accentTextColor
        : context.textPrimary;
    final borderColour = emphasised
        ? context.accentColor
        : context.textTertiary;
    // Its own node when disabled too, so the label never merges into the
    // panel around it.
    return Semantics(
      container: true,
      button: true,
      enabled: enabled,
      label: semanticLabel,
      excludeSemantics: true,
      onTap: enabled ? onTap : null,
      child: Material(
        color: emphasised
            ? context.accentColor.withValues(alpha: 0.12)
            : context.card,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppTheme.radius10),
          side: BorderSide(color: enabled ? borderColour : context.border),
        ),
        child: InkWell(
          onTap: enabled ? onTap : null,
          borderRadius: BorderRadius.circular(AppTheme.radius10),
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              minHeight: kMinInteractiveDimension,
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: AppTheme.spacing4,
                vertical: AppTheme.spacing8,
              ),
              child: Center(
                child: icon != null
                    ? Icon(icon, color: fg)
                    : Text(
                        label ?? '',
                        textAlign: TextAlign.center,
                        style:
                            (emphasised
                                    ? textTheme.headlineSmall
                                    : textTheme.titleSmall)
                                ?.copyWith(
                                  color: fg,
                                  fontWeight: FontWeight.w600,
                                ),
                      ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// One note in the tune strip.
class _NoteChip extends StatelessWidget {
  const _NoteChip({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppTheme.spacing8,
        vertical: AppTheme.spacing2,
      ),
      decoration: BoxDecoration(
        color: context.accentColor.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(AppTheme.radius8),
      ),
      child: Text(
        label,
        style: Theme.of(context).textTheme.bodyMedium?.copyWith(
          color: context.accentTextColor,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}
