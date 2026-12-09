// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:socialmesh/core/layout/adaptive_layout.dart';
import 'package:socialmesh/features/navigation/widgets/nav_bar_item.dart';
import 'package:socialmesh/features/nodes/nodes_screen.dart';

import '../support/layout_checks.dart';
import '../support/shell_fixture.dart';
import '../support/viewports.dart';

// MainShell layout tests (docs/research/adaptive-ui/README.md, S1 and G2).
//
// S1: on phone-sized windows the shell's geometry must stay exactly as
// recorded. G2: no layout errors. Phones are gated now; large windows are
// reported only, as the baseline the adaptive work starts from.

String _slug(String name) => name.toLowerCase().replaceAll(' ', '_');

Map<String, Finder> _keyWidgets() => {
  'nav_bar_items': find.byType(NavBarItem),
  'app_bar': find.byType(AppBar),
  'nodes_scroll_view': find.descendant(
    of: find.byType(NodesScreen),
    matching: find.byType(CustomScrollView),
  ),
  'section_header': find.text('UNKNOWN'),
  'first_node_row_name': find.text('Fixture Node 11'),
  'second_node_row_name': find.text('Fixture Node 10'),
};

void main() {
  group('MainShell on phone windows (S1, G2 gate)', () {
    for (final viewport in phoneViewports) {
      testWidgets(viewport.name, (tester) async {
        viewport.applyTo(tester);
        final errors = await captureLayoutErrors(
          () => pumpMainShell(tester, nodes: fixtureNodes()),
        );
        expect(summariseErrors(errors), isEmpty, reason: '$viewport');
        expectGeometrySnapshot(
          'main_shell_${_slug(viewport.name)}',
          captureGeometry(_keyWidgets()),
        );
        await tester.pumpWidget(const SizedBox.shrink());
      });
    }
  });

  group('MainShell on large windows (G2 baseline, report only)', () {
    final report = <String, Object>{};
    tearDownAll(() => writeLayoutReport('main_shell_baseline', report));

    for (final viewport in largeViewports) {
      testWidgets(viewport.name, (tester) async {
        viewport.applyTo(tester);
        final errors = await captureLayoutErrors(
          () => pumpMainShell(tester, nodes: fixtureNodes()),
        );
        final decision = AdaptiveLayout.compute(
          windowSize: viewport.size,
          horizontalInsets: EdgeInsets.only(
            left: viewport.padding.left,
            right: viewport.padding.right,
          ),
        );
        report[viewport.toString()] = {
          'errors': summariseErrors(errors),
          'targetPanes': decision.panes,
          'targetNav': decision.nav.name,
          'geometry': captureGeometry(_keyWidgets()),
        };
        await tester.pumpWidget(const SizedBox.shrink());
      });
    }
  });
}
