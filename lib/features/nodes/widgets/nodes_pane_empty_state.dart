// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)
import 'package:flutter/material.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/widgets/animated_empty_state.dart';

/// Shown in the detail pane beside the node list when it has no node to
/// show: before one is picked, or while the picked node is open full
/// screen on top.
class NodesPaneEmptyState extends StatelessWidget {
  const NodesPaneEmptyState({super.key, required this.openFullScreen});

  /// True while the picked node is open full screen.
  final bool openFullScreen;

  static const _icons = [
    Icons.hub_outlined,
    Icons.router_outlined,
    Icons.sensors,
    Icons.cell_tower,
  ];

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final config = openFullScreen
        ? AnimatedEmptyStateConfig(
            icons: _icons,
            taglines: [l10n.nodesPaneOpenFullScreenTagline],
            titlePrefix: l10n.nodesPaneOpenFullScreenTitlePrefix,
            titleKeyword: l10n.nodesPaneOpenFullScreenTitleKeyword,
            titleSuffix: l10n.nodesPaneOpenFullScreenTitleSuffix,
          )
        : AnimatedEmptyStateConfig(
            icons: _icons,
            taglines: [l10n.nodesPaneEmptyTagline],
            titlePrefix: l10n.nodesPaneEmptyTitlePrefix,
            titleKeyword: l10n.nodesPaneEmptyTitleKeyword,
            titleSuffix: l10n.nodesPaneEmptyTitleSuffix,
          );
    return AnimatedEmptyState(config: config);
  }
}
