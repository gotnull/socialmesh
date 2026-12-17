// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)
import 'package:flutter/material.dart' hide Viewport;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:socialmesh/core/widgets/bottom_action_bar.dart';
import 'package:socialmesh/core/widgets/no_selection_placeholder.dart';
import 'package:socialmesh/features/navigation/widgets/nav_rail.dart';
import 'package:socialmesh/features/nodedex/models/node_group.dart';
import 'package:socialmesh/features/nodedex/providers/node_groups_provider.dart';
import 'package:socialmesh/features/nodedex/screens/group_nodes_screen.dart';
import 'package:socialmesh/features/nodedex/screens/nodedex_shell_screen.dart';
import 'package:socialmesh/models/mesh_models.dart';
import 'package:socialmesh/providers/accessibility_providers.dart';
import 'package:socialmesh/providers/app_providers.dart';

import '../../support/shell_fixture.dart';
import '../../support/viewports.dart';

// NodeDex's groups tab in the list-detail layout
// (docs/research/adaptive-ui/README.md, C4, K-C36): the picked group's
// nodes beside the groups list on two-pane windows, never on screen twice,
// and opened full screen when two panes become one.

Viewport _viewport(String name) =>
    allViewports.firstWhere((v) => v.name == name);

final _phone = _viewport('iPhone SE portrait');
final _wide = _viewport('iPad Air 11 landscape');

const _memberA = 0x2000000a;
const _memberB = 0x2000000b;

NodeGroup _group(String id, String name) => NodeGroup(
  id: id,
  name: name,
  colorValue: 0xFF4CAF50,
  iconKey: 'group',
  createdAtMs: 0,
  updatedAtMs: 0,
);

final _alpha = _group('group-alpha', 'Group Fixture A');
final _beta = _group('group-beta', 'Group Fixture B');

class _Groups extends NodeGroupsNotifier {
  @override
  Future<NodeGroupsState> build() async => NodeGroupsState(
    groups: [_alpha, _beta],
    membership: {
      _memberA: {_alpha.id},
      _memberB: {_beta.id},
    },
  );

  void drop(String groupId) {
    final current = state.requireValue;
    state = AsyncData(
      NodeGroupsState(
        groups: current.groups.where((g) => g.id != groupId).toList(),
        membership: current.membership,
      ),
    );
  }
}

class _Nodes extends NodesNotifier {
  @override
  Map<int, MeshNode> build() => {
    _memberA: MeshNode(nodeNum: _memberA, longName: 'Member Fixture A'),
    _memberB: MeshNode(nodeNum: _memberB, longName: 'Member Fixture B'),
  };
}

Finder _pageFor(NodeGroup group) => find.byWidgetPredicate(
  (w) => w is GroupNodesScreen && w.group.id == group.id,
  skipOffstage: false,
);

Iterable<GroupNodesScreen> _fullScreen(WidgetTester tester, NodeGroup group) =>
    tester
        .widgetList<GroupNodesScreen>(_pageFor(group))
        .where((w) => !w.inPane);

