// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)
import 'package:flutter/material.dart' hide Viewport;
import 'package:flutter_test/flutter_test.dart';
import 'package:socialmesh/features/dashboard/widgets/dashboard_widget.dart';

import '../../support/shell_fixture.dart';
import '../../support/viewports.dart';

// The dashboard on large windows (docs/research/adaptive-ui/README.md,
// K-C36): the cards flow into as many columns as fit at the list pane
// width; phones keep one column.

// The width cards get on a 375-point phone; the dashboard's column minimum.
const _minCardWidth = 343.0;

Viewport _viewport(String name) =>
    allViewports.firstWhere((v) => v.name == name);

Future<List<Rect>> _cards(WidgetTester tester, Viewport v) async {
  v.applyTo(tester);
  await pumpMainShell(
    tester,
    nodes: fixtureNodes(),
    landingTab: MainShellTab.dashboard,
    adaptiveLayout: true,
  );
  await tester.pump(const Duration(seconds: 1));
  return tester
      .widgetList(find.byType(DashboardWidget))
      .map((w) => tester.getRect(find.byWidget(w)))
      .toList();
}

void main() {
  testWidgets('a large window puts the first cards side by side', (
    tester,
  ) async {
    final cards = await _cards(tester, _viewport('iPad Air 11 landscape'));
    expect(cards.length, greaterThanOrEqualTo(2));
    // Cards come back column by column, so look for one level with the
    // first card and to its right.
    expect(
      cards.where((c) => c.top == cards[0].top && c.left > cards[0].right),
      isNotEmpty,
    );
    for (final card in cards) {
      expect(card.width, greaterThanOrEqualTo(_minCardWidth));
    }
    await unmountShell(tester);
  });

  testWidgets('an 11-inch iPad in portrait gets two columns', (tester) async {
    final cards = await _cards(tester, _viewport('iPad Air 11 portrait'));
    final lefts = cards.map((c) => c.left).toSet();
    expect(lefts.length, 2);
    for (final card in cards) {
      expect(card.width, greaterThanOrEqualTo(_minCardWidth));
    }
    await unmountShell(tester);
  });

  testWidgets('a phone keeps one column', (tester) async {
    final cards = await _cards(tester, _viewport('iPhone SE portrait'));
    expect(cards.length, greaterThanOrEqualTo(2));
    expect(cards[1].top, greaterThan(cards[0].bottom));
    expect(cards[1].left, cards[0].left);
    await unmountShell(tester);
  });
}
