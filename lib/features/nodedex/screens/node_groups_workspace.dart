// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/layout/adaptive_layout_scope.dart';
import '../../../core/routing/notification_routes.dart';
import '../../../core/safety/lifecycle_mixin.dart';
import '../../../core/widgets/list_detail_panes.dart';
import '../../../core/widgets/no_selection_placeholder.dart';
import '../../../providers/open_routes_providers.dart';
import '../models/node_group.dart';
import '../providers/node_groups_provider.dart';
import '../providers/nodedex_pane_providers.dart';
import 'group_nodes_screen.dart';
import 'manage_node_groups_screen.dart';

/// NodeDex's groups tab: the groups list alone on phones, and the list
/// beside the picked group's nodes when the layout has two panes.
///
/// When two panes become one while a group is picked, its page opens full
/// screen, once NodeDex's route is on top again if something covers it.
class NodeGroupsWorkspace extends ConsumerStatefulWidget {
  const NodeGroupsWorkspace({super.key});

  @override
  ConsumerState<NodeGroupsWorkspace> createState() =>
      _NodeGroupsWorkspaceState();
}

class _NodeGroupsWorkspaceState extends ConsumerState<NodeGroupsWorkspace>
    with LifecycleSafeMixin<NodeGroupsWorkspace> {
  final _collapsed = CollapsedPick<String>();

  @override
  Widget build(BuildContext context) {
    final decision = AdaptiveLayoutScope.maybeOf(context);
    final twoPanes = decision?.panes == 2;
    final picked = _pickedGroup();
    final openNow = _collapsed.track(
      twoPanes: twoPanes,
      picked: picked?.id,
      routeIsCurrent: ModalRoute.of(context)?.isCurrent ?? true,
    );
    if (openNow != null) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _openFullScreen(openNow),
      );
    }

    return ListDetailPanes(
      listWidth: twoPanes ? decision!.listPaneWidth : null,
      list: const ManageNodeGroupsScreen(),
      detail: (_) => _detailPane(picked),
    );
  }

  // The picked group as it is now, or null when none is picked or the
  // picked one has been deleted.
  NodeGroup? _pickedGroup() {
    final id = ref.watch(nodeGroupPaneSelectionProvider);
    if (id == null) return null;
    final groups = ref.watch(
      nodeGroupsProvider.select((async) => async.value?.groups),
    );
    return groups?.where((g) => g.id == id).firstOrNull;
  }

  Widget _detailPane(NodeGroup? picked) {
    if (picked == null) {
      return NoSelectionPlaceholder(
        label: context.l10n.nodeGroupsPaneNoSelection,
      );
    }
    final openFullScreen = ref.watch(
      openTaggedRoutesProvider.select(
        (open) => open.containsKey(nodeGroupRouteName(picked.id)),
      ),
    );
    // Nothing to show while the picked group's page is open full screen on
    // top.
    if (openFullScreen) return const SizedBox.shrink();
    // Keyed by group, so nodes ticked for removal in one group are never
    // carried over to the next.
    return GroupNodesScreen(
      key: ValueKey(picked.id),
      group: picked,
      inPane: true,
    );
  }

  void _openFullScreen(String groupId) {
    if (!mounted) return;
    if (ref
        .read(openTaggedRoutesProvider)
        .containsKey(nodeGroupRouteName(groupId))) {
      return;
    }
    final groups = ref.read(nodeGroupsProvider).value?.groups;
    final group = groups?.where((g) => g.id == groupId).firstOrNull;
    if (group == null) return;
    Navigator.of(context).push(groupNodesRoute(group));
  }
}
