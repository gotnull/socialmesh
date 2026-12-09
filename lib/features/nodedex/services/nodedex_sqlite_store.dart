// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

// NodeDex SQLite Store - persistent local storage backed by SQLite.
//
// Provides structured SQLite tables for query performance, relational
// integrity, and Cloud Sync support via an outbox pattern.

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:sqflite/sqflite.dart';

import '../../../core/logging.dart';
import '../../../utils/text_sanitizer.dart';
import '../../../services/protocol/sip/sip_types.dart';
import '../models/import_preview.dart';
import '../models/nodedex_entry.dart';
import '../models/observation_source.dart';
import '../services/sigil_generator.dart';
import 'nodedex_database.dart';

/// SQLite-backed persistent storage for NodeDex entries.
///
/// Provides relational queries, efficient filtering, and sync
/// outbox support for the NodeDex field journal.
class NodeDexSqliteStore {
  final NodeDexDatabase _database;

  /// In-memory cache of entries for fast synchronous reads.
  Map<int, NodeDexEntry>? _cache;

  /// Whether sync outbox enqueuing is enabled.
  bool syncEnabled = false;

  /// Whether entry content may be queued for upload.
  ///
  /// When false, only deletions are queued: no entry payload enters the
  /// outbox, so nothing about an observed node can leave the device.
  bool uploadsEnabled = false;

  /// Debounce timer for batched writes.
  Timer? _saveTimer;

  /// Pending entries to save in the next batch flush.
  final Map<int, NodeDexEntry> _pendingSaves = {};

  /// Debounce duration for batched saves.
  final Duration _saveDebounceDuration;

  /// Guard to prevent re-entrant flushes (which cause SQLite lock deadlock).
  bool _flushing = false;

  /// Tracks the active flush Future so dispose() can await it.
  Future<void>? _activeFlush;

  NodeDexSqliteStore(
    this._database, {
    this._saveDebounceDuration = const Duration(seconds: 2),
  });

  /// The underlying database instance.
  Database get _db => _database.database;

  /// Initialize the store by opening the database.
  Future<void> init() async {
    await _database.open();
    await _loadReAddCutoffs();
    AppLogging.storage('NodeDexSqliteStore: Initialized');
  }

  // ---------------------------------------------------------------------------
  // Clear and forget cutoffs
  // ---------------------------------------------------------------------------

  // When NodeDex was last cleared and when each node was forgotten. Kept in
  // sync_state, which survives a clear. A removed node is added again only
  // if the radio hears it after that time; otherwise the radio's stored node
  // list would bring every cleared or forgotten node straight back.
  static const String clearedAtKey = 'nodedex_cleared_at_ms';
  static const String forgottenKeyPrefix = 'nodedex_forgotten_ms:';
  DateTime? _clearedAt;
  final Map<int, DateTime> _forgottenAt = {};

  Future<void> _loadReAddCutoffs() async {
    _clearedAt = null;
    _forgottenAt.clear();
    final rows = await _db.query(
      NodeDexTables.syncState,
      where:
          '${NodeDexTables.colSyncKey} = ? OR ${NodeDexTables.colSyncKey} LIKE ?',
      whereArgs: [clearedAtKey, '$forgottenKeyPrefix%'],
    );
    for (final row in rows) {
      final key = row[NodeDexTables.colSyncKey] as String;
      final ms = int.tryParse(row[NodeDexTables.colSyncValue] as String? ?? '');
      if (ms == null) continue;
      final at = DateTime.fromMillisecondsSinceEpoch(ms);
      if (key == clearedAtKey) {
        _clearedAt = at;
      } else {
        final nodeNum = int.tryParse(key.substring(forgottenKeyPrefix.length));
        if (nodeNum != null) _forgottenAt[nodeNum] = at;
      }
    }
  }

  /// The time after which the radio must have heard [nodeNum] for NodeDex to
  /// add it again, or null when it was never cleared or forgotten.
  DateTime? reAddCutoff(int nodeNum) {
    final forgotten = _forgottenAt[nodeNum];
    final cleared = _clearedAt;
    if (forgotten == null) return cleared;
    if (cleared == null) return forgotten;
    return forgotten.isAfter(cleared) ? forgotten : cleared;
  }

  bool _isRemoved(int nodeNum) =>
      reAddCutoff(nodeNum) != null && !(_cache?.containsKey(nodeNum) ?? true);

  /// Whether the database is open and ready.
  bool get isReady => _database.isOpen;

  // ---------------------------------------------------------------------------
  // Read operations
  // ---------------------------------------------------------------------------

  /// Load all non-deleted NodeDex entries from SQLite.
  Future<List<NodeDexEntry>> loadAll() async {
    if (_cache != null) return _cache!.values.toList();

    try {
      final rows = await _db.query(
        NodeDexTables.entries,
        where: '${NodeDexTables.colDeleted} = 0',
      );

      final entries = <int, NodeDexEntry>{};
      for (final row in rows) {
        final nodeNum = row[NodeDexTables.colNodeNum] as int;
        entries[nodeNum] = await _rowToEntry(row);
      }

      _cache = entries;
      AppLogging.storage(
        'NodeDexSqliteStore: Loaded ${entries.length} entries',
      );
      return entries.values.toList();
    } catch (e) {
      AppLogging.storage('NodeDexSqliteStore: Error loading entries: $e');
      _cache = {};
      return [];
    }
  }

  /// Load all entries as a map keyed by nodeNum.
  Future<Map<int, NodeDexEntry>> loadAllAsMap() async {
    if (_cache != null) return Map<int, NodeDexEntry>.from(_cache!);
    final entries = await loadAll();
    return {for (final e in entries) e.nodeNum: e};
  }

  /// Get a single entry by node number.
  Future<NodeDexEntry?> getEntry(int nodeNum) async {
    if (_cache != null) return _cache![nodeNum];
    await loadAll();
    return _cache?[nodeNum];
  }

  /// Check if a node exists in the NodeDex.
  Future<bool> hasEntry(int nodeNum) async {
    if (_cache != null) return _cache!.containsKey(nodeNum);
    await loadAll();
    return _cache?.containsKey(nodeNum) ?? false;
  }

  /// Get the total number of non-deleted entries.
  Future<int> get entryCount async {
    if (_cache != null) return _cache!.length;
    await loadAll();
    return _cache?.length ?? 0;
  }

  // ---------------------------------------------------------------------------
  // Write operations
  // ---------------------------------------------------------------------------

  /// Save a single entry (upsert) with debounced disk write.
  void saveEntry(NodeDexEntry entry) {
    _cache ??= {};
    _cache![entry.nodeNum] = entry;
    _pendingSaves[entry.nodeNum] = entry;
    _scheduleSave();
  }

  /// Save multiple entries at once (batch upsert).
  void saveEntries(List<NodeDexEntry> entries) {
    _cache ??= {};
    for (final entry in entries) {
      _cache![entry.nodeNum] = entry;
      _pendingSaves[entry.nodeNum] = entry;
    }
    _scheduleSave();
  }

  /// Save a single entry immediately without debouncing.
  Future<void> saveEntryImmediate(NodeDexEntry entry) async {
    _cache ??= {};
    _cache![entry.nodeNum] = entry;
    _pendingSaves[entry.nodeNum] = entry;
    await _flushPendingSaves();
  }

