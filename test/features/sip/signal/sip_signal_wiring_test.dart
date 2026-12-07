// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

// Morse and tune wiring: sends go only through the router, previews and
// replays only through the local synthesiser, and a timeline item reads
// as one node with its decoded text, never the dot-dash pattern.

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:socialmesh/features/sip/signal/sip_signal_bubble.dart';
import 'package:socialmesh/services/protocol/sip/signal/sip_signal_codec.dart';
import 'package:socialmesh/services/protocol/sip/signal/sip_signal_constants.dart';
import 'package:socialmesh/services/protocol/sip/signal/sip_signal_payload.dart';

import '../widgets/handshake_test_harness.dart';

Uint8List _morse(String text) => SipSignalCodec.encodeMorse(
  sequenceId: 1,
  speedWpm: SipSignalConstants.defaultMorseWpm,
  toneInstrument: SipSignalInstrument.sine,
  text: text,
)!;

Uint8List _tune(int notes) => SipSignalCodec.encodePhrase(
  sequenceId: 2,
  instrument: SipSignalInstrument.bell,
  notes: [
    for (var i = 0; i < notes; i++)
      SipSignalNote(midiNote: 60 + i, durationTicks: 18, velocity: 100),
  ],
)!;

void main() {
  final panelSrc = File(
    'lib/features/sip/signal/sip_signal_composer_panel.dart',
  ).readAsStringSync();
  final bubbleSrc = File('lib/features/sip/signal/sip_signal_bubble.dart')
      .readAsStringSync();

  group('send and playback paths', () {
    test('Send routes through the router only', () {
      expect(panelSrc, contains('router.sendSignal('));
      expect(panelSrc, isNot(contains('protocolServiceProvider')));
      expect(panelSrc, isNot(contains('sendSipPacket')));
    });

    test('refusals use the shared Not sent mapping', () {
      expect(panelSrc, contains('handshakeNotSentReasonFor(outcome.error)'));
      expect(panelSrc, isNot(contains('sipDmSessionClosed')));
      expect(panelSrc, isNot(contains('showErrorSnackBar')));
    });

    test('Preview and Replay play on this phone through the synthesiser', () {
      expect(panelSrc, contains('sipSignalSynthServiceProvider'));
      expect(bubbleSrc, contains('sipSignalSynthServiceProvider'));
      expect(bubbleSrc, isNot(contains('sipDmRouterProvider')));
    });

    test('the panel has no nested Tone and Morse switch', () {
      expect(panelSrc, isNot(contains('_SignalSubMode')));
      expect(panelSrc, contains('enum SipSignalComposerKind { morse, tune }'));
    });
  });

  group('timeline item semantics', () {
    testWidgets('Morse reads sender, decoded text and time once', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await tester.pumpWidget(
        testApp(
          SipSignalBubble(
            entryPayload: _morse('SOS'),
            isOutbound: false,
            senderLabel: 'From Sam',
            timeLabel: '2:40pm',
          ),
          overrides: const [],
        ),
      );
      expect(
        find.bySemanticsLabel('From Sam, Morse: SOS, 2:40pm'),
        findsOneWidget,
      );
      // The pattern is visual only.
      expect(find.bySemanticsLabel('... --- ...'), findsNothing);
      expect(find.bySemanticsLabel('Replay'), findsOneWidget);
      semantics.dispose();
    });

    testWidgets('a tune reads its note count', (tester) async {
      final semantics = tester.ensureSemantics();
      await tester.pumpWidget(
        testApp(
          SipSignalBubble(
            entryPayload: _tune(3),
            isOutbound: true,
            senderLabel: 'You',
            timeLabel: '2:41pm',
          ),
          overrides: const [],
        ),
      );
      expect(
        find.bySemanticsLabel('You, tune of 3 notes, 2:41pm'),
        findsOneWidget,
      );
      expect(find.text('Tune'), findsOneWidget);
      semantics.dispose();
    });

    testWidgets('without sender and time the content still has a label', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await tester.pumpWidget(
        testApp(
          SipSignalBubble(entryPayload: _tune(1), isOutbound: false),
          overrides: const [],
        ),
      );
      expect(find.bySemanticsLabel('Tune of 1 note'), findsOneWidget);
      semantics.dispose();
    });

    testWidgets('an unreadable payload shows the fallback', (tester) async {
      await tester.pumpWidget(
        testApp(
          SipSignalBubble(
            entryPayload: Uint8List.fromList(const [0xFF, 0x00]),
            isOutbound: false,
          ),
          overrides: const [],
        ),
      );
      expect(
        find.text('This Morse message or tune cannot be read.'),
        findsOneWidget,
      );
    });

    testWidgets('both kinds lay out at the largest text on a 375pt phone', (
      tester,
    ) async {
      usePhoneSurface(tester);
      for (final payload in [_morse('HELLO WORLD'), _tune(8)]) {
        await tester.pumpWidget(
          testApp(
            SipSignalBubble(
              entryPayload: payload,
              isOutbound: false,
              senderLabel: 'From Sam',
              timeLabel: '2:40pm',
            ),
            overrides: const [],
            textScaler: largestTextScaler,
          ),
        );
        expect(tester.takeException(), isNull);
      }
    });
  });
}
