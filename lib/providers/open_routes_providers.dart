// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// How many routes with each name are on the root navigator, kept by
/// `TaggedRouteObserver` in the app root. A list's detail pane never shows
/// an item whose tagged route is open, so no item is on screen twice.
class OpenTaggedRoutesNotifier extends Notifier<Map<String, int>> {
  @override
  Map<String, int> build() => const {};

  void opened(String routeName) =>
      state = {...state, routeName: (state[routeName] ?? 0) + 1};

  void closed(String routeName) {
    final count = (state[routeName] ?? 0) - 1;
    state = {
      for (final entry in state.entries)
        if (entry.key != routeName) entry.key: entry.value,
      if (count > 0) routeName: count,
    };
  }
}

final openTaggedRoutesProvider =
    NotifierProvider<OpenTaggedRoutesNotifier, Map<String, int>>(
      OpenTaggedRoutesNotifier.new,
    );
