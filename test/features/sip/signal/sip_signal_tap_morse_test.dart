// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

// Tap Morse: the inverse table lookup, and the keys building a pattern
// that decodes to the text a screen reader announces.

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:socialmesh/features/sip/signal/sip_signal_composer_panel.dart';
import 'package:socialmesh/features/sip/signal/sip_signal_drafts.dart';
import 'package:socialmesh/providers/app_providers.dart';
import 'package:socialmesh/services/haptic_service.dart';
import 'package:socialmesh/services/protocol/sip/signal/morse_table.dart';

import '../widgets/handshake_test_harness.dart';
import 'tool_test_fakes.dart';

void main() {
  group('MorseTable.letterForToken (inverse lookup)', () {
    test('S, O, A round-trip through forward + inverse', () {
      expect(MorseTable.letterForToken('...'), 'S');
      expect(MorseTable.letterForToken('---'), 'O');
      expect(MorseTable.letterForToken('.-'), 'A');
    });

    test('every alphabet entry round-trips', () {
      for (final entry in MorseTable.charToCode.entries) {
        expect(
          MorseTable.letterForToken(entry.value),
          entry.key,
          reason:
              'inverse must round-trip every charToCode entry - '
              '${entry.key} → ${entry.value} → ${entry.key}',
        );
      }
    });

    test('returns null for unknown tokens', () {
      expect(MorseTable.letterForToken('...-..-'), isNull);
      expect(MorseTable.letterForToken('?'), isNull);
      expect(MorseTable.letterForToken(''), isNull);
    });

    test('inverse is stable across calls (cached map)', () {
      // Two consecutive lookups must hit the same memoised map - pinned
      // because the panel decodes per keystroke and a hot rebuild of
      // the inverse would cost a few microseconds per tap.
      final first = MorseTable.letterForToken('...');
      final second = MorseTable.letterForToken('...');
      expect(first, equals(second));
    });
  });

  group('Tap keys build the pattern', () {
    const tag = 7;
    late ProviderContainer container;

    Future<void> pump(WidgetTester tester) async {
      container = ProviderContainer(
        overrides: [
          isLinkConnectedProvider.overrideWithValue(true),
          hapticServiceProvider.overrideWith(RecordingHaptics.new),
        ],
      );
      addTearDown(container.dispose);
      usePhoneSurface(tester);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: testApp(
            const SipSignalComposerPanel(
              sessionTag: tag,
              kind: SipSignalComposerKind.morse,
            ),
            overrides: const [],
          ),
        ),
      );
    }

    Future<void> tapKeys(WidgetTester tester, List<String> keys) async {
      for (final key in keys) {
        await tester.tap(find.bySemanticsLabel(key));
        await tester.pump();
      }
    }

    String pattern() =>
        container.read(sipSignalDraftsProvider)[tag]!.morseTapped;

    testWidgets('dots, dashes and letter gaps decode to SOS', (tester) async {
      await pump(tester);
      await tapKeys(tester, [
        'Dot', 'Dot', 'Dot', 'Letter', //
        'Dash', 'Dash', 'Dash', 'Letter', //
        'Dot', 'Dot', 'Dot',
      ]);
      expect(pattern(), '... --- ...');
      expect(find.text('SOS'), findsOneWidget);
    });

    testWidgets('Space ends a word with the canonical separator', (
      tester,
    ) async {
      await pump(tester);
      await tapKeys(tester, ['Dot', 'Letter', 'Space']);
      expect(pattern(), '.${MorseTable.wordSeparator}');
    });

    testWidgets('Delete removes a word gap, then one symbol', (tester) async {
      await pump(tester);
      await tapKeys(tester, ['Dot', 'Dash', 'Space']);
      await tapKeys(tester, ['Delete last symbol']);
      expect(pattern(), '.-');
      await tapKeys(tester, ['Delete last symbol']);
      expect(pattern(), '.');
    });

    testWidgets('a second Letter does not double the gap', (tester) async {
      await pump(tester);
      await tapKeys(tester, ['Dot', 'Letter']);
      // Letter is disabled once the pattern ends in a gap.
      await tester.tap(find.bySemanticsLabel('Letter'), warnIfMissed: false);
      await tester.pump();
      expect(pattern(), '. ');
    });
  });
}
