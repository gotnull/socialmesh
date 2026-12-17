// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../services/sync/cloud_data_service.dart';

/// Deletes the signed-in user's cloud data (Cloud Sync and saved settings).
final cloudDataServiceProvider = Provider<CloudDataService>(
  (ref) => CloudDataService(),
);