  /// Delete a single entry by node number.
  ///
  /// Uses a soft-delete (tombstone) for sync support.
  Future<void> deleteEntry(int nodeNum) async {
    _cache?.remove(nodeNum);
    _pendingSaves.remove(nodeNum);

    try {
      final now = DateTime.now().millisecondsSinceEpoch;
      await _db.update(
        NodeDexTables.entries,
        {NodeDexTables.colDeleted: 1, NodeDexTables.colUpdatedAtMs: now},
        where: '${NodeDexTables.colNodeNum} = ?',
        whereArgs: [nodeNum],
      );

      if (syncEnabled) {
        await _enqueueOutbox('entry', 'node:$nodeNum', 'delete', '{}');
      }

      AppLogging.storage('NodeDexSqliteStore: Soft-deleted node $nodeNum');
    } catch (e) {
      AppLogging.storage('NodeDexSqliteStore: Error deleting entry: $e');
    }
  }

  /// Hard delete every NodeDex table in this database: entries and their
  /// history, the presence log, groups and sync bookkeeping.
  Future<void> clearAll({DateTime? now}) async {
    _cache = {};
    _pendingSaves.clear();
    _cancelPendingSave();
    final clearedAt = now ?? DateTime.now();

    try {
      await _db.transaction((txn) async {
        await txn.delete(NodeDexTables.syncOutbox);
        await txn.delete(NodeDexTables.coSeenEdges);
        await txn.delete(NodeDexTables.seenRegions);
        await txn.delete(NodeDexTables.observedFromRegions);
        await txn.delete(NodeDexTables.encounters);
        await txn.delete(NodeDexTables.identityChanges);
        await txn.delete(NodeDexTables.entries);
        await txn.delete(NodeDexTables.presenceTransitions);
        await txn.delete(NodeDexTables.nodeGroups);
        await txn.delete(NodeDexTables.groups);
        // syncState is kept: the pull watermark stops cloud copies written
        // before this clear from being pulled back into the empty store.
        await txn.delete(
          NodeDexTables.syncState,
          where: '${NodeDexTables.colSyncKey} LIKE ?',
          whereArgs: ['$forgottenKeyPrefix%'],
        );
        await txn.insert(NodeDexTables.syncState, {
          NodeDexTables.colSyncKey: clearedAtKey,
          NodeDexTables.colSyncValue: clearedAt.millisecondsSinceEpoch
              .toString(),
        }, conflictAlgorithm: ConflictAlgorithm.replace);
      });
      _clearedAt = clearedAt;
      _forgottenAt.clear();
      AppLogging.storage('NodeDexSqliteStore: Cleared all entries');
    } catch (e) {
      AppLogging.storage('NodeDexSqliteStore: Error clearing: $e');
    }
  }

  /// Hard delete everything NodeDex recorded about [nodeNum]: the entry, its
  /// encounters, areas, co-seen links, presence history, identity changes
  /// and group membership. The caller flushes pending saves first and
  /// reloads its entries after, so nothing in memory writes them back.
  Future<void> forgetNode(int nodeNum, {DateTime? now}) async {
    final forgottenAt = now ?? DateTime.now();
    _pendingSaves.remove(nodeNum);
    final byNode = '${NodeDexTables.colNodeNum} = ?';
    try {
      await _db.transaction((txn) async {
        for (final table in [
          NodeDexTables.encounters,
          NodeDexTables.seenRegions,
          NodeDexTables.observedFromRegions,
          NodeDexTables.identityChanges,
          NodeDexTables.nodeGroups,
          NodeDexTables.entries,
        ]) {
          await txn.delete(table, where: byNode, whereArgs: [nodeNum]);
        }
        await txn.delete(
          NodeDexTables.presenceTransitions,
          where: '${NodeDexTables.colPtNodeNum} = ?',
          whereArgs: [nodeNum],
        );
        await txn.delete(
          NodeDexTables.coSeenEdges,
          where:
              '${NodeDexTables.colEdgeA} = ? OR ${NodeDexTables.colEdgeB} = ?',
          whereArgs: [nodeNum, nodeNum],
        );
        await txn.delete(
          NodeDexTables.syncOutbox,
          where: '${NodeDexTables.colOutboxEntityId} = ?',
          whereArgs: ['node:$nodeNum'], // lint-allow: hardcoded-string
        );
        await txn.insert(NodeDexTables.syncState, {
          NodeDexTables.colSyncKey: '$forgottenKeyPrefix$nodeNum',
          NodeDexTables.colSyncValue: forgottenAt.millisecondsSinceEpoch
              .toString(),
        }, conflictAlgorithm: ConflictAlgorithm.replace);
      });
      _forgottenAt[nodeNum] = forgottenAt;
      _cache = null;
      await loadAll();
      AppLogging.storage('NodeDexSqliteStore: Forgot node $nodeNum');
    } catch (e) {
      AppLogging.storage('NodeDexSqliteStore: Error forgetting node: $e');
      rethrow;
    }
  }

  /// Delete every saved position and area: encounter coordinates, the areas
  /// nodes broadcast from and the areas this radio was in. Encounters keep
  /// their time, signal and distance. The caller flushes pending saves first
  /// and reloads its entries after.
  Future<void> clearLocationHistory() async {
    try {
      late int positions, regions, observedFrom;
      await _db.transaction((txn) async {
        positions = await txn.rawUpdate(
          'UPDATE $_enc SET $_lat = NULL, $_lon = NULL ' // lint-allow: hardcoded-string
          'WHERE $_lat IS NOT NULL OR $_lon IS NOT NULL', // lint-allow: hardcoded-string
        );
        regions = await txn.delete(NodeDexTables.seenRegions);
        observedFrom = await txn.delete(NodeDexTables.observedFromRegions);
      });
      _cache = null;
      await loadAll();
      AppLogging.storage(
        'NodeDexSqliteStore: Cleared $positions positions and '
        '${regions + observedFrom} areas',
      );
    } catch (e) {
      AppLogging.storage('NodeDexSqliteStore: Error clearing locations: $e');
      rethrow;
    }
  }

  /// Auto-prune to keep at most [maxEntries] rows, deleting oldest by
  /// updated_at_ms. Call on app launch to bound storage growth.
  static const int maxEntries = 10000;

  // Retention for observation history about other people's radios (owner
  // decision, 8th Dec 2026). Each node keeps its newest sighting position at
  // full precision for the map; older positions are rounded to about 110 m,
  // which the traits and map do not need finer than, and dropped after 90
  // days. The sighting itself (time, signal, distance) is kept.
  static const Duration presenceRetention = Duration(days: 30);
  static const Duration sightingPositionRetention = Duration(days: 90);
  static const Duration regionRetention = Duration(days: 365);
  static const int olderPositionDecimals = 3;

  // Rows written before [protectBefore] are left exactly as they are: the
  // user decides once whether history recorded before the limits existed is
  // trimmed (owner decision, 8th Dec 2026: never silently delete or modify
  // existing local history).
  String get _enc => NodeDexTables.encounters;
  String get _lat => NodeDexTables.colEncLat;
  String get _lon => NodeDexTables.colEncLon;
  String get _ts => NodeDexTables.colEncTsMs;

  // Sightings whose position is not the newest one recorded for the node.
  String get _notNewestPosition =>
      '${NodeDexTables.colEncId} NOT IN (SELECT e.${NodeDexTables.colEncId} ' // lint-allow: hardcoded-string
      'FROM $_enc e WHERE e.$_ts = (SELECT MAX(n.$_ts) FROM $_enc n ' // lint-allow: hardcoded-string
      'WHERE n.${NodeDexTables.colNodeNum} = e.${NodeDexTables.colNodeNum} ' // lint-allow: hardcoded-string
      'AND n.$_lat IS NOT NULL AND n.$_lon IS NOT NULL))'; // lint-allow: hardcoded-string

