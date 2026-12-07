// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

// Timeline item for one Morse message or tune. The wire carries notes or
// text, never audio; Replay synthesises it on this phone.

import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/logging.dart';
import '../../../core/theme.dart';
import '../../../providers/sip_play_providers.dart';
import '../../../services/haptic_service.dart';
import '../../../services/protocol/sip/signal/morse_table.dart';
import '../../../services/protocol/sip/signal/sip_signal_codec.dart';
import '../../../services/protocol/sip/signal/sip_signal_constants.dart';
import '../../../services/protocol/sip/signal/sip_signal_payload.dart';

/// Estimated duration of a phrase playback. Mirrors the synth's
/// per-note rendering: each note runs for `durationTicks * tickMs`
/// plus a 40 ms inter-note gap. Pure function - kept inline here so
/// the bubble can disable Replay without coupling to the synth's
/// internals.
Duration _phrasePlaybackDuration(SipSignalPhraseBody phrase) {
  var totalMs = 0;
  for (final note in phrase.notes) {
    totalMs += note.durationTicks * SipSignalConstants.phraseTickMs;
    totalMs += 40; // inter-note gap mirroring _renderPhrase's 0.04 s pad
  }
  // Add a small tail so the button re-enables a touch AFTER the audio
  // tail decays - avoids a perceptible "click before silence" feel.
  return Duration(milliseconds: totalMs + 80);
}

/// Estimated duration of a Morse playback. Sums the unit-times from
/// [morseTimingForText] (dots, dashes, gaps) and converts via
/// `1200 / wpm` ms per unit.
Duration _morsePlaybackDuration(SipSignalMorseBody morse) {
  final unitMs = SipSignalConstants.unitMsForWpm(morse.speedWpm);
  var totalUnits = 0;
  for (final step in morseTimingForText(morse.text)) {
    totalUnits += step.units;
  }
  return Duration(milliseconds: totalUnits * unitMs + 80);
}

/// User-facing label for an instrument code. Centralised so bubble
/// + composer agree on copy.
String instrumentLabel(BuildContext context, SipSignalInstrument instrument) {
  final l10n = context.l10n;
  return switch (instrument) {
    SipSignalInstrument.sine => l10n.sipSignalInstrumentSine,
    SipSignalInstrument.bell => l10n.sipSignalInstrumentBell,
    SipSignalInstrument.pluck => l10n.sipSignalInstrumentPluck,
    SipSignalInstrument.chirp => l10n.sipSignalInstrumentChirp,
  };
}

/// Map a MIDI note (0..127) to a human-readable note name like `C4`.
/// Pure helper - no localisation needed (note names are universal in
/// Western music notation).
String midiNoteName(int midi) {
  const names = [
    'C',
    'C#',
    'D',
    'D#',
    'E',
    'F',
    'F#',
    'G',
    'G#',
    'A',
    'A#',
    'B',
  ];
  if (midi < 0 || midi > 127) return '?';
  // MIDI 60 = C4 by the most common convention used by DAWs.
  final octave = (midi ~/ 12) - 1;
  final pitch = names[midi % 12];
  return '$pitch$octave';
}

/// One Morse message or tune in a Handshake conversation.
///
/// When [senderLabel] and [timeLabel] are given, the content reads as one
/// screen reader node ("From Sam, Morse: SOS, 2:40pm"); the dot-dash
/// pattern is never read. Replay is a separate button and plays on this
/// phone only.
class SipSignalBubble extends ConsumerWidget {
  const SipSignalBubble({
    super.key,
    required this.entryPayload,
    required this.isOutbound,
    this.senderLabel,
    this.timeLabel,
  });

  /// Stored wire payload, decoded on every build (4 to 64 bytes).
  final Uint8List entryPayload;

  /// Outbound items take the accent tint.
  final bool isOutbound;

  /// "From Sam" or "You".
  final String? senderLabel;

