// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)
import 'package:flutter/material.dart' hide Viewport;
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:socialmesh/core/layout/adaptive_layout.dart';
import 'package:socialmesh/core/widgets/map_node_drawer.dart';
import 'package:socialmesh/core/widgets/node_info_card.dart';

import '../../support/shell_fixture.dart';
import '../../support/viewports.dart';

// The map on two-pane windows: the node list sits beside the map instead of
// sliding over it, a picked node's card shows at the top of that list, and
// the list can be hidden and brought back (docs/research/adaptive-ui/
// README.md, K-C36). Phones keep the list over the map.

Viewport _viewport(String name) =>
    allViewports.firstWhere((v) => v.name == name);

final _phone = _viewport('iPhone SE portrait');
final _wide = _viewport('iPad Air 11 landscape');

const _panelLeft = AdaptiveLayout.railWidth;
const _panelRight =
    AdaptiveLayout.railWidth + AdaptiveLayout.listPreferredWidth;

Future<void> _pumpMap(WidgetTester tester, Viewport v) async {
  v.applyTo(tester);
  await pumpMainShell(
    tester,
    nodes: fixtureNodes(detailed: true),
    landingTab: MainShellTab.map,
    adaptiveLayout: true,
  );
}

Rect _rect(WidgetTester tester, Finder f) => tester.getRect(f);

void main() {
  testWidgets('a two-pane window shows the node list beside the map', (
    tester,
  ) async {
    await _pumpMap(tester, _wide);
    final list = _rect(tester, find.byType(MapNodeDrawer));
    expect(list.left, greaterThanOrEqualTo(_panelLeft));
    expect(list.right, lessThanOrEqualTo(_panelRight));
    expect(
      _rect(tester, find.byType(FlutterMap)).left,
      greaterThanOrEqualTo(_panelRight),
    );
    await unmountShell(tester);
  });

  testWidgets('a phone keeps the list hidden over a full-width map', (
    tester,
  ) async {
    await _pumpMap(tester, _phone);
    expect(_rect(tester, find.byType(FlutterMap)).width, _phone.size.width);
    expect(
      _rect(tester, find.byType(MapNodeDrawer)).right,
      lessThanOrEqualTo(0),
    );
    await unmountShell(tester);
  });

  testWidgets('picking a node keeps the list and shows its card above it', (
    tester,
  ) async {
    await _pumpMap(tester, _wide);
    await tester.tap(find.text('Fixture Node 3').first);
    await tester.pump(const Duration(seconds: 1));

    final card = _rect(tester, find.byType(NodeInfoCard));
    final list = _rect(tester, find.byType(MapNodeDrawer));
    expect(card.left, greaterThanOrEqualTo(_panelLeft));
    expect(card.right, lessThanOrEqualTo(_panelRight));
    expect(card.bottom, lessThanOrEqualTo(list.top));
    expect(list.height, greaterThan(0));
    await unmountShell(tester);
  });

  testWidgets('hiding the list widens the map; the node count brings it back', (
    tester,
  ) async {
    await _pumpMap(tester, _wide);
    await tester.tap(
      find.descendant(
        of: find.byType(MapNodeDrawer),
        matching: find.byIcon(Icons.close),
      ),
    );
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(MapNodeDrawer), findsNothing);
    expect(
      _rect(tester, find.byType(FlutterMap)).left,
      AdaptiveLayout.railWidth,
    );

    // A node picked while the list is hidden still shows its card, at the
    // list's width over the map.
    await tester.tap(find.text('FX03').first);
    await tester.pump(const Duration(seconds: 1));
    final card = _rect(tester, find.byType(NodeInfoCard));
    expect(card.width, AdaptiveLayout.listPreferredWidth);
    expect(card.left, greaterThanOrEqualTo(_panelLeft));

    await tester.tap(find.textContaining('12 ').first);
    await tester.pump(const Duration(seconds: 1));
    expect(
      _rect(tester, find.byType(MapNodeDrawer)).left,
      greaterThanOrEqualTo(_panelLeft),
    );
    await unmountShell(tester);
  });

  testWidgets('the map keeps its state when the layout changes', (
    tester,
  ) async {
    await _pumpMap(tester, _wide);
    final original = tester.state(find.byType(FlutterMap));

    _phone.applyTo(tester);
    await tester.pump(const Duration(milliseconds: 400));
    expect(identical(tester.state(find.byType(FlutterMap)), original), isTrue);

    _wide.applyTo(tester);
    await tester.pump(const Duration(milliseconds: 400));
    expect(identical(tester.state(find.byType(FlutterMap)), original), isTrue);
    await unmountShell(tester);
  });
}
