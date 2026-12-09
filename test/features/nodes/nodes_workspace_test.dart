// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)
import 'package:flutter/material.dart' hide Viewport;
import 'package:flutter_test/flutter_test.dart';
import 'package:socialmesh/features/nodes/node_detail_screen.dart';
import 'package:socialmesh/features/nodes/nodes_screen.dart';
import 'package:socialmesh/features/nodes/widgets/nodes_pane_empty_state.dart';

import '../../support/shell_fixture.dart';
import '../../support/viewports.dart';

// The Nodes tab's list-detail layout (docs/research/adaptive-ui/README.md,
// C4): the picked node in a pane on two-pane windows, never on screen twice,
// and opened full screen when two panes become one.

Viewport _viewport(String name) =>
    allViewports.firstWhere((v) => v.name == name);

final _phone = _viewport('iPhone SE portrait');
final _wide = _viewport('iPad Air 11 landscape');

const _picked = 0x1000000b; // 'Fixture Node 11', first in the list
final _nodes = fixtureNodes();

Finder _detailFor(int nodeNum) => find.byWidgetPredicate(
  (w) => w is NodeDetailScreen && w.node.nodeNum == nodeNum,
  skipOffstage: false,
);

NavigatorState _navigator(WidgetTester tester) =>
    tester.state<NavigatorState>(find.byType(Navigator).first);

// Full-screen (routed) detail screens for [nodeNum].
Iterable<NodeDetailScreen> _fullScreen(WidgetTester tester, int nodeNum) =>
    tester
        .widgetList<NodeDetailScreen>(_detailFor(nodeNum))
        .where((w) => !w.inPane);

bool _isTopRoute(WidgetTester tester, Finder finder) =>
    ModalRoute.of(tester.element(finder))?.isCurrent ?? false;

Future<void> _resize(WidgetTester tester, Viewport v) async {
  v.applyTo(tester);
  await tester.pump();
}

// Pumps frame by frame for [duration], checking the invariant on each.
Future<void> _framesExpectingAtMostOne(
  WidgetTester tester,
  int nodeNum,
  Duration duration,
) async {
  const frame = Duration(milliseconds: 16);
  for (var t = Duration.zero; t < duration; t += frame) {
    await tester.pump(frame);
    expect(
      _detailFor(nodeNum).evaluate().length,
      lessThanOrEqualTo(1),
      reason: 'node $nodeNum detail on screen twice at $t',
    );
  }
}

void main() {
  testWidgets('two panes: the pane waits for a pick, then shows it', (
    tester,
  ) async {
    _wide.applyTo(tester);
    await pumpMainShell(tester, nodes: _nodes, adaptiveLayout: true);
    expect(
      find.byWidgetPredicate(
        (w) => w is NodesPaneEmptyState && !w.openFullScreen,
      ),
      findsOneWidget,
    );

    await tester.tap(find.text('Fixture Node 11'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    final detail = tester.widget<NodeDetailScreen>(_detailFor(_picked));
    expect(detail.inPane, isTrue);
    expect(_fullScreen(tester, _picked), isEmpty, reason: 'no route pushed');
    await unmountShell(tester);
  });

  Finder pickedMark(String name) => find.ancestor(
    of: find.text(name),
    matching: find.byWidgetPredicate(
      (w) => w is Semantics && w.properties.selected == true,
    ),
  );

  testWidgets('two panes: the picked node is marked in the list', (
    tester,
  ) async {
    _wide.applyTo(tester);
    await pumpMainShell(tester, nodes: _nodes, adaptiveLayout: true);
    expect(pickedMark('Fixture Node 11'), findsNothing);
    await tester.tap(find.text('Fixture Node 11'));
    await tester.pump();
    expect(pickedMark('Fixture Node 11'), findsOneWidget);
    expect(pickedMark('Fixture Node 10'), findsNothing);
    await unmountShell(tester);
  });

  testWidgets('a phone still opens the node full screen', (tester) async {
    _phone.applyTo(tester);
    await pumpMainShell(tester, nodes: _nodes, adaptiveLayout: true);
    await tester.tap(find.text('Fixture Node 11'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(tester.widget<NodeDetailScreen>(_detailFor(_picked)).inPane, false);
    await unmountShell(tester);
  });

  // T5: one node's detail is never on screen twice, on any frame.
  testWidgets('a node opened full screen over its pane is never shown twice', (
    tester,
  ) async {
    _wide.applyTo(tester);
    await pumpMainShell(tester, nodes: _nodes, adaptiveLayout: true);
    await tester.tap(find.text('Fixture Node 11'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(_detailFor(_picked), findsOneWidget);

    showNodeDetails(
      tester.element(find.byType(NodesScreen)),
      _nodes[_picked]!,
      false,
    );
    await _framesExpectingAtMostOne(
      tester,
      _picked,
      const Duration(milliseconds: 600),
    );
    expect(
      find.byWidgetPredicate(
        (w) => w is NodesPaneEmptyState && w.openFullScreen,
        skipOffstage: false,
      ),
      findsOneWidget,
    );

    _navigator(tester).pop();
    await _framesExpectingAtMostOne(
      tester,
      _picked,
      const Duration(milliseconds: 600),
    );
    expect(tester.widget<NodeDetailScreen>(_detailFor(_picked)).inPane, true);
    await unmountShell(tester);
  });

  testWidgets('the list keeps its state when the layout changes', (
    tester,
  ) async {
    _wide.applyTo(tester);
    await pumpMainShell(tester, nodes: _nodes, adaptiveLayout: true);
    final list = tester.state(find.byType(NodesScreen));
    await _resize(tester, _phone);
    await tester.pump(const Duration(milliseconds: 400));
    expect(identical(tester.state(find.byType(NodesScreen)), list), isTrue);
    await _resize(tester, _wide);
    expect(identical(tester.state(find.byType(NodesScreen)), list), isTrue);
    await unmountShell(tester);
  });

  testWidgets('two panes becoming one open the picked node full screen', (
    tester,
  ) async {
    _wide.applyTo(tester);
    await pumpMainShell(tester, nodes: _nodes, adaptiveLayout: true);
    await tester.tap(find.text('Fixture Node 11'));
    await tester.pump();

    await _resize(tester, _phone);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(_fullScreen(tester, _picked), hasLength(1));
    expect(_isTopRoute(tester, _detailFor(_picked)), isTrue);
    await unmountShell(tester);
  });

  // T15: with another screen on top, the full-screen open waits for it to
  // close, so the stack order stays shell, node.
  testWidgets('the full-screen open waits until the shell is on top', (
    tester,
  ) async {
    _wide.applyTo(tester);
    await pumpMainShell(tester, nodes: _nodes, adaptiveLayout: true);
    await tester.tap(find.text('Fixture Node 11'));
    await tester.pump();

    _navigator(tester).push(
      MaterialPageRoute<void>(builder: (_) => const Text('Covering screen')),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));

    await _resize(tester, _phone);
    await tester.pump(const Duration(milliseconds: 600));
    expect(_fullScreen(tester, _picked), isEmpty, reason: 'covered');
    expect(_isTopRoute(tester, find.text('Covering screen')), isTrue);

    _navigator(tester).pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('Covering screen'), findsNothing);
    expect(_fullScreen(tester, _picked), hasLength(1));
    expect(_isTopRoute(tester, _detailFor(_picked)), isTrue);
    await unmountShell(tester);
  });
}