  String get _unrounded =>
      '($_lat != ROUND($_lat, $olderPositionDecimals) ' // lint-allow: hardcoded-string
      'OR $_lon != ROUND($_lon, $olderPositionDecimals))'; // lint-allow: hardcoded-string

  /// Apply the retention limits above to rows recorded at or after
  /// [protectBefore], or to every row when it is null. Call on app launch,
  /// before entries are loaded, and through [NodeDexNotifier] when the user
  /// applies the limits to older history: saves rewrite child rows from the
  /// in-memory entries, so the limits must reach the database before
  /// anything is cached.
  Future<void> applyRetentionLimits({
    DateTime? now,
    DateTime? protectBefore,
  }) async {
    final nowMs = (now ?? DateTime.now()).millisecondsSinceEpoch;
    final fromMs = protectBefore?.millisecondsSinceEpoch ?? 0;
    try {
      late int presence, dropped, rounded, regions, observedFrom;
      await _db.transaction((txn) async {
        presence = await txn.delete(
          NodeDexTables.presenceTransitions,
          where:
              '${NodeDexTables.colPtTsMs} < ? AND ${NodeDexTables.colPtTsMs} >= ?',
          whereArgs: [nowMs - presenceRetention.inMilliseconds, fromMs],
        );
        dropped = await txn.rawUpdate(
          'UPDATE $_enc SET $_lat = NULL, $_lon = NULL ' // lint-allow: hardcoded-string
          'WHERE $_ts < ? AND $_ts >= ? ' // lint-allow: hardcoded-string
          'AND ($_lat IS NOT NULL OR $_lon IS NOT NULL)', // lint-allow: hardcoded-string
          [nowMs - sightingPositionRetention.inMilliseconds, fromMs],
        );
        rounded = await txn.rawUpdate(
          'UPDATE $_enc SET $_lat = ROUND($_lat, ?), $_lon = ROUND($_lon, ?) ' // lint-allow: hardcoded-string
          'WHERE $_ts >= ? AND $_lat IS NOT NULL AND $_lon IS NOT NULL ' // lint-allow: hardcoded-string
          'AND $_unrounded AND $_notNewestPosition', // lint-allow: hardcoded-string
          [olderPositionDecimals, olderPositionDecimals, fromMs],
        );
        final regionCutoff = nowMs - regionRetention.inMilliseconds;
        final regionWhere =
            '${NodeDexTables.colRegionLastSeenMs} < ? AND ${NodeDexTables.colRegionLastSeenMs} >= ?';
        regions = await txn.delete(
          NodeDexTables.seenRegions,
          where: regionWhere,
          whereArgs: [regionCutoff, fromMs],
        );
        observedFrom = await txn.delete(
          NodeDexTables.observedFromRegions,
          where: regionWhere,
          whereArgs: [regionCutoff, fromMs],
        );
      });
      // Reload the cache now rather than leaving it empty: a save arriving
      // while it is empty would rebuild it with that one entry, and every
      // reader would then see a NodeDex holding only that node.
      _cache = null;
      await loadAll();
      AppLogging.storage(
        'NodeDexSqliteStore: Retention removed $presence presence rows, '
        'dropped $dropped and rounded $rounded sighting positions, '
        'expired ${regions + observedFrom} regions',
      );
    } catch (e) {
      AppLogging.storage('NodeDexSqliteStore: Retention error: $e');
    }
  }

  /// How many rows recorded before [before] the retention limits would
  /// delete or round if the user applied them to that older history.
  Future<int> countHistoryOutsideLimits({
    required DateTime before,
    DateTime? now,
  }) async {
    final nowMs = (now ?? DateTime.now()).millisecondsSinceEpoch;
    final beforeMs = before.millisecondsSinceEpoch;
    try {
      Future<int> count(String sql, List<Object> args) async =>
          (await _db.rawQuery(sql, args)).first.values.first as int? ?? 0;
      final regionCutoff = nowMs - regionRetention.inMilliseconds;
      final last = NodeDexTables.colRegionLastSeenMs;
      return await count(
            'SELECT COUNT(*) FROM ${NodeDexTables.presenceTransitions} ' // lint-allow: hardcoded-string
            'WHERE ${NodeDexTables.colPtTsMs} < ? AND ${NodeDexTables.colPtTsMs} < ?', // lint-allow: hardcoded-string
            [nowMs - presenceRetention.inMilliseconds, beforeMs],
          ) +
          await count(
            'SELECT COUNT(*) FROM $_enc WHERE $_ts < ? ' // lint-allow: hardcoded-string
            'AND $_lat IS NOT NULL AND $_lon IS NOT NULL ' // lint-allow: hardcoded-string
            'AND ($_ts < ? OR ($_unrounded AND $_notNewestPosition))', // lint-allow: hardcoded-string
            [beforeMs, nowMs - sightingPositionRetention.inMilliseconds],
          ) +
          await count(
            'SELECT COUNT(*) FROM ${NodeDexTables.seenRegions} ' // lint-allow: hardcoded-string
            'WHERE $last < ? AND $last < ?', // lint-allow: hardcoded-string
            [regionCutoff, beforeMs],
          ) +
          await count(
            'SELECT COUNT(*) FROM ${NodeDexTables.observedFromRegions} ' // lint-allow: hardcoded-string
            'WHERE $last < ? AND $last < ?', // lint-allow: hardcoded-string
            [regionCutoff, beforeMs],
          );
    } catch (e) {
      AppLogging.storage('NodeDexSqliteStore: Retention count error: $e');
      return 0;
    }
  }

  Future<int> pruneExcessEntries() async {
    try {
      final count = await entryCount;
      if (count <= maxEntries) return 0;

      final excess = count - maxEntries;
      // Delete the oldest non-deleted entries beyond the cap
      final deleted = await _db.rawDelete(
        '''
        DELETE FROM ${NodeDexTables.entries}
        WHERE ${NodeDexTables.colNodeNum} IN (
          SELECT ${NodeDexTables.colNodeNum}
          FROM ${NodeDexTables.entries}
          WHERE ${NodeDexTables.colDeleted} = 0
          ORDER BY ${NodeDexTables.colUpdatedAtMs} ASC
          LIMIT ?
        )
      ''',
        [excess],
      );

      if (deleted > 0) {
        _cache = null; // Invalidate cache after pruning
        AppLogging.storage(
          'NodeDexSqliteStore: Pruned $deleted entries (cap=$maxEntries)',
        );
      }
      return deleted;
    } catch (e) {
      AppLogging.storage('NodeDexSqliteStore: Prune error: $e');
      return 0;
    }
  }

  // ---------------------------------------------------------------------------
  // Identity tracking (v13)
  // ---------------------------------------------------------------------------

