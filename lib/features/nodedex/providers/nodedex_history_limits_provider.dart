// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/logging.dart';
import '../services/nodedex_history_limits.dart';
import 'nodedex_providers.dart';

/// The user's choice about applying the NodeDex retention limits to history
/// recorded before they took effect.
class NodeDexHistoryLimitsNotifier
    extends AsyncNotifier<NodeDexHistoryLimitsDecision> {
  Future<NodeDexHistoryLimits> _limits() async =>
      NodeDexHistoryLimits(await SharedPreferences.getInstance());

  @override
  Future<NodeDexHistoryLimitsDecision> build() async =>
      (await _limits()).decision;

  /// Rows of older history the limits would delete or round if applied.
  Future<int> pendingCount() async {
    final limits = await _limits();
    final store = await ref.read(nodeDexStoreProvider.future);
    return store.countHistoryOutsideLimits(before: await limits.since());
  }

  /// Leave older history as it is. The user can still apply the limits later.
  Future<void> keep() async {
    await (await _limits()).setDecision(NodeDexHistoryLimitsDecision.kept);
    state = const AsyncData(NodeDexHistoryLimitsDecision.kept);
    AppLogging.nodeDex('History limits: older history kept');
  }

  /// Apply the limits to all history. Irreversible.
  Future<void> applyToAll() async {
    await ref.read(nodeDexProvider.notifier).applyHistoryLimitsToAll();
    await (await _limits()).setDecision(NodeDexHistoryLimitsDecision.applied);
    state = const AsyncData(NodeDexHistoryLimitsDecision.applied);
    AppLogging.nodeDex('History limits: applied to all history');
  }
}

final nodeDexHistoryLimitsProvider =
    AsyncNotifierProvider<
      NodeDexHistoryLimitsNotifier,
      NodeDexHistoryLimitsDecision
    >(NodeDexHistoryLimitsNotifier.new);
