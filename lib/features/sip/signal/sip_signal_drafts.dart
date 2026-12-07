// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

// Morse and tune drafts per conversation. They live outside the composer
// widget so closing the tool tray and opening it again keeps what the
// user entered; a successful send clears the kind that was sent.

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../services/protocol/sip/signal/sip_signal_constants.dart';

/// How the Morse draft is entered.
enum SipMorseInput { tap, type }

/// Octave shown on the tune keys.
enum SipTuneOctave { low, middle, high }

/// Everything the Morse and tune composers hold for one conversation.
@immutable
class SipSignalDraft {
  const SipSignalDraft({
    this.tuneNotes = const [],
    this.tuneInstrument = SipSignalInstrument.bell,
    this.tuneOctave = SipTuneOctave.middle,
    this.morseInput = SipMorseInput.tap,
    this.morseTapped = '',
    this.morseTyped = '',
  });

  /// MIDI notes of the tune, in order.
  final List<int> tuneNotes;
  final SipSignalInstrument tuneInstrument;
  final SipTuneOctave tuneOctave;
  final SipMorseInput morseInput;

  /// Tapped pattern in the `MorseTable.render` shape.
  final String morseTapped;
  final String morseTyped;

  SipSignalDraft copyWith({
    List<int>? tuneNotes,
    SipSignalInstrument? tuneInstrument,
    SipTuneOctave? tuneOctave,
    SipMorseInput? morseInput,
    String? morseTapped,
    String? morseTyped,
  }) {
    return SipSignalDraft(
      tuneNotes: tuneNotes ?? this.tuneNotes,
      tuneInstrument: tuneInstrument ?? this.tuneInstrument,
      tuneOctave: tuneOctave ?? this.tuneOctave,
      morseInput: morseInput ?? this.morseInput,
      morseTapped: morseTapped ?? this.morseTapped,
      morseTyped: morseTyped ?? this.morseTyped,
    );
  }
}

/// Drafts keyed by conversation session tag. Kept alive for the app
/// session on purpose: the composer is disposed every time the tray
/// closes.
class SipSignalDrafts extends Notifier<Map<int, SipSignalDraft>> {
  @override
  Map<int, SipSignalDraft> build() => const {};

  void update(
    int sessionTag,
    SipSignalDraft Function(SipSignalDraft draft) change,
  ) {
    final current = state[sessionTag] ?? const SipSignalDraft();
    state = {...state, sessionTag: change(current)};
  }

  /// Clears the Morse text after it was sent; the input choice stays.
  void clearMorse(int sessionTag) => update(
    sessionTag,
    (draft) => draft.copyWith(morseTapped: '', morseTyped: ''),
  );

  /// Clears the tune notes after it was sent; instrument and octave stay.
  void clearTune(int sessionTag) =>
      update(sessionTag, (draft) => draft.copyWith(tuneNotes: const []));
}

final sipSignalDraftsProvider =
    NotifierProvider<SipSignalDrafts, Map<int, SipSignalDraft>>(
      SipSignalDrafts.new,
    );