  /// Resolve the active identity of [existing] against the latest observed
  /// Meshtastic User.public_key. Three outcomes:
  ///
  /// - [IdentityResolutionOutcome.unchanged]: pubkey matches the row's
  ///   recorded identity, or no pubkey was observed. The original entry
  ///   is returned untouched.
  /// - [IdentityResolutionOutcome.backfilled]: the row had no recorded
  ///   pubkey and is now stamped with the observed one. Stats are
  ///   preserved. No DB write here - the caller's normal save
  ///   pipeline will pick up the change.
  /// - [IdentityResolutionOutcome.rotated]: the observed pubkey differs
  ///   from the recorded one. The active row's pubkey column is updated
  ///   in place, the change counter bumps, and a row is logged to
  ///   [NodeDexTables.identityChanges] so the activity timeline surfaces
  ///   the rotation. The entry's stats (encounters, regions, max range
  ///   etc.) are NOT reset, because the physical device is continuous
  ///   across a firmware reset: the antenna hasn't moved, range it can
  ///   reach is unchanged, regions and encounter history remain valid.
  ///   What rotates is the cryptographic identity only.
  Future<IdentityResolution> resolveIdentity({
    required NodeDexEntry existing,
    required Uint8List? observedPubkey,
    DateTime? now,
  }) async {
    final timestamp = now ?? DateTime.now();
    final pk = observedPubkey;
    if (pk == null || pk.isEmpty) {
      return IdentityResolution(
        entry: existing,
        outcome: IdentityResolutionOutcome.unchanged,
      );
    }

    final current = existing.identityPubkey;
    if (current == null || current.isEmpty) {
      final backfilled = existing.copyWith(
        identityPubkey: pk,
        identityObservedAt: timestamp,
      );
      _cache?[existing.nodeNum] = backfilled;
      AppLogging.nodeDex(
        'Identity backfilled: node ${existing.nodeNum}, '
        'pubkey=${_pubkeyFingerprint(pk)}',
      );
      return IdentityResolution(
        entry: backfilled,
        outcome: IdentityResolutionOutcome.backfilled,
      );
    }

    if (_pubkeysEqual(current, pk)) {
      return IdentityResolution(
        entry: existing,
        outcome: IdentityResolutionOutcome.unchanged,
      );
    }

    // Rotation: log the change, update pubkey + counter in place.
    // Stats are intentionally preserved because the physical device is
    // continuous across a firmware reset (antenna, location, range and
    // historical encounters all remain valid).
    final rotated = existing.copyWith(
      identityPubkey: pk,
      identityObservedAt: timestamp,
      identityChangeCount: existing.identityChangeCount + 1,
      lastIdentityChangeAt: timestamp,
    );

    try {
      await _db.transaction((txn) async {
        await txn.insert(NodeDexTables.identityChanges, {
          NodeDexTables.colNodeNum: existing.nodeNum,
          NodeDexTables.colIcPreviousPubkey: current,
          NodeDexTables.colIcNewPubkey: pk,
          NodeDexTables.colIcTsMs: timestamp.millisecondsSinceEpoch,
        });
        await _upsertEntryInTxn(txn, rotated);
      });
      _cache?[existing.nodeNum] = rotated;
      _pendingSaves.remove(existing.nodeNum);
      AppLogging.nodeDex(
        'Identity rotation logged: node ${existing.nodeNum}, '
        'prev=${_pubkeyFingerprint(current)}, '
        'next=${_pubkeyFingerprint(pk)}, '
        'changeCount=${rotated.identityChangeCount}',
      );
    } catch (e) {
      AppLogging.storage(
        'NodeDexSqliteStore: Identity rotation failed for '
        'node ${existing.nodeNum}: $e',
      );
      return IdentityResolution(
        entry: existing,
        outcome: IdentityResolutionOutcome.unchanged,
      );
    }

    return IdentityResolution(
      entry: rotated,
      outcome: IdentityResolutionOutcome.rotated,
    );
  }

  /// Load the logged identity changes for [nodeNum], newest-first.
  /// Returns an empty list if the node has never had a recorded rotation.
  Future<List<IdentityChangeRecord>> getIdentityChanges(int nodeNum) async {
    if (!_database.isOpen) return const [];
    try {
      final rows = await _db.query(
        NodeDexTables.identityChanges,
        where: '${NodeDexTables.colNodeNum} = ?',
        whereArgs: [nodeNum],
        orderBy: '${NodeDexTables.colIcTsMs} DESC',
      );
      return rows.map(_rowToIdentityChangeRecord).toList();
    } catch (e) {
      AppLogging.storage(
        'NodeDexSqliteStore: getIdentityChanges failed for $nodeNum: $e',
      );
      return const [];
    }
  }

  IdentityChangeRecord _rowToIdentityChangeRecord(Map<String, Object?> row) {
    final prev = row[NodeDexTables.colIcPreviousPubkey];
    final next = row[NodeDexTables.colIcNewPubkey] as List<int>;
    return IdentityChangeRecord(
      changeId: row[NodeDexTables.colIcId] as int,
      nodeNum: row[NodeDexTables.colNodeNum] as int,
      previousPubkey: prev == null
          ? null
          : Uint8List.fromList((prev as List<int>)),
      newPubkey: Uint8List.fromList(next),
      timestamp: DateTime.fromMillisecondsSinceEpoch(
        row[NodeDexTables.colIcTsMs] as int,
      ),
    );
  }

