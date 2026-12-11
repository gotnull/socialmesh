// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)
import 'package:flutter/material.dart' hide Viewport;
import 'package:flutter_test/flutter_test.dart';
import 'package:socialmesh/core/widgets/card_columns.dart';

import '../../../support/shell_fixture.dart';
import '../../../support/viewports.dart';

// The MeshCore dashboard flows its cards into columns on large windows, as
// the Meshtastic dashboard does, and keeps one list on phones.

Viewport _viewport(String name) =>
    allViewports.firstWhere((v) => v.name == name);

Future<void> _openDashboard(WidgetTester tester, Viewport v) async {
  v.applyTo(tester);
  await pumpMeshCoreShell(tester, adaptiveLayout: true);
  await tester.tap(find.text('Dashboard').last);
  for (var i = 0; i < 5; i++) {
    await tester.pump(const Duration(milliseconds: 200));
  }
}

void main() {
  testWidgets('a large window shows the cards in columns', (tester) async {
    await _openDashboard(tester, _viewport('iPad Air 11 landscape'));
    final columns = tester.widget<CardColumns>(find.byType(CardColumns));
    expect(columns.columns, greaterThan(1));
    expect(columns.children, isNotEmpty);
    await unmountShell(tester);
  });

  testWidgets('a phone keeps one reorderable list', (tester) async {
    await _openDashboard(tester, _viewport('iPhone SE portrait'));
    expect(find.byType(CardColumns), findsNothing);
    expect(find.byType(ReorderableListView), findsOneWidget);
    await unmountShell(tester);
  });
}