  /// Localised time of the item.
  final String? timeLabel;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final result = SipSignalCodec.decode(entryPayload);
    if (!result.isOk) {
      return const _MalformedBubble();
    }
    final env = result.envelope!;
    return Container(
      padding: const EdgeInsets.all(AppTheme.spacing12),
      decoration: BoxDecoration(
        color: isOutbound
            ? context.accentColor.withValues(alpha: 0.12)
            : context.card,
        borderRadius: BorderRadius.circular(AppTheme.radius12),
      ),
      child: switch (env.kind) {
        SipSignalKind.phrase => _PhraseBubbleBody(
          envelope: env,
          semanticLabel: _tuneLabel(context, env.phrase!.notes.length),
        ),
        SipSignalKind.morse => _MorseBubbleBody(
          envelope: env,
          semanticLabel: _morseLabel(context, env.morse!.text),
        ),
      },
    );
  }

  String _tuneLabel(BuildContext context, int notes) {
    final l10n = context.l10n;
    final sender = senderLabel;
    final time = timeLabel;
    if (sender != null && time != null) {
      return l10n.handshakeTuneBubbleLabel(notes, sender, time);
    }
    return l10n.handshakeTuneContent(notes);
  }

  String _morseLabel(BuildContext context, String text) {
    final l10n = context.l10n;
    final sender = senderLabel;
    final time = timeLabel;
    if (sender != null && time != null) {
      return l10n.handshakeMorseBubbleLabel(sender, text, time);
    }
    return l10n.handshakeMorseContent(text);
  }
}

/// Heading row with an icon and a title, shared by both bodies.
class _BubbleHeading extends StatelessWidget {
  const _BubbleHeading({
    required this.icon,
    required this.title,
    this.trailing,
  });

  final IconData icon;
  final String title;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: AppTheme.spacing6,
      runSpacing: AppTheme.spacing4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Icon(icon, color: context.accentTextColor),
        Text(
          title,
          style: Theme.of(context).textTheme.labelLarge
              ?.copyWith(color: context.textSecondary),
        ),
        ?trailing,
      ],
    );
  }
}

class _PhraseBubbleBody extends ConsumerStatefulWidget {
  const _PhraseBubbleBody({
    required this.envelope,
    required this.semanticLabel,
  });

  final SipSignalEnvelope envelope;
  final String semanticLabel;

  @override
  ConsumerState<_PhraseBubbleBody> createState() => _PhraseBubbleBodyState();
}

class _PhraseBubbleBodyState extends ConsumerState<_PhraseBubbleBody> {
  bool _replaying = false;
  Timer? _replayTimer;

  @override
  void dispose() {
    _replayTimer?.cancel();
    super.dispose();
  }

