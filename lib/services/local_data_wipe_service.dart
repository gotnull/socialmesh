// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../core/logging.dart';
import '../core/radio_scope.dart';

/// Deletes all local SQLite database files and signal image caches.
///
/// Used during account deletion cascade (Sprint 006 W2.2) to ensure
/// no user data survives on-device after server-side wipe.
///
/// **Important:** SQLite database connections MUST be closed before deleting
/// their backing files. Deleting a file while SQLite still holds an open
/// file descriptor causes "vnode unlinked while in use" integrity errors
/// and subsequent "disk I/O error" failures. Callers should provide a
/// [closeAllDatabases] callback that closes every open database handle
/// before file deletion begins.
class LocalDataWipeService {
  /// Every SQLite database filename that lives directly under
  /// `getApplicationDocumentsDirectory()`.
  static const List<String> _dbFiles = [
    'messages.db',
    'signals.db',
    'telemetry.db',
    'routes.db',
    'nodedex.db',
    'traceroute_history.db',
    'automations.db',
    'widgets.db',
    'tak_events.db',
    'incidents.db',
    'tasks.db',
    'file_transfers.db',
    'mesh_services.db',
    // License-org cache. Rows are uid-keyed so another account cannot
    // read them, but account deletion must still remove the file.
    'license_org_cache.db',
    'mesh_incidents.db',
    'nodeboard_cache.db',
    'operations.db',
    'pet.db',
    'translation_cache.db',
    // Overlay endpoint identities and resource transfers.
    'endpoints.db',
    'overlay_transfers.db',
  ];

  /// Database in a subdirectory.
  static const String _dedupeDbPath = 'cache/mesh_seen_packets.db';

  /// Signal image cache directories under documents dir.
  static const List<String> _signalCacheDirs = [
    'signals/images',
    'signals/cache',
  ];

  /// Delete all local databases and signal image caches.
  ///
  /// When [closeAllDatabases] is provided it is awaited **before** any files
  /// are deleted, giving callers the chance to gracefully close every open
  /// SQLite connection. Skipping this step risks SQLite integrity errors.
  ///
  /// Best-effort: logs failures but does not throw. Returns the count of
  /// files successfully deleted.
  static Future<int> wipeAll({
    Future<void> Function()? closeAllDatabases,
  }) async {
    var deleted = 0;

    try {
      // Close all open database handles before touching the filesystem.
      if (closeAllDatabases != null) {
        AppLogging.auth(
          'LocalDataWipeService: closing all database connections',
        );
        try {
          await closeAllDatabases();
          AppLogging.auth(
            'LocalDataWipeService: all database connections closed',
          );
        } catch (e) {
          AppLogging.debug(
            'LocalDataWipeService: error closing databases (continuing): $e',
          );
        }
      }

      final dir = await getApplicationDocumentsDirectory();

      // Delete the databases in the root documents directory
      for (final dbFile in _dbFiles) {
        deleted += await _deleteFile(p.join(dir.path, dbFile));
        // Also delete SQLite journal/WAL files if present
        deleted += await _deleteFile(p.join(dir.path, '$dbFile-journal'));
        deleted += await _deleteFile(p.join(dir.path, '$dbFile-wal'));
        deleted += await _deleteFile(p.join(dir.path, '$dbFile-shm'));
      }

      // Delete dedup store in cache/ subdirectory
      deleted += await _deleteFile(p.join(dir.path, _dedupeDbPath));
      deleted += await _deleteFile(p.join(dir.path, '$_dedupeDbPath-journal'));
      deleted += await _deleteFile(p.join(dir.path, '$_dedupeDbPath-wal'));
      deleted += await _deleteFile(p.join(dir.path, '$_dedupeDbPath-shm'));

      // Delete every radio's scope directory. Scoped databases live under
      // `radios/<scope>/`, so the flat sweep above never reaches them.
      deleted += await _deleteDirectory(
        (await RadioScope.instance.scopeRootDirectory()).path,
      );

      // Delete signal image caches
      for (final cacheDir in _signalCacheDirs) {
        deleted += await _deleteDirectory(p.join(dir.path, cacheDir));
      }

      AppLogging.auth('LocalDataWipeService: deleted $deleted files');
    } catch (e) {
      AppLogging.debug('LocalDataWipeService.wipeAll error: $e');
    }

    return deleted;
  }

  static Future<int> _deleteFile(String path) async {
    try {
      final file = File(path);
      if (await file.exists()) {
        await file.delete();
        return 1;
      }
    } catch (e) {
      AppLogging.debug('LocalDataWipeService: failed to delete $path: $e');
    }
    return 0;
  }

  static Future<int> _deleteDirectory(String path) async {
    try {
      final dir = Directory(path);
      if (await dir.exists()) {
        final contents = await dir.list(recursive: true).toList();
        final count = contents.length;
        await dir.delete(recursive: true);
        return count;
      }
    } catch (e) {
      AppLogging.debug('LocalDataWipeService: failed to delete dir $path: $e');
    }
    return 0;
  }
}
