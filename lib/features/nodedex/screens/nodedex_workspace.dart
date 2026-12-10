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
import '../providers/nodedex_pane_providers.dart';
import 'nodedex_detail_screen.dart';
import 'nodedex_screen.dart';

/// NodeDex's list tab: the list alone on phones, and the list beside the
/// picked node's NodeDex page when the layout has two panes.
///
/// When two panes become one while a node is picked, its page opens full
/// screen, once NodeDex's route is on top again if something covers it.
class NodeDexWorkspace extends ConsumerStatefulWidget {
  const NodeDexWorkspace({super.key});

  @override
  ConsumerState<NodeDexWorkspace> createState() => _NodeDexWorkspaceState();
}

class _NodeDexWorkspaceState extends ConsumerState<NodeDexWorkspace>
    with LifecycleSafeMixin<NodeDexWorkspace> {
  final _collapsed = CollapsedPick<int>();

  @override
  Widget build(BuildContext context) {
    final decision = AdaptiveLayoutScope.maybeOf(context);
    final twoPanes = decision?.panes == 2;
    final picked = ref.watch(nodeDexPaneSelectionProvider);
    final openNow = _collapsed.track(
      twoPanes: twoPanes,
      picked: picked,
      routeIsCurrent: ModalRoute.of(context)?.isCurrent ?? true,
    );
    if (openNow != null) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _openFullScreen(openNow),
      );
    }

    return ListDetailPanes(
      listWidth: twoPanes ? decision!.listPaneWidth : null,
      list: const NodeDexScreen(),
      detail: (_) => _detailPane(picked),
    );
  }

  Widget _detailPane(int? picked) {
    if (picked == null) {
      return NoSelectionPlaceholder(label: context.l10n.nodesPaneNoSelection);
    }
    final openFullScreen = ref.watch(
      openTaggedRoutesProvider.select(
        (open) => open.containsKey(nodeDexDetailRouteName(picked)),
      ),
    );
    // Nothing to show while the picked node's page is open full screen on
    // top.
    if (openFullScreen) return const SizedBox.shrink();
    return NodeDexDetailScreen(
      key: ValueKey(picked),
      nodeNum: picked,
      inPane: true,
    );
  }

  void _openFullScreen(int nodeNum) {
    if (!mounted) return;
    if (ref
        .read(openTaggedRoutesProvider)
        .containsKey(nodeDexDetailRouteName(nodeNum))) {
      return;
    }
    Navigator.of(context).push(nodeDexDetailRoute(nodeNum));
  }
}
