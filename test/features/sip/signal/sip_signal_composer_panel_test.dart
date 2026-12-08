// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

// Morse and tune composers: layout at the largest text size on a 375pt
// phone, drafts that survive the tray closing, refusals shown as
// "Not sent" with the draft kept, and keys a screen reader reads once.

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:socialmesh/features/sip/signal/sip_signal_composer_panel.dart';
import 'package:socialmesh/features/sip/signal/sip_signal_drafts.dart';
import 'package:socialmesh/providers/app_providers.dart';
import 'package:socialmesh/providers/sip_dm_secure_router.dart';
import 'package:socialmesh/services/haptic_service.dart';

import '../widgets/handshake_test_harness.dart';
import 'tool_test_fakes.dart';

const _tag = 0x42;

void main() {
  late RecordingHaptics haptics;
  ScriptedRouter? router;
  setUp(() => router = null);

  List overrides({bool connected = true}) => [
    isLinkConnectedProvider.overrideWithValue(connected),
    hapticServiceProvider.overrideWith(
      (ref) => haptics = RecordingHaptics(ref),
    ),
    sipDmRouterProvider.overrideWith(
      (ref) => router = ScriptedRouter(ref, airtimeRefusal),
    ),
  ];

  Future<void> pumpPanel(
    WidgetTester tester,
    SipSignalComposerKind kind, {
    TextScaler textScaler = TextScaler.noScaling,
    List? extraOverrides,
    ProviderContainer? container,
  }) async {
    usePhoneSurface(tester);
    await tester.pumpWidget(
      testApp(
        SipSignalComposerPanel(sessionTag: _tag, kind: kind),
        overrides: extraOverrides ?? overrides(),
        textScaler: textScaler,
      ),
    );
    await tester.pump();
  }

  group('largest text size on a 375pt phone', () {
    for (final kind in SipSignalComposerKind.values) {
      testWidgets('${kind.name} lays out without overflow', (tester) async {
        await pumpPanel(tester, kind, textScaler: largestTextScaler);
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('typed Morse lays out without overflow', (tester) async {
      await pumpPanel(
        tester,
        SipSignalComposerKind.morse,
        textScaler: largestTextScaler,
      );
      await tester.tap(find.text('Type'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(tester.takeException(), isNull);
      expect(find.byType(TextField), findsOneWidget);
    });
  });

  group('tap targets on a 375pt phone', () {
    for (final kind in SipSignalComposerKind.values) {
      testWidgets('${kind.name} meets the iOS and Android minimums', (
        tester,
      ) async {
        final semantics = tester.ensureSemantics();
        await pumpPanel(tester, kind);
        await expectLater(tester, meetsGuideline(iOSTapTargetGuideline));
        await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
        semantics.dispose();
      });
    }

    testWidgets('typed Morse meets the iOS and Android minimums', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await pumpPanel(tester, SipSignalComposerKind.morse);
      await tester.tap(find.text('Type'));
      await tester.pump(const Duration(milliseconds: 300));
      await expectLater(tester, meetsGuideline(iOSTapTargetGuideline));
      await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
      semantics.dispose();
    });
  });

  group('Morse keys', () {
    testWidgets('dot and dash read once each, by name', (tester) async {
      final semantics = tester.ensureSemantics();
      await pumpPanel(tester, SipSignalComposerKind.morse);
      expect(find.bySemanticsLabel('Dot'), findsOneWidget);
      expect(find.bySemanticsLabel('Dash'), findsOneWidget);
      // The glyphs are visual only.
      expect(find.bySemanticsLabel('·'), findsNothing);
      expect(
        tester.getSemantics(find.bySemanticsLabel('Dot')),
        containsSemantics(isButton: true, isEnabled: true),
      );
      semantics.dispose();
    });

    testWidgets('each dot and dash gives its own haptic', (tester) async {
      await pumpPanel(tester, SipSignalComposerKind.morse);
      haptics.types.clear();
      await tester.tap(find.bySemanticsLabel('Dot'));
      await tester.tap(find.bySemanticsLabel('Dash'));
      await tester.tap(find.bySemanticsLabel('Dot'));
      await tester.pump();
      expect(haptics.types, [
        HapticType.light,
        HapticType.medium,
        HapticType.light,
      ]);
    });

    testWidgets('Letter and Delete are disabled until there is a pattern', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await pumpPanel(tester, SipSignalComposerKind.morse);
      expect(
        tester.getSemantics(find.bySemanticsLabel('Letter')),
        containsSemantics(isButton: true, isEnabled: false),
      );
      // A disabled key is its own node, the size of the key.
      expect(
        tester.getSemantics(find.bySemanticsLabel('Letter')).rect.height,
        lessThan(100),
      );
      await tester.tap(find.bySemanticsLabel('Dot'));
      await tester.pump();
      expect(
        tester.getSemantics(find.bySemanticsLabel('Letter')),
        containsSemantics(isButton: true, isEnabled: true),
      );
      semantics.dispose();
    });
  });

  group('drafts', () {
    testWidgets('Morse draft survives the panel closing and reopening', (
      tester,
    ) async {
      final container = ProviderContainer(overrides: overrides().cast());
      addTearDown(container.dispose);
      usePhoneSurface(tester);
      Widget host(bool show) => UncontrolledProviderScope(
        container: container,
        child: testApp(
          show
              ? const SipSignalComposerPanel(
                  sessionTag: _tag,
                  kind: SipSignalComposerKind.morse,
                )
              : const SizedBox.shrink(),
          overrides: const [],
        ),
      );
      await tester.pumpWidget(host(true));
      // ... --- ... with letter gaps decodes to SOS.
      for (final key in ['Dot', 'Dot', 'Dot', 'Letter']) {
        await tester.tap(find.bySemanticsLabel(key));
        await tester.pump();
      }
      await tester.pumpWidget(host(false));
      expect(find.byType(SipSignalComposerPanel), findsNothing);
      await tester.pumpWidget(host(true));
      await tester.pump();
      expect(
        container.read(sipSignalDraftsProvider)[_tag]!.morseTapped,
        '... ',
      );
      expect(find.text('S'), findsOneWidget);
    });

    testWidgets('a refusal keeps the draft and says Not sent', (tester) async {
      await pumpPanel(tester, SipSignalComposerKind.morse);
      await tester.tap(find.bySemanticsLabel('Dash'));
      await tester.pump();
      await tester.tap(find.text('Send'));
      await tester.pump();
      expect(router!.signals, hasLength(1));
      expect(find.textContaining('Not sent:'), findsOneWidget);
      expect(find.text('Try again'), findsOneWidget);
      expect(find.text('T'), findsOneWidget);
    });

    testWidgets('without a radio nothing reaches the router', (tester) async {
      await pumpPanel(
        tester,
        SipSignalComposerKind.morse,
        extraOverrides: overrides(connected: false),
      );
      await tester.tap(find.bySemanticsLabel('Dash'));
      await tester.pump();
      await tester.tap(find.text('Send'));
      await tester.pump();
      expect(router?.signals ?? const [], isEmpty);
      expect(
        find.text('Not sent: the radio is not connected.'),
        findsOneWidget,
      );
    });
  });

  group('tune', () {
    testWidgets('Send is disabled with no notes', (tester) async {
      final semantics = tester.ensureSemantics();
      await pumpPanel(tester, SipSignalComposerKind.tune);
      expect(
        tester.getSemantics(find.bySemanticsLabel('Send')),
        containsSemantics(isButton: true, isEnabled: false),
      );
      semantics.dispose();
    });

    testWidgets('sharp note keys read as sharp, not as a hash', (tester) async {
      final semantics = tester.ensureSemantics();
      await pumpPanel(tester, SipSignalComposerKind.tune);
      expect(find.bySemanticsLabel('C sharp 4'), findsOneWidget);
      expect(find.bySemanticsLabel('C4'), findsOneWidget);
      semantics.dispose();
    });

    testWidgets('octave and instrument choices show the selection', (
      tester,
    ) async {
      await pumpPanel(tester, SipSignalComposerKind.tune);
      expect(find.text('Middle'), findsOneWidget);
      expect(find.text('Bell'), findsOneWidget);
      // No nested Tone and Morse switch inside the panel.
      expect(find.text('Tone'), findsNothing);
    });
  });
}
