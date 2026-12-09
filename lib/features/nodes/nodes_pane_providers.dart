// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// The node shown in the detail pane beside the node list, on windows with
/// two panes. Null shows the "pick a node" placeholder. UI state only.
class NodesPaneSelectionNotifier extends Notifier<int?> {
  @override
  int? build() => null;

  void select(int nodeNum) => state = nodeNum;

  void clear() => state = null;
}

final nodesPaneSelectionProvider =
    NotifierProvider<NodesPaneSelectionNotifier, int?>(
      NodesPaneSelectionNotifier.new,
    );

/// How many full-screen node detail routes are on the navigator per node,
/// kept by [NodeDetailRouteObserver]. The detail pane never shows a node
/// that is open full screen, so one node's detail is never on screen twice.
class OpenNodeDetailRoutesNotifier extends Notifier<Map<int, int>> {
  @override
  Map<int, int> build() => const {};

  void opened(int nodeNum) =>
      state = {...state, nodeNum: (state[nodeNum] ?? 0) + 1};

  void closed(int nodeNum) {
    final count = (state[nodeNum] ?? 0) - 1;
    state = {
      for (final entry in state.entries)
        if (entry.key != nodeNum) entry.key: entry.value,
      if (count > 0) nodeNum: count,
    };
  }
}

final openNodeDetailRoutesProvider =
    NotifierProvider<OpenNodeDetailRoutesNotifier, Map<int, int>>(
      OpenNodeDetailRoutesNotifier.new,
    );