  void _replay() {
    if (_replaying) return;
    final phrase = widget.envelope.phrase!;
    AppLogging.sipSignal(
      'replay phrase seq=0x${widget.envelope.sequenceId.toRadixString(16)}',
    );
    ref.read(hapticServiceProvider).trigger(HapticType.light);
    setState(() => _replaying = true);
    ref.read(sipSignalSynthServiceProvider).playPhrase(phrase);
    _replayTimer?.cancel();
    _replayTimer = Timer(_phrasePlaybackDuration(phrase), () {
      if (!mounted) return;
      setState(() => _replaying = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final phrase = widget.envelope.phrase!;
    final notesLabel = phrase.notes
        .map((n) => midiNoteName(n.midiNote))
        .join(' ');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Semantics(
          container: true,
          label: widget.semanticLabel,
          excludeSemantics: true,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              _BubbleHeading(
                icon: Icons.music_note,
                title: l10n.handshakeTuneBubbleTitle,
                trailing: _InstrumentChipReadout(instrument: phrase.instrument),
              ),
              const SizedBox(height: AppTheme.spacing6),
              Text(
                notesLabel,
                style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                  color: context.textPrimary,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: AppTheme.spacing4),
        _ReplayButton(
          onPressed: _replaying ? null : _replay,
          replaying: _replaying,
          label: l10n.sipSignalReplay,
        ),
      ],
    );
  }
}

class _MorseBubbleBody extends ConsumerStatefulWidget {
  const _MorseBubbleBody({required this.envelope, required this.semanticLabel});

  final SipSignalEnvelope envelope;
  final String semanticLabel;

  @override
  ConsumerState<_MorseBubbleBody> createState() => _MorseBubbleBodyState();
}

class _MorseBubbleBodyState extends ConsumerState<_MorseBubbleBody> {
  bool _replaying = false;
  Timer? _replayTimer;

  @override
  void dispose() {
    _replayTimer?.cancel();
    super.dispose();
  }

  void _replay() {
    if (_replaying) return;
    final morse = widget.envelope.morse!;
    AppLogging.sipSignal(
      'replay morse seq=0x${widget.envelope.sequenceId.toRadixString(16)} '
      'chars=${morse.text.length}',
    );
    ref.read(hapticServiceProvider).trigger(HapticType.light);
    setState(() => _replaying = true);
    ref.read(sipSignalSynthServiceProvider).playMorse(morse);
    _replayTimer?.cancel();
    _replayTimer = Timer(_morsePlaybackDuration(morse), () {
      if (!mounted) return;
      setState(() => _replaying = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final textTheme = Theme.of(context).textTheme;
    final morse = widget.envelope.morse!;
    final pattern = MorseTable.render(morse.text);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        // One node: the decoded text is read once and the dot-dash
        // pattern, which a screen reader would speak as punctuation,
        // is visual only.
        Semantics(
          container: true,
          label: widget.semanticLabel,
          excludeSemantics: true,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              _BubbleHeading(
                icon: Icons.graphic_eq,
                title: l10n.sipSignalBubbleMorseLabel,
              ),
              const SizedBox(height: AppTheme.spacing6),
              Text(
                morse.text,
                style: textTheme.titleMedium?.copyWith(
                  color: context.textPrimary,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: AppTheme.spacing4),
              Text(
                pattern,
                style: textTheme.bodyMedium?.copyWith(
                  color: context.textSecondary,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: AppTheme.spacing4),
        _ReplayButton(
          onPressed: _replaying ? null : _replay,
          replaying: _replaying,
          label: l10n.sipSignalReplay,
        ),
      ],
    );
  }
}

/// Instrument name beside the tune heading. Read as part of the tune.
class _InstrumentChipReadout extends StatelessWidget {
  const _InstrumentChipReadout({required this.instrument});

  final SipSignalInstrument instrument;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppTheme.spacing8,
        vertical: AppTheme.spacing2,
      ),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(AppTheme.radius8),
        border: Border.all(color: context.accentColor),
      ),
      child: Text(
        instrumentLabel(context, instrument),
        style: Theme.of(context).textTheme.labelMedium?.copyWith(
          color: context.accentTextColor,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

/// Replay button shared by tunes and Morse. Disabled while playing so
/// rapid taps do not queue overlapping playback.
class _ReplayButton extends StatelessWidget {
  const _ReplayButton({
    required this.onPressed,
    required this.replaying,
    required this.label,
  });

  final VoidCallback? onPressed;
  final bool replaying;
  final String label;

  @override
  Widget build(BuildContext context) {
    return TextButton.icon(
      onPressed: onPressed,
      icon: replaying
          ? SizedBox(
              width: AppTheme.spacing16,
              height: AppTheme.spacing16,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                valueColor: AlwaysStoppedAnimation<Color>(
                  context.accentTextColor,
                ),
              ),
            )
          : const Icon(Icons.play_arrow_rounded),
      label: Text(label),
      style: TextButton.styleFrom(
        foregroundColor: context.accentTextColor,
        minimumSize: const Size(0, kMinInteractiveDimension),
        padding: const EdgeInsets.symmetric(horizontal: AppTheme.spacing8),
      ),
    );
  }
}

class _MalformedBubble extends StatelessWidget {
  const _MalformedBubble();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(AppTheme.spacing12),
      decoration: BoxDecoration(
        color: context.card,
        borderRadius: BorderRadius.circular(AppTheme.radius12),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.error_outline, color: context.errorTextColor),
          const SizedBox(width: AppTheme.spacing8),
          Expanded(
            child: Text(
              context.l10n.handshakeTuneMalformed,
              style: Theme.of(context).textTheme.bodyMedium
                  ?.copyWith(color: context.textSecondary),
            ),
          ),
        ],
      ),
    );
  }
}