  static bool _pubkeysEqual(Uint8List a, Uint8List b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  static String _pubkeyFingerprint(Uint8List pk) {
    final buf = StringBuffer();
    final take = pk.length < 4 ? pk.length : 4;
    for (var i = 0; i < take; i++) {
      buf.write(pk[i].toRadixString(16).padLeft(2, '0'));
    }
    return buf.toString();
  }

  // ---------------------------------------------------------------------------
  // Social tag and user note
  // ---------------------------------------------------------------------------

  /// Set the social tag for a node.
  Future<void> setSocialTag(int nodeNum, NodeSocialTag? tag) async {
    final entry = _cache?[nodeNum];
    if (entry == null) return;

    final updated = tag != null
        ? entry.copyWith(socialTag: tag)
        : entry.copyWith(clearSocialTag: true);
    saveEntry(updated);
  }

  /// Set the user note for a node.
  Future<void> setUserNote(int nodeNum, String? note) async {
    final entry = _cache?[nodeNum];
    if (entry == null) return;

    final trimmed = note?.trim();
    final updated = (trimmed == null || trimmed.isEmpty)
        ? entry.copyWith(clearUserNote: true)
        : entry.copyWith(
            userNote: trimmed.length > 280
                ? trimmed.substring(0, 280)
                : trimmed,
          );
    saveEntry(updated);
  }

  // ---------------------------------------------------------------------------
  // Batch / flush internals
  // ---------------------------------------------------------------------------

  void _scheduleSave() {
    _saveTimer?.cancel();
    _saveTimer = Timer(_saveDebounceDuration, _flushPendingSaves);
  }

  void _cancelPendingSave() {
    _saveTimer?.cancel();
    _saveTimer = null;
  }

  /// Flush all pending saves to SQLite in a single transaction.
  Future<void> _flushPendingSaves() async {
    _cancelPendingSave();
    if (_pendingSaves.isEmpty) return;
    if (!_database.isOpen) {
      _pendingSaves.clear();
      return;
    }
    if (_flushing) {
      // Re-schedule so pending entries are not lost.
      _scheduleSave();
      return;
    }
    _flushing = true;

    _cache ??= {};
    for (final entry in _pendingSaves.entries) {
      _cache![entry.key] = entry.value;
    }

    final toWrite = Map<int, NodeDexEntry>.from(_pendingSaves);
    _pendingSaves.clear();

    final completer = Completer<void>();
    _activeFlush = completer.future;

    try {
      await _db.transaction((txn) async {
        for (final entry in toWrite.values) {
          await _upsertEntryInTxn(txn, entry);
        }
      });
      AppLogging.debug(
        'NodeDexSqliteStore: Flushed ${toWrite.length} pending saves',
      );
    } catch (e) {
      AppLogging.storage('NodeDexSqliteStore: Error flushing saves: $e');
    } finally {
      _flushing = false;
      completer.complete();
      _activeFlush = null;
    }
  }

  /// Force flush any pending saves.
  Future<void> flush() async {
    // Wait for any in-flight flush to complete first.
    await _activeFlush;
    await _flushPendingSaves();
  }

  /// Dispose the store.
  Future<void> dispose() async {
    _cancelPendingSave();
    // Wait for any in-flight flush (e.g. from an unawaited onDispose callback).
    // Use a timeout to prevent hanging if the flush Future never completes
    // (e.g. when triggered inside fakeAsync where FFI futures are orphaned).
    if (_activeFlush != null) {
      await _activeFlush!.timeout(const Duration(seconds: 5), onTimeout: () {});
    }
    _activeFlush = null;
    // Flush remaining pending saves.
    await _flushPendingSaves();
    _cache = null;
    await _database.close();
  }

  // ---------------------------------------------------------------------------
  // Internal: Entry upsert in transaction
  // ---------------------------------------------------------------------------

  /// Upsert a full NodeDexEntry and all its child rows within a transaction.
  Future<void> _upsertEntryInTxn(Transaction txn, NodeDexEntry entry) async {
    final now = DateTime.now().millisecondsSinceEpoch;

    // Upsert the main entry row.
    await txn.insert(
      NodeDexTables.entries,
      _entryToRow(entry, now),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );

    // Replace encounters: delete old, insert current list.
    await txn.delete(
      NodeDexTables.encounters,
      where: '${NodeDexTables.colNodeNum} = ?',
      whereArgs: [entry.nodeNum],
    );
    for (final enc in entry.encounters) {
      await txn.insert(NodeDexTables.encounters, {
        NodeDexTables.colNodeNum: entry.nodeNum,
        NodeDexTables.colEncTsMs: enc.timestamp.millisecondsSinceEpoch,
        NodeDexTables.colEncDistance: enc.distanceMeters,
        NodeDexTables.colEncSnr: enc.snr?.toDouble(),
        NodeDexTables.colEncRssi: enc.rssi?.toDouble(),
        NodeDexTables.colEncLat: enc.latitude,
        NodeDexTables.colEncLon: enc.longitude,
        NodeDexTables.colEncCreatedAtMs: now,
        NodeDexTables.colEncObservedOnPreset: enc.observedOnPreset,
        NodeDexTables.colEncFreqOffset: enc.frequencyOffset,
      });
    }

    // Replace regions: delete old, insert current list.
    await txn.delete(
      NodeDexTables.seenRegions,
      where: '${NodeDexTables.colNodeNum} = ?',
      whereArgs: [entry.nodeNum],
    );
    for (final region in entry.seenRegions) {
      await txn.insert(NodeDexTables.seenRegions, {
        NodeDexTables.colNodeNum: entry.nodeNum,
        NodeDexTables.colRegionKey: region.regionId,
        NodeDexTables.colRegionLabel: region.label,
        NodeDexTables.colRegionFirstSeenMs:
            region.firstSeen.millisecondsSinceEpoch,
        NodeDexTables.colRegionLastSeenMs:
            region.lastSeen.millisecondsSinceEpoch,
        NodeDexTables.colRegionCount: region.encounterCount,
      });
    }

    // Replace observed-from regions: delete old, insert current list.
    await txn.delete(
      NodeDexTables.observedFromRegions,
      where: '${NodeDexTables.colNodeNum} = ?',
      whereArgs: [entry.nodeNum],
    );
    for (final region in entry.observedFromRegions) {
      await txn.insert(NodeDexTables.observedFromRegions, {
        NodeDexTables.colNodeNum: entry.nodeNum,
        NodeDexTables.colRegionKey: region.regionId,
        NodeDexTables.colRegionLabel: region.label,
        NodeDexTables.colRegionFirstSeenMs:
            region.firstSeen.millisecondsSinceEpoch,
        NodeDexTables.colRegionLastSeenMs:
            region.lastSeen.millisecondsSinceEpoch,
        NodeDexTables.colRegionCount: region.encounterCount,
      });
    }

    // Upsert co-seen edges (canonical ordering: a < b).
    for (final coSeenEntry in entry.coSeenNodes.entries) {
      final other = coSeenEntry.key;
      final rel = coSeenEntry.value;
      final a = entry.nodeNum < other ? entry.nodeNum : other;
      final b = entry.nodeNum < other ? other : entry.nodeNum;

      await txn.insert(NodeDexTables.coSeenEdges, {
        NodeDexTables.colEdgeA: a,
        NodeDexTables.colEdgeB: b,
        NodeDexTables.colEdgeFirstSeenMs: rel.firstSeen.millisecondsSinceEpoch,
        NodeDexTables.colEdgeLastSeenMs: rel.lastSeen.millisecondsSinceEpoch,
        NodeDexTables.colEdgeCount: rel.count,
        NodeDexTables.colEdgeMessageCount: rel.messageCount,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    }

    // Enqueue sync outbox if enabled.
    if (syncEnabled && uploadsEnabled) {
      final payload = jsonEncode(entry.toJson());
      await _enqueueOutboxInTxn(
        txn,
        'entry',
        'node:${entry.nodeNum}', // lint-allow: hardcoded-string
        'upsert',
        payload,
      );
    }
  }

  /// Convert an entry to a flat row map for the entries table.
  Map<String, Object?> _entryToRow(NodeDexEntry entry, int updatedAtMs) {
    return {
      NodeDexTables.colNodeNum: entry.nodeNum,
      NodeDexTables.colFirstSeenMs: entry.firstSeen.millisecondsSinceEpoch,
      NodeDexTables.colLastSeenMs: entry.lastSeen.millisecondsSinceEpoch,
      NodeDexTables.colEncounterCount: entry.encounterCount,
      NodeDexTables.colMaxDistance: entry.maxDistanceSeen,
      NodeDexTables.colBestSnr: entry.bestSnr,
      NodeDexTables.colBestRssi: entry.bestRssi,
      NodeDexTables.colMessageCount: entry.messageCount,
      NodeDexTables.colSocialTag: entry.socialTag?.index,
      NodeDexTables.colSocialTagUpdatedAtMs: entry.socialTagUpdatedAtMs,
      NodeDexTables.colUserNote: entry.userNote,
      NodeDexTables.colUserNoteUpdatedAtMs: entry.userNoteUpdatedAtMs,
      NodeDexTables.colLocalNickname: entry.localNickname,
      NodeDexTables.colLocalNicknameUpdatedAtMs: entry.localNicknameUpdatedAtMs,
      NodeDexTables.colSigilJson: entry.sigil != null
          ? jsonEncode(entry.sigil!.toJson())
          : jsonEncode(SigilGenerator.generate(entry.nodeNum).toJson()),
      NodeDexTables.colLastKnownName: entry.lastKnownName,
      NodeDexTables.colLastKnownHardware: entry.lastKnownHardware,
      NodeDexTables.colLastKnownRole: entry.lastKnownRole,
      NodeDexTables.colLastKnownFirmware: entry.lastKnownFirmware,
      NodeDexTables.colSchemaVersion: 1,
      NodeDexTables.colUpdatedAtMs: updatedAtMs,
      NodeDexTables.colDeleted: 0,
      NodeDexTables.colSipCapable: entry.sipCapable == true ? 1 : null,
      NodeDexTables.colSipPubkey: entry.sipPubkey,
      NodeDexTables.colSipPersonaId: entry.sipPersonaId,
      NodeDexTables.colSipIdentityState: entry.sipIdentityState?.name,
      NodeDexTables.colSipDisplayName: entry.sipDisplayName,
      NodeDexTables.colMrrpServiceIds: entry.mrrpServiceIds,
      NodeDexTables.colLastObservedOnPreset: entry.lastObservedOnPreset,
      NodeDexTables.colLastObservedFreqOffset:
          entry.lastObservedFrequencyOffset,
      NodeDexTables.colFirstUsedAtMs: entry.firstUsedAt?.millisecondsSinceEpoch,
      NodeDexTables.colLastUsedAtMs: entry.lastUsedAt?.millisecondsSinceEpoch,
      NodeDexTables.colLastObservationSource:
          entry.lastObservationSource?.storageString,
      NodeDexTables.colLastHopsAway: entry.lastHopsAway,
      NodeDexTables.colIdentityPubkey: entry.identityPubkey,
      NodeDexTables.colIdentityObservedAtMs:
          entry.identityObservedAt?.millisecondsSinceEpoch,
      NodeDexTables.colIdentityChangeCount: entry.identityChangeCount,
      NodeDexTables.colLastIdentityChangeAtMs:
          entry.lastIdentityChangeAt?.millisecondsSinceEpoch,
    };
  }

  /// Sanitised form of a peer- or cloud-supplied name column.
  ///
  /// Name columns are written raw: the live capture path sanitises upstream,
  /// but the cloud-sync pull writes straight from Firestore and rows predating
  /// that upstream guard were never repaired. C0/C1 control characters are
  /// valid UTF-8, so SQLite stores and returns them untouched, and they crash
  /// the native paragraph builder when the name reaches a `Text`. Sanitising
  /// on read covers every source without needing a backfill migration.
  static String? _sanitizedColumn(Object? value) {
    if (value is! String || value.isEmpty) return null;
    final sanitized = sanitizeExternalText(value);
    return sanitized.isEmpty ? null : sanitized;
  }

  /// Reconstruct a [NodeDexEntry] from a database row and its child rows.
  Future<NodeDexEntry> _rowToEntry(Map<String, Object?> row) async {
    final nodeNum = row[NodeDexTables.colNodeNum] as int;

    // Load encounters.
    final encRows = await _db.query(
      NodeDexTables.encounters,
      where: '${NodeDexTables.colNodeNum} = ?',
      whereArgs: [nodeNum],
      orderBy: '${NodeDexTables.colEncTsMs} ASC',
    );
    final encounters = encRows.map(_rowToEncounter).toList();

    // Load regions.
    final regionRows = await _db.query(
      NodeDexTables.seenRegions,
      where: '${NodeDexTables.colNodeNum} = ?',
      whereArgs: [nodeNum],
    );
    final regions = regionRows.map(_rowToRegion).toList();

    // Load observed-from regions (v14).
    final observedFromRows = await _db.query(
      NodeDexTables.observedFromRegions,
      where: '${NodeDexTables.colNodeNum} = ?',
      whereArgs: [nodeNum],
    );
    final observedFromRegions = observedFromRows.map(_rowToRegion).toList();

    // Load co-seen edges for this node.
    final edgeRows = await _db.query(
      NodeDexTables.coSeenEdges,
      where: '${NodeDexTables.colEdgeA} = ? OR ${NodeDexTables.colEdgeB} = ?',
      whereArgs: [nodeNum, nodeNum],
    );
    final coSeen = <int, CoSeenRelationship>{};
    for (final eRow in edgeRows) {
      final a = eRow[NodeDexTables.colEdgeA] as int;
      final b = eRow[NodeDexTables.colEdgeB] as int;
      final other = a == nodeNum ? b : a;
      coSeen[other] = CoSeenRelationship(
        count: eRow[NodeDexTables.colEdgeCount] as int,
        firstSeen: DateTime.fromMillisecondsSinceEpoch(
          eRow[NodeDexTables.colEdgeFirstSeenMs] as int,
        ),
        lastSeen: DateTime.fromMillisecondsSinceEpoch(
          eRow[NodeDexTables.colEdgeLastSeenMs] as int,
        ),
        messageCount: eRow[NodeDexTables.colEdgeMessageCount] as int? ?? 0,
      );
    }

    // Parse sigil.
    SigilData? sigil;
    final sigilStr = row[NodeDexTables.colSigilJson] as String?;
    if (sigilStr != null && sigilStr.isNotEmpty) {
      try {
        sigil = SigilData.fromJson(
          jsonDecode(sigilStr) as Map<String, dynamic>,
        );
      } catch (_) {
        sigil = SigilGenerator.generate(nodeNum);
      }
    } else {
      sigil = SigilGenerator.generate(nodeNum);
    }

    // Parse social tag.
    final tagIndex = row[NodeDexTables.colSocialTag] as int?;
    NodeSocialTag? socialTag;
    if (tagIndex != null &&
        tagIndex >= 0 &&
        tagIndex < NodeSocialTag.values.length) {
      socialTag = NodeSocialTag.values[tagIndex];
    }

    // Parse SIP identity state.
    SipIdentityState? sipState;
    final sipStateName = row[NodeDexTables.colSipIdentityState] as String?;
    if (sipStateName != null) {
      sipState = SipIdentityState.values
          .where((s) => s.name == sipStateName)
          .firstOrNull;
    }

    return NodeDexEntry(
      nodeNum: nodeNum,
      firstSeen: DateTime.fromMillisecondsSinceEpoch(
        row[NodeDexTables.colFirstSeenMs] as int,
      ),
      lastSeen: DateTime.fromMillisecondsSinceEpoch(
        row[NodeDexTables.colLastSeenMs] as int,
      ),
      encounterCount: row[NodeDexTables.colEncounterCount] as int? ?? 1,
      maxDistanceSeen: (row[NodeDexTables.colMaxDistance] as num?)?.toDouble(),
      bestSnr: row[NodeDexTables.colBestSnr] as int?,
      bestRssi: row[NodeDexTables.colBestRssi] as int?,
      messageCount: row[NodeDexTables.colMessageCount] as int? ?? 0,
      socialTag: socialTag,
      socialTagUpdatedAtMs: row[NodeDexTables.colSocialTagUpdatedAtMs] as int?,
      userNote: row[NodeDexTables.colUserNote] as String?,
      userNoteUpdatedAtMs: row[NodeDexTables.colUserNoteUpdatedAtMs] as int?,
      encounters: encounters,
      seenRegions: regions,
      observedFromRegions: observedFromRegions,
      coSeenNodes: coSeen,
      sigil: sigil,
      lastKnownName: _sanitizedColumn(row[NodeDexTables.colLastKnownName]),
      lastKnownHardware: row[NodeDexTables.colLastKnownHardware] as String?,
      lastKnownRole: row[NodeDexTables.colLastKnownRole] as String?,
      lastKnownFirmware: row[NodeDexTables.colLastKnownFirmware] as String?,
      localNickname: _sanitizedColumn(row[NodeDexTables.colLocalNickname]),
      localNicknameUpdatedAtMs:
          row[NodeDexTables.colLocalNicknameUpdatedAtMs] as int?,
      sipCapable: row[NodeDexTables.colSipCapable] == 1 ? true : null,
      sipPubkey: row[NodeDexTables.colSipPubkey] != null
          ? Uint8List.fromList((row[NodeDexTables.colSipPubkey] as List<int>))
          : null,
      sipPersonaId: row[NodeDexTables.colSipPersonaId] != null
          ? Uint8List.fromList(
              (row[NodeDexTables.colSipPersonaId] as List<int>),
            )
          : null,
      sipIdentityState: sipState,
      sipDisplayName: _sanitizedColumn(row[NodeDexTables.colSipDisplayName]),
      mrrpServiceIds: row[NodeDexTables.colMrrpServiceIds] as String?,
      lastObservedOnPreset: row[NodeDexTables.colLastObservedOnPreset] as int?,
      lastObservedFrequencyOffset:
          (row[NodeDexTables.colLastObservedFreqOffset] as num?)?.toDouble(),
      lastObservationSource: ObservationSource.fromStorageString(
        row[NodeDexTables.colLastObservationSource] as String?,
      ),
      lastHopsAway: row[NodeDexTables.colLastHopsAway] as int?,
      firstUsedAt: row[NodeDexTables.colFirstUsedAtMs] != null
          ? DateTime.fromMillisecondsSinceEpoch(
              row[NodeDexTables.colFirstUsedAtMs] as int,
            )
          : null,
      lastUsedAt: row[NodeDexTables.colLastUsedAtMs] != null
          ? DateTime.fromMillisecondsSinceEpoch(
              row[NodeDexTables.colLastUsedAtMs] as int,
            )
          : null,
      identityPubkey: row[NodeDexTables.colIdentityPubkey] != null
          ? Uint8List.fromList(
              (row[NodeDexTables.colIdentityPubkey] as List<int>),
            )
          : null,
      identityObservedAt: row[NodeDexTables.colIdentityObservedAtMs] != null
          ? DateTime.fromMillisecondsSinceEpoch(
              row[NodeDexTables.colIdentityObservedAtMs] as int,
            )
          : null,
      identityChangeCount:
          row[NodeDexTables.colIdentityChangeCount] as int? ?? 0,
      lastIdentityChangeAt: row[NodeDexTables.colLastIdentityChangeAtMs] != null
          ? DateTime.fromMillisecondsSinceEpoch(
              row[NodeDexTables.colLastIdentityChangeAtMs] as int,
            )
          : null,
    );
  }

  EncounterRecord _rowToEncounter(Map<String, Object?> row) {
    return EncounterRecord(
      timestamp: DateTime.fromMillisecondsSinceEpoch(
        row[NodeDexTables.colEncTsMs] as int,
      ),
      distanceMeters: (row[NodeDexTables.colEncDistance] as num?)?.toDouble(),
      snr: (row[NodeDexTables.colEncSnr] as num?)?.toInt(),
      rssi: (row[NodeDexTables.colEncRssi] as num?)?.toInt(),
      latitude: (row[NodeDexTables.colEncLat] as num?)?.toDouble(),
      longitude: (row[NodeDexTables.colEncLon] as num?)?.toDouble(),
      observedOnPreset: row[NodeDexTables.colEncObservedOnPreset] as int?,
      frequencyOffset: (row[NodeDexTables.colEncFreqOffset] as num?)
          ?.toDouble(),
    );
  }

  SeenRegion _rowToRegion(Map<String, Object?> row) {
    return SeenRegion(
      regionId: row[NodeDexTables.colRegionKey] as String,
      label: row[NodeDexTables.colRegionLabel] as String? ?? '',
      firstSeen: DateTime.fromMillisecondsSinceEpoch(
        row[NodeDexTables.colRegionFirstSeenMs] as int,
      ),
      lastSeen: DateTime.fromMillisecondsSinceEpoch(
        row[NodeDexTables.colRegionLastSeenMs] as int,
      ),
      encounterCount: row[NodeDexTables.colRegionCount] as int? ?? 1,
    );
  }

  // ---------------------------------------------------------------------------
  // Sync outbox
  // ---------------------------------------------------------------------------

  Future<void> _enqueueOutbox(
    String entityType,
    String entityId,
    String op,
    String payloadJson,
  ) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    await _db.insert(NodeDexTables.syncOutbox, {
      NodeDexTables.colOutboxEntityType: entityType,
      NodeDexTables.colOutboxEntityId: entityId,
      NodeDexTables.colOutboxOp: op,
      NodeDexTables.colOutboxPayloadJson: payloadJson,
      NodeDexTables.colOutboxUpdatedAtMs: now,
      NodeDexTables.colOutboxAttemptCount: 0,
    });
  }

  Future<void> _enqueueOutboxInTxn(
    Transaction txn,
    String entityType,
    String entityId,
    String op,
    String payloadJson,
  ) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    // Deduplicate: remove older outbox entries for the same entity.
    await txn.delete(
      NodeDexTables.syncOutbox,
      where:
          '${NodeDexTables.colOutboxEntityType} = ? AND '
          '${NodeDexTables.colOutboxEntityId} = ?',
      whereArgs: [entityType, entityId],
    );
    await txn.insert(NodeDexTables.syncOutbox, {
      NodeDexTables.colOutboxEntityType: entityType,
      NodeDexTables.colOutboxEntityId: entityId,
      NodeDexTables.colOutboxOp: op,
      NodeDexTables.colOutboxPayloadJson: payloadJson,
      NodeDexTables.colOutboxUpdatedAtMs: now,
      NodeDexTables.colOutboxAttemptCount: 0,
    });
  }

  /// Remove every queued upload (any outbox row that is not a delete).
  ///
  /// Queued deletions are kept so the user's own cloud documents can
  /// still be removed. Returns the number of rows removed.
  Future<int> purgeQueuedUploads() async {
    return _db.delete(
      NodeDexTables.syncOutbox,
      where: '${NodeDexTables.colOutboxOp} != ?',
      whereArgs: ['delete'],
    );
  }

  /// Read pending outbox entries for sync drain.
  Future<List<Map<String, Object?>>> readOutbox({int limit = 100}) async {
    return _db.query(
      NodeDexTables.syncOutbox,
      orderBy: '${NodeDexTables.colOutboxUpdatedAtMs} ASC',
      limit: limit,
    );
  }

  /// Mark an outbox entry as sent (delete it).
  Future<void> removeOutboxEntry(int id) async {
    await _db.delete(
      NodeDexTables.syncOutbox,
      where: '${NodeDexTables.colOutboxId} = ?',
      whereArgs: [id],
    );
  }

  /// Record a failed outbox attempt.
  Future<void> markOutboxAttemptFailed(int id, String error) async {
    await _db.rawUpdate(
      'UPDATE ${NodeDexTables.syncOutbox} SET ' // lint-allow: hardcoded-string
      '${NodeDexTables.colOutboxAttemptCount} = '
      '${NodeDexTables.colOutboxAttemptCount} + 1, '
      '${NodeDexTables.colOutboxLastError} = ? '
      'WHERE ${NodeDexTables.colOutboxId} = ?', // lint-allow: hardcoded-string
      [error, id],
    );
  }

  /// Get the count of pending outbox entries.
  Future<int> get outboxCount async {
    final result = await _db.rawQuery(
      'SELECT COUNT(*) as cnt FROM ${NodeDexTables.syncOutbox}', // lint-allow: hardcoded-string
    );
    return Sqflite.firstIntValue(result) ?? 0;
  }

  // ---------------------------------------------------------------------------
  // Sync state helpers
  // ---------------------------------------------------------------------------

  /// Get a sync state value by key.
  Future<String?> getSyncState(String key) async {
    final rows = await _db.query(
      NodeDexTables.syncState,
      where: '${NodeDexTables.colSyncKey} = ?',
      whereArgs: [key],
    );
    if (rows.isEmpty) return null;
    return rows.first[NodeDexTables.colSyncValue] as String?;
  }

  /// Set a sync state value.
  Future<void> setSyncState(String key, String value) async {
    await _db.insert(NodeDexTables.syncState, {
      NodeDexTables.colSyncKey: key,
      NodeDexTables.colSyncValue: value,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  // ---------------------------------------------------------------------------
  // Export / import
  // ---------------------------------------------------------------------------

  /// Export all entries as a JSON string.
  Future<String?> exportJson() async {
    final entries = await loadAll();
    if (entries.isEmpty) return null;
    return NodeDexEntry.encodeList(entries);
  }

  /// Import entries from a JSON string with smart merge.
  Future<int> importJson(String jsonString) async {
    try {
      final imported = NodeDexEntry.decodeList(jsonString);
      if (imported.isEmpty) return 0;

      _cache ??= {};
      int mergedCount = 0;

      for (final entry in imported) {
        final existing = _cache![entry.nodeNum];
        if (existing != null) {
          _cache![entry.nodeNum] = existing.mergeWith(entry);
        } else {
          _cache![entry.nodeNum] = entry;
        }
        mergedCount++;
      }

      // Write all merged entries in a single transaction.
      await _db.transaction((txn) async {
        for (final entry in _cache!.values) {
          await _upsertEntryInTxn(txn, entry);
        }
      });

      AppLogging.storage('NodeDexSqliteStore: Imported $mergedCount entries');
      return mergedCount;
    } catch (e) {
      AppLogging.storage('NodeDexSqliteStore: Error importing: $e');
      return 0;
    }
  }

  /// Parse import JSON without modifying state.
  List<NodeDexEntry> parseImportJson(String jsonString) {
    try {
      return NodeDexEntry.decodeList(jsonString);
    } catch (e) {
      AppLogging.storage('NodeDexSqliteStore: Error parsing import: $e');
      return [];
    }
  }

  /// Build an [ImportPreview] against current local cache.
  Future<ImportPreview> previewImport(
    List<NodeDexEntry> importedEntries, {
    String Function(int nodeNum)? displayNameResolver,
  }) async {
    final local = await loadAllAsMap();
    return ImportPreview.build(
      importedEntries: importedEntries,
      localEntries: local,
      displayNameResolver: displayNameResolver,
    );
  }

  /// Apply an import using a specific merge strategy.
  Future<int> importWithMerge({
    required ImportPreview preview,
    required MergeStrategy strategy,
    Map<int, ConflictResolution> resolutions = const {},
  }) async {
    if (preview.isEmpty) return 0;

    _cache ??= {};

    final merged = ImportPreview.applyMerge(
      preview: preview,
      localEntries: Map<int, NodeDexEntry>.from(_cache!),
      strategy: strategy,
      resolutions: resolutions,
    );

    // Write all in a single transaction.
    await _db.transaction((txn) async {
      for (final entry in merged) {
        _cache![entry.nodeNum] = entry;
        await _upsertEntryInTxn(txn, entry);
      }
    });

    AppLogging.storage(
      'NodeDexSqliteStore: Import-merged ${merged.length} entries '
      'with strategy ${strategy.name}',
    );
    return merged.length;
  }

  // ---------------------------------------------------------------------------
  // Sync pull: apply remote changes
  // ---------------------------------------------------------------------------

  /// Apply a batch of remote entries from Cloud Sync pull.
  ///
  /// The cloud copy is untrusted input. Only the user-authored fields (social
  /// tag, note, local nickname) are applied, by last-write-wins on their
  /// per-field timestamps ([NodeDexEntry.withSyncedUserFields]). A remote
  /// entry for a node this device has never observed is skipped: an entry is
  /// created only from this device's own radio observations. Returns the
  /// number of local entries updated.
  ///
  /// IMPORTANT: Outbox enqueuing is disabled during pull to prevent
  /// a sync loop where pulled entries are re-uploaded, generating
  /// new timestamps and triggering another pull cycle.
  Future<int> applySyncPull(List<NodeDexEntry> remoteEntries) async {
    if (remoteEntries.isEmpty) return 0;

    // Disable outbox enqueuing during pull - pulled data must NOT be
    // re-enqueued, otherwise it creates an infinite push/pull loop:
    //   pull → enqueue → drain (new timestamp) → pull again → ...
    // This mirrors the same guard used by bulkInsert().
    // Pruning drops the cache; reload it so known nodes are not skipped.
    await loadAll();

    final prevSync = syncEnabled;
    syncEnabled = false;

    int appliedCount = 0;

    try {
      await _db.transaction((txn) async {
        for (final remote in remoteEntries) {
          final local = _cache![remote.nodeNum];
          if (local == null) continue;
          final merged = local.withSyncedUserFields(remote);

          _cache![merged.nodeNum] = merged;
          await _upsertEntryInTxn(txn, merged);
          appliedCount++;
        }
      });

      AppLogging.storage(
        'NodeDexSqliteStore: Sync pull applied $appliedCount entries, '
        'skipped ${remoteEntries.length - appliedCount} unknown nodes',
      );
    } finally {
      syncEnabled = prevSync;
    }
    return appliedCount;
  }

  // ---------------------------------------------------------------------------
  // Bulk insert
  // ---------------------------------------------------------------------------

  /// Insert a list of entries in a single transaction.
  ///
  /// Skips outbox enqueuing since this is a local-only operation.
  /// Useful for batch imports and test setup.
  Future<void> bulkInsert(List<NodeDexEntry> entries) async {
    final prevSync = syncEnabled;
    syncEnabled = false;

    try {
      await _db.transaction((txn) async {
        for (final entry in entries) {
          await _upsertEntryInTxn(txn, entry);
        }
      });

      _cache ??= {};
      for (final entry in entries) {
        _cache![entry.nodeNum] = entry;
      }

      AppLogging.storage(
        'NodeDexSqliteStore: Bulk inserted ${entries.length} entries',
      );
    } finally {
      syncEnabled = prevSync;
    }
  }

  // ---------------------------------------------------------------------------
  // Presence transitions
  // ---------------------------------------------------------------------------

  /// Record a presence state transition for a node.
  Future<void> insertPresenceTransition({
    required int nodeNum,
    required String fromState,
    required String toState,
    required DateTime timestamp,
  }) async {
    if (!isReady) {
      AppLogging.storage(
        'NodeDexSqliteStore: insertPresenceTransition skipped - database not open',
      );
      return;
    }
    if (_isRemoved(nodeNum)) return;
    await _db.insert(NodeDexTables.presenceTransitions, {
      NodeDexTables.colPtNodeNum: nodeNum,
      NodeDexTables.colPtFromState: fromState,
      NodeDexTables.colPtToState: toState,
      NodeDexTables.colPtTsMs: timestamp.millisecondsSinceEpoch,
    });
  }

  /// Load presence transitions for a specific node, newest first.
  ///
  /// When [limit] is non-null it caps the result set size.
  /// [beforeMs] enables keyset pagination - pass the oldest timestamp
  /// from the previous page to fetch the next page.
  Future<List<Map<String, dynamic>>> loadPresenceTransitions({
    required int nodeNum,
    int? limit,
    int? beforeMs,
  }) async {
    final where = StringBuffer('${NodeDexTables.colPtNodeNum} = ?');
    final args = <dynamic>[nodeNum];

    if (beforeMs != null) {
      where.write(' AND ${NodeDexTables.colPtTsMs} < ?');
      args.add(beforeMs);
    }

    return _db.query(
      NodeDexTables.presenceTransitions,
      where: where.toString(),
      whereArgs: args,
      orderBy: '${NodeDexTables.colPtTsMs} DESC',
      limit: limit,
    );
  }
}