void main() {
  // Opens NodeDex on its groups tab as a route over a home screen, as the
  // app does.
  Future<NavigatorState> openGroups(WidgetTester tester, Viewport v) async {
    v.applyTo(tester);
    await pumpStandaloneScreen(
      tester,
      const SizedBox.shrink(),
      adaptiveLayout: true,
      overrides: [
        nodeGroupsProvider.overrideWith(_Groups.new),
        nodesProvider.overrideWith(_Nodes.new),
        reduceMotionEnabledProvider.overrideWithValue(true),
      ],
    );
    final navigator = tester.state<NavigatorState>(find.byType(Navigator));
    navigator.push(
      MaterialPageRoute<void>(
        builder: (_) => const NodeDexShellScreen(initialTab: NodeDexTab.groups),
      ),
    );
    await tester.pumpAndSettle();
    return navigator;
  }

  Future<void> pick(WidgetTester tester, NodeGroup group) async {
    await tester.tap(find.text(group.name).first);
    await tester.pumpAndSettle();
  }

  testWidgets('two panes: rail, placeholder, then the picked group beside '
      'the list', (tester) async {
    await openGroups(tester, _wide);
    expect(find.byType(NavRail), findsOneWidget);
    expect(find.byType(NoSelectionPlaceholder), findsOneWidget);
    expect(find.text('No group selected'), findsOneWidget);

    await pick(tester, _alpha);
    expect(tester.widget<GroupNodesScreen>(_pageFor(_alpha)).inPane, isTrue);
    expect(_fullScreen(tester, _alpha), isEmpty, reason: 'no route pushed');
    expect(find.text('Member Fixture A'), findsOneWidget);

    await pick(tester, _beta);
    expect(_pageFor(_alpha), findsNothing);
    expect(tester.widget<GroupNodesScreen>(_pageFor(_beta)).inPane, isTrue);
    await unmountShell(tester);
  });

  testWidgets('the group in the pane has no back button', (tester) async {
    await openGroups(tester, _wide);
    await pick(tester, _alpha);
    expect(
      find.descendant(of: _pageFor(_alpha), matching: find.byType(BackButton)),
      findsNothing,
      reason: 'a back button there would close NodeDex',
    );
    await unmountShell(tester);
  });

  testWidgets('the picked group is marked for VoiceOver', (tester) async {
    await openGroups(tester, _wide);
    await pick(tester, _alpha);
    expect(
      tester.getSemantics(find.text(_alpha.name).first),
      isSemantics(isSelected: true),
    );
    expect(
      tester.getSemantics(find.text(_beta.name).first),
      isNot(isSemantics(isSelected: true)),
    );
    await unmountShell(tester);
  });

  testWidgets('nodes ticked in one group are not carried to the next', (
    tester,
  ) async {
    await openGroups(tester, _wide);
    await pick(tester, _alpha);
    await tester.tap(find.text('Member Fixture A'));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.check_circle), findsOneWidget);
    expect(find.byType(BottomActionBar), findsOneWidget);

    await pick(tester, _beta);
    expect(find.byIcon(Icons.check_circle), findsNothing);
    expect(
      find.byType(BottomActionBar),
      findsNothing,
      reason: 'no remove action for a node outside this group',
    );
    await unmountShell(tester);
  });

  testWidgets('deleting the picked group shows the placeholder again', (
    tester,
  ) async {
    await openGroups(tester, _wide);
    await pick(tester, _alpha);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(NodeDexShellScreen)),
    );
    (container.read(nodeGroupsProvider.notifier) as _Groups).drop(_alpha.id);
    await tester.pumpAndSettle();
    expect(_pageFor(_alpha), findsNothing);
    expect(find.byType(NoSelectionPlaceholder), findsOneWidget);
    await unmountShell(tester);
  });

  testWidgets('one pane: a tap opens the group full screen', (tester) async {
    await openGroups(tester, _phone);
    expect(find.byType(NavRail), findsNothing);
    await pick(tester, _alpha);
    expect(_fullScreen(tester, _alpha), hasLength(1));
    await unmountShell(tester);
  });

  testWidgets('two panes becoming one opens the picked group full screen, '
      'once', (tester) async {
    await openGroups(tester, _wide);
    await pick(tester, _alpha);

    _phone.applyTo(tester);
    const frame = Duration(milliseconds: 16);
    for (var i = 0; i < 40; i++) {
      await tester.pump(frame);
      expect(
        _pageFor(_alpha).evaluate().length,
        lessThanOrEqualTo(1),
        reason: 'group on screen twice at frame $i',
      );
    }
    await tester.pumpAndSettle();
    expect(_fullScreen(tester, _alpha), hasLength(1));
    await unmountShell(tester);
  });

  testWidgets('the pane steps aside while the picked group is open full '
      'screen', (tester) async {
    final navigator = await openGroups(tester, _wide);
    await pick(tester, _alpha);

    navigator.push(groupNodesRoute(_alpha));
    const frame = Duration(milliseconds: 16);
    for (var i = 0; i < 40; i++) {
      await tester.pump(frame);
      expect(
        _pageFor(_alpha).evaluate().length,
        lessThanOrEqualTo(1),
        reason: 'group on screen twice at frame $i',
      );
    }
    await unmountShell(tester);
  });
}
