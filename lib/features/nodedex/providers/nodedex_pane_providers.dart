// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// The node shown in the detail pane beside the NodeDex list, on windows
/// with two panes. Null shows the "No node selected" placeholder. UI state
/// only; it ends when NodeDex closes, so reopening starts with no node.
class NodeDexPaneSelectionNotifier extends Notifier<int?> {
  @override
  int? build() => null;

  void select(int nodeNum) => state = nodeNum;
}

final nodeDexPaneSelectionProvider =
    NotifierProvider.autoDispose<NodeDexPaneSelectionNotifier, int?>(
      NodeDexPaneSelectionNotifier.new,
    );

/// The id of the group whose nodes are shown beside the groups list, on
/// windows with two panes. Null shows the "No group selected" placeholder.
/// UI state only, like [nodeDexPaneSelectionProvider].
class NodeGroupPaneSelectionNotifier extends Notifier<String?> {
  @override
  String? build() => null;

  void select(String groupId) => state = groupId;
}

final nodeGroupPaneSelectionProvider =
    NotifierProvider.autoDispose<NodeGroupPaneSelectionNotifier, String?>(
      NodeGroupPaneSelectionNotifier.new,
    );
