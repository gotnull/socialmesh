// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

// Marks files so the system leaves them out of device backups. On iOS this
// sets the isExcludedFromBackup resource value. Apple documents that ordinary
// file operations can clear the mark, so callers apply it again after the
// files change. Call only when PlatformCapabilities.supportsBackupExclusion.

import 'package:flutter/services.dart';

import '../logging.dart';

class BackupExclusion {
  const BackupExclusion();

  static const _channel = MethodChannel('socialmesh/backup');

  /// Marks every file in [paths] that exists. Returns how many were marked.
  Future<int> exclude(List<String> paths) async {
    if (paths.isEmpty) return 0;
    try {
      final marked =
          await _channel.invokeMethod<int>('exclude', {'paths': paths}) ?? 0;
      AppLogging.storage('BackupExclusion: marked $marked of ${paths.length}');
      return marked;
    } on PlatformException catch (e) {
      AppLogging.storage('BackupExclusion: failed: ${e.code} ${e.message}');
      return 0;
    }
  }
}
