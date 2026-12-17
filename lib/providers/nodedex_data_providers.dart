// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

// Cross-feature access to erasing NodeDex data.
//
// Settings and account screens need to clear NodeDex without importing the
// NodeDex feature module; `lib/providers/` is the sanctioned shared root.

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/radio_scope.dart';
import '../features/nodedex/providers/node_groups_provider.dart';
import '../features/nodedex/providers/nodedex_history_limits_provider.dart';
import '../features/nodedex/providers/nodedex_providers.dart';
import '../features/nodedex/services/nodedex_database.dart';
import '../features/nodedex/services/nodedex_history_limits.dart';
import '../services/sync/nodedex_cloud_data_service.dart';

/// Deletes the signed-in user's NodeDex copy from Cloud Sync.
final nodeDexCloudDataServiceProvider = Provider<NodeDexCloudDataService>(
  (ref) => NodeDexCloudDataService(),
);

/// Clears all NodeDex data on this device: the open database for the radio
/// in use, every other radio profile's NodeDex database, and the groups held
/// in memory, and the history-limits choice.
final clearLocalNodeDexProvider = Provider<Future<void> Function()>((ref) {
  return () async {
    await ref.read(nodeDexProvider.notifier).clearAll();
    await RadioScope.instance.deleteFromOtherScopes(NodeDexDatabase.fileName);
    await NodeDexHistoryLimits(await SharedPreferences.getInstance()).reset();
    ref.invalidate(nodeGroupsProvider);
    ref.invalidate(nodeDexHistoryLimitsProvider);
  };
});
