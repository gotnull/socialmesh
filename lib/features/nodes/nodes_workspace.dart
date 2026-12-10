// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/layout/adaptive_layout_scope.dart';
import '../../core/routing/notification_routes.dart';
import '../../core/safety/lifecycle_mixin.dart';
import '../../providers/app_providers.dart';
import '../../providers/open_routes_providers.dart';
import 'node_detail_screen.dart';
import 'nodes_pane_providers.dart';
import 'nodes_screen.dart';
import '../../core/l10n/l10n_extension.dart';
import '../../core/widgets/no_selection_placeholder.dart';

/// The Nodes tab: the node list alone on phones, and the list beside the
/// picked node's detail when the shell's layout has two panes
/// (docs/research/adaptive-ui/README.md, C4).
///
/// The list keeps one place in the widget tree in both layouts, so a change
/// of layout never rebuilds it. When two panes become one while a node is
/// picked, its detail opens full screen, once this screen's route is on top
/// again if something covers it.
class NodesWorkspace extends ConsumerStatefulWidget {
  const NodesWorkspace({super.key});

  @override
  ConsumerState<NodesWorkspace> createState() => _NodesWorkspaceState();
}

class _NodesWorkspaceState extends ConsumerState<NodesWorkspace>
    with LifecycleSafeMixin<NodesWorkspace> {
  bool _hadTwoPanes = false;
  bool _openPickedFullScreen = false;

  @override
  Widget build(BuildContext context) {
    final decision = AdaptiveLayoutScope.maybeOf(context);
    final twoPanes = decision?.panes == 2;
    final picked = ref.watch(nodesPaneSelectionProvider);

    if (_hadTwoPanes && !twoPanes && picked != null) {
      _openPickedFullScreen = true;
    }
    if (twoPanes) _openPickedFullScreen = false;
    _hadTwoPanes = twoPanes;
    // ModalRoute.of rebuilds this screen when its route becomes current
    // again, which is when a waiting full-screen open can go ahead.
    final routeIsCurrent = ModalRoute.of(context)?.isCurrent ?? true;
    if (_openPickedFullScreen && routeIsCurrent && picked != null) {
      _openPickedFullScreen = false;
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _openFullScreen(picked),
      );
    }

    final dividerColor = Theme.of(context).dividerColor;
    return LayoutBuilder(
      builder: (context, constraints) => Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            width: twoPanes ? decision!.listPaneWidth : constraints.maxWidth,
            child: const NodesScreen(),
          ),
          SizedBox(
            width: twoPanes ? 1 : 0,
            child: twoPanes ? ColoredBox(color: dividerColor) : null,
          ),
          Expanded(
            child: twoPanes ? _detailPane(picked) : const SizedBox.shrink(),
          ),
        ],
      ),
    );
  }

  Widget _detailPane(int? picked) {
    if (picked == null) {
      return NoSelectionPlaceholder(label: context.l10n.nodesPaneNoSelection);
    }
    final openFullScreen = ref.watch(
      openTaggedRoutesProvider.select(
        (open) => open.containsKey(nodeDetailRouteName(picked)),
      ),
    );
    // Nothing to show while the picked node is open full screen on top.
    if (openFullScreen) return const SizedBox.shrink();
    final node = ref.watch(nodesProvider.select((nodes) => nodes[picked]));
    if (node == null) {
      return NoSelectionPlaceholder(label: context.l10n.nodesPaneNoSelection);
    }
    return NodeDetailScreen(
      key: ValueKey(picked),
      node: node,
      isMyNode: picked == ref.watch(myNodeNumProvider),
      inPane: true,
    );
  }

  void _openFullScreen(int nodeNum) {
    if (!mounted) return;
    if (ref
        .read(openTaggedRoutesProvider)
        .containsKey(nodeDetailRouteName(nodeNum))) {
      return;
    }
    final node = ref.read(nodesProvider)[nodeNum];
    if (node == null) return;
    showNodeDetails(context, node, nodeNum == ref.read(myNodeNumProvider));
  }
}
