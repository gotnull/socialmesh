// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

// The tool tray opens as a compact sheet as tall as its four rows, not a
// tall sheet with empty space. Choosing a tool closes it and opens that
// tool in its own taller sheet; the tool's back arrow returns to the
// tray. A tool the other person's app cannot receive is named, not
// offered. At the largest text size on a 375pt phone nothing overflows.

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:socialmesh/features/sip/conversation/handshake_tool_tray.dart';
import 'package:socialmesh/l10n/app_localizations.dart';
import 'package:socialmesh/providers/app_providers.dart';
import 'package:socialmesh/providers/sip_dm_secure_router.dart';
import 'package:socialmesh/services/haptic_service.dart';
import 'package:socialmesh/services/protocol/sip/sip_ink_simplifier.dart';

import '../signal/tool_test_fakes.dart';
import '../widgets/handshake_test_harness.dart';

const _phone = Size(375, 812);

HandshakeToolTrayConfig _config({
  List<HandshakeTool> available = HandshakeTool.values,
}) {
  return HandshakeToolTrayConfig(
    sessionTag: 7,
    peerNodeId: 0xB2,
    peerName: 'Bob',
    available: available,
    sketchDraft: <SipInkRawStroke>[],
    onSketchDraftChanged: () {},
    onSent: () {},
    onJumpToGame: (_) {},
  );
}

/// Pumps a host whose button opens the tray, then opens it. The returned
/// flag turns true once the tray flow resolves.
Future<ValueNotifier<bool>> _openTray(
  WidgetTester tester, {
  HandshakeToolTrayConfig? config,
  TextScaler textScaler = TextScaler.noScaling,
}) async {
  tester.view.physicalSize = _phone;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final closed = ValueNotifier<bool>(false);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        isLinkConnectedProvider.overrideWithValue(true),
        hapticServiceProvider.overrideWith(RecordingHaptics.new),
        sipDmRouterProvider.overrideWith(
          (ref) => ScriptedRouter(ref, airtimeRefusal),
        ),
      ],
      child: MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: textScaler, disableAnimations: true),
          child: child!,
        ),
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () async {
                  await showHandshakeToolTray(context, config ?? _config());
                  closed.value = true;
                },
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
  return closed;
}

void main() {
  testWidgets('the tray is a compact sheet as tall as its rows', (
    tester,
  ) async {
    await _openTray(tester);

    expect(find.text('Add to the conversation'), findsOneWidget);
    for (final label in ['Sketch', 'Game', 'Morse', 'Tune']) {
      expect(find.text(label), findsOneWidget);
    }
    expect(find.byType(DraggableScrollableSheet), findsNothing);

    final sheet = tester.getRect(find.byType(BottomSheet));
    final lastRow = tester.getRect(find.text('Tune'));
    // The sheet ends shortly below its last row: no empty half.
    expect(sheet.bottom - lastRow.bottom, lessThan(_phone.height * 0.15));
    expect(sheet.height, lessThan(_phone.height / 2));
  });

  testWidgets('choosing a tool opens it in its own sheet; back returns to '
      'the tray', (tester) async {
    final closed = await _openTray(tester);

    await tester.tap(find.text('Sketch'));
    await tester.pumpAndSettle();
    expect(find.byType(HandshakeToolTray), findsNothing);
    expect(find.byType(HandshakeToolSheet), findsOneWidget);
    expect(find.byType(DraggableScrollableSheet), findsOneWidget);

    await tester.tap(find.byTooltip('All tools'));
    await tester.pumpAndSettle();
    expect(find.byType(HandshakeToolSheet), findsNothing);
    expect(find.byType(HandshakeToolTray), findsOneWidget);
    expect(closed.value, isFalse);
  });

  testWidgets('dismissing the tray ends the flow', (tester) async {
    final closed = await _openTray(tester);
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    expect(find.byType(HandshakeToolTray), findsNothing);
    expect(closed.value, isTrue);
  });

  testWidgets('a tool the other app cannot receive is named, not offered', (
    tester,
  ) async {
    await _openTray(
      tester,
      config: _config(
        available: const [HandshakeTool.sketch, HandshakeTool.morse],
      ),
    );
    expect(find.text('Game'), findsNothing);
    expect(find.text('Tune'), findsNothing);
    expect(find.text("Bob's app cannot receive: Game, Tune."), findsOneWidget);
  });

  testWidgets('at the largest text size on a 375pt phone the tray lays out '
      'and every row can be reached', (tester) async {
    await _openTray(tester, textScaler: largestTextScaler);
    expect(tester.takeException(), isNull);
    await tester.ensureVisible(find.text('Tune'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Tune').hitTestable(), findsOneWidget);
  });
}
