// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

// Sketch composer: layout at the largest text size on a 375pt phone, a
// drawing area a screen reader can find, labelled actions with a
// disabled Send on an empty canvas, Clear that asks first, a fill meter
// in words, and refusals shown as "Not sent" with the drawing kept.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:socialmesh/core/widgets/primary_gradient_button.dart';
import 'package:socialmesh/features/sip/sketch/sip_ink_composer.dart';
import 'package:socialmesh/providers/app_providers.dart';
import 'package:socialmesh/providers/sip_dm_secure_router.dart';
import 'package:socialmesh/services/haptic_service.dart';
import 'package:socialmesh/services/protocol/sip/sip_ink_simplifier.dart';

import '../signal/tool_test_fakes.dart';
import '../widgets/handshake_test_harness.dart';

void main() {
  late List<SipInkRawStroke> draft;
  ScriptedRouter? router;

  setUp(() {
    draft = [];
    router = null;
  });

  Future<void> pump(
    WidgetTester tester, {
    TextScaler textScaler = TextScaler.noScaling,
  }) async {
    usePhoneSurface(tester);
    await tester.pumpWidget(
      testApp(
        SipInkComposer(
          sessionTag: 1,
          enabled: true,
          draft: draft,
          onDraftChanged: () {},
          onSent: () {},
        ),
        overrides: [
          isLinkConnectedProvider.overrideWithValue(true),
          hapticServiceProvider.overrideWith(RecordingHaptics.new),
          sipDmRouterProvider.overrideWith(
            (ref) => router = ScriptedRouter(ref, airtimeRefusal),
          ),
        ],
        textScaler: textScaler,
      ),
    );
    await tester.pump();
  }

  Future<void> drawStroke(WidgetTester tester) async {
    final canvas = find.bySemanticsLabel('Drawing area');
    final centre = tester.getCenter(canvas);
    final gesture = await tester.startGesture(centre);
    await gesture.moveBy(const Offset(40, 10));
    await gesture.moveBy(const Offset(30, 40));
    await gesture.up();
    await tester.pump();
  }

  testWidgets('lays out at the largest text size on a 375pt phone', (
    tester,
  ) async {
    await pump(tester, textScaler: largestTextScaler);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the drawing area is announced with its stroke count', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await pump(tester);
    expect(
      tester.getSemantics(find.bySemanticsLabel('Drawing area')),
      containsSemantics(value: 'Empty'),
    );
    await drawStroke(tester);
    expect(
      tester.getSemantics(find.bySemanticsLabel('Drawing area')),
      containsSemantics(value: '1 stroke'),
    );
    semantics.dispose();
  });

  testWidgets('Send, Undo and Clear are labelled and disabled when empty', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await pump(tester);
    for (final label in ['Send', 'Undo', 'Clear']) {
      expect(
        tester.getSemantics(find.bySemanticsLabel(label)),
        containsSemantics(isButton: true, isEnabled: false),
        reason: '$label with nothing drawn',
      );
    }
    await drawStroke(tester);
    expect(
      tester.getSemantics(find.bySemanticsLabel('Send')),
      containsSemantics(isButton: true, isEnabled: true),
    );
    semantics.dispose();
  });

  testWidgets('the fill meter speaks words, not bytes', (tester) async {
    await pump(tester);
    await drawStroke(tester);
    expect(find.text('Plenty of room'), findsOneWidget);
    expect(find.textContaining('bytes'), findsNothing);
    expect(find.textContaining('points'), findsNothing);
  });

  testWidgets('Clear asks first and keeps the drawing on cancel', (
    tester,
  ) async {
    await pump(tester);
    await drawStroke(tester);
    await tester.tap(find.text('Clear'));
    await tester.pumpAndSettle();
    expect(find.text('Clear this sketch?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(draft, hasLength(1));
  });

  testWidgets('a refusal keeps the drawing and says Not sent', (tester) async {
    await pump(tester);
    await drawStroke(tester);
    await tester.tap(find.text('Send'));
    await tester.pump();
    expect(router!.sketches, hasLength(1));
    expect(find.textContaining('Not sent:'), findsOneWidget);
    expect(draft, hasLength(1));
  });

  testWidgets('the size meter is one button a screen reader can press, '
      'saying whether the exact size shows', (tester) async {
    final semantics = tester.ensureSemantics();
    await pump(tester);
    await drawStroke(tester);
    final meter = find.bySemanticsLabel('Plenty of room');
    expect(
      tester.getSemantics(meter),
      containsSemantics(
        isButton: true,
        hasTapAction: true,
        hasExpandedState: true,
        isExpanded: false,
        hint: 'Show exact size',
      ),
    );
    // A screen reader's double tap: the semantic tap action, not a touch.
    tester.semantics.tap(find.semantics.byLabel('Plenty of room'));
    await tester.pump();
    expect(
      tester.getSemantics(meter),
      containsSemantics(
        hasTapAction: true,
        isExpanded: true,
        hint: 'Hide exact size',
      ),
    );
    expect(find.textContaining('bytes'), findsOneWidget);
    semantics.dispose();
  });

  group('a sheet closed while its send is under way', () {
    Widget host(ProviderContainer container, bool show) =>
        UncontrolledProviderScope(
          container: container,
          child: testApp(
            show
                ? SipInkComposer(
                    sessionTag: 1,
                    enabled: true,
                    draft: draft,
                    onDraftChanged: () {},
                    onSent: () {},
                  )
                : const SizedBox.shrink(),
            overrides: const [],
          ),
        );

    testWidgets('the sent strokes leave the draft, and a reopened sheet '
        'cannot send them again', (tester) async {
      final container = ProviderContainer(
        overrides: [
          isLinkConnectedProvider.overrideWithValue(true),
          hapticServiceProvider.overrideWith(RecordingHaptics.new),
          sipDmRouterProvider.overrideWith(
            (ref) => router = ScriptedRouter(ref, sentOk),
          ),
        ],
      );
      addTearDown(container.dispose);
      usePhoneSurface(tester);
      await tester.pumpWidget(host(container, true));
      await drawStroke(tester);
      container.read(sipDmRouterProvider);
      router!.hold = Completer<void>();
      await tester.tap(find.text('Send'));
      await tester.pump();

      await tester.pumpWidget(host(container, false));
      await tester.pumpWidget(host(container, true));
      await tester.pump();
      expect(draft, hasLength(1), reason: 'not cleared before the answer');
      await tester.tap(find.byType(PrimaryGradientButton));
      await tester.pump();
      expect(router!.sketches, hasLength(1), reason: 'never sent twice');

      router!.hold!.complete();
      await tester.pump();
      await tester.pump();
      expect(draft, isEmpty);
    });
  });
}
