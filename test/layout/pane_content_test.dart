// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:socialmesh/core/layout/adaptive_layout.dart';
import 'package:socialmesh/features/messaging/messaging_screen.dart';
import 'package:socialmesh/features/nodes/node_detail_screen.dart';
import 'package:socialmesh/features/nodes/nodes_screen.dart';

import '../support/layout_checks.dart';
import '../support/shell_fixture.dart';

// Pane minimum gate (PoC-7 in docs/research/adaptive-ui/README.md): real
// content must fit the narrowest panes a two-pane layout can produce. Each
// pane's screen is rendered in a window exactly as wide as the pane minimum
// in every app locale at text scale 1.3 (larger text is the binding case),
// plus English at 1.0. Phones already gate these screens at 375 and wider;
// this guards the minimums AdaptiveLayout relies on.

const _cases = <(Locale, double)>[
  (Locale('en'), 1.0),
  (Locale('en'), 1.3),
  (Locale('de'), 1.3),
  (Locale('es'), 1.3),
  (Locale('fr'), 1.3),
  (Locale('it'), 1.3),
  (Locale('pt'), 1.3),
  (Locale('ru'), 1.3),
  (Locale('uk'), 1.3),
];
const _paneHeight = 800.0;

void _applyPane(WidgetTester tester, double width, double scale) {
  tester.view.physicalSize = Size(width * 2, _paneHeight * 2);
  tester.view.devicePixelRatio = 2;
  tester.platformDispatcher.textScaleFactorTestValue = scale;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
}

void main() {
  for (final (locale, scale) in _cases) {
    final label = '${locale.languageCode} x$scale';

    testWidgets('node list at the list minimum ($label)', (tester) async {
      _applyPane(tester, AdaptiveLayout.listMinWidth, scale);
      final errors = await captureLayoutErrors(
        () => pumpMainShell(tester, nodes: fixtureNodes(), locale: locale),
      );
      expect(find.byType(NodesScreen), findsOneWidget);
      expect(summariseErrors(errors), isEmpty);
      await unmountShell(tester);
    });

    testWidgets('node detail at the detail minimum ($label)', (tester) async {
      _applyPane(tester, AdaptiveLayout.detailMinWidth, scale);
      final errors = await captureLayoutErrors(() async {
        await pumpMainShell(tester, nodes: fixtureNodes(), locale: locale);
        await tester.tap(find.text('Fixture Node 11'));
        for (var i = 0; i < 5; i++) {
          await tester.pump(const Duration(milliseconds: 200));
        }
      });
      expect(find.byType(NodeDetailScreen), findsOneWidget);
      expect(summariseErrors(errors), isEmpty);
      await unmountShell(tester);
    });

    testWidgets('channel chat at the detail minimum ($label)', (tester) async {
      _applyPane(tester, AdaptiveLayout.detailMinWidth, scale);
      final errors = await captureLayoutErrors(
        () => pumpStandaloneScreen(
          tester,
          const ChatScreen(
            type: ConversationType.channel,
            channelIndex: 0,
            title: 'Fixture Channel',
          ),
          locale: locale,
        ),
      );
      expect(find.byType(ChatScreen), findsOneWidget);
      expect(summariseErrors(errors), isEmpty);
      await unmountShell(tester);
    });
  }
}
