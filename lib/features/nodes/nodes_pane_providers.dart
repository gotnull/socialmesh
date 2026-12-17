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
