// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

// NodeDex Cloud Sync Service - syncs NodeDex data across devices.
//
// Uses an outbox pattern:
// - Local mutations write to SQLite and enqueue outbox records
// - This service drains the outbox when Cloud Sync is enabled
//   and network is available
// - Pull updates fetch remote changes since the last watermark
//   and apply them to SQLite
//
// If Cloud Sync is disabled, this service is a no-op.
// Everything remains fully offline-first.
//
// Debug logging:
// All sync operations are logged with a `[SYNC]` prefix for easy grepping.
// Verbose mode is enabled via `--dart-define=SYNC_DEBUG=true` or by calling
// `setSyncDebug(true)` at runtime.

import 'dart:async';
import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';

import '../../../core/logging.dart';
import '../../../services/sync/sync_contract.dart';
import '../../../services/sync/sync_diagnostics.dart';
import '../../../services/sync/sync_error_utils.dart';
import '../../../services/sync/sync_probe_result.dart';
import '../models/nodedex_entry.dart';
import 'nodedex_sqlite_store.dart';

/// Firestore collection for NodeDex sync data.
const String _firestoreCollection = 'nodedex_sync';

/// Sync state key prefix for last pull watermark.
///
/// The actual key is per-uid: `nodedex_last_pull_ms_<uid>` to prevent
/// watermark leaking between users on the same device. Without this,
/// User B inherits User A's watermark and skips all their data older
/// than that timestamp.
const String _lastPullWatermarkPrefix = 'nodedex_last_pull_ms';

/// Build the per-uid watermark key.
String _watermarkKey(String uid) => '${_lastPullWatermarkPrefix}_$uid';

/// Maximum outbox entries to drain per cycle.
const int _outboxDrainBatchSize = 50;

/// Maximum retries for a single outbox entry before skipping.
const int _maxOutboxRetries = 5;

/// Whether verbose sync debug logging is enabled.
///
/// Controlled via `--dart-define=SYNC_DEBUG=true` at build time,
/// or toggled at runtime via [setSyncDebug].
bool _syncDebug = const bool.fromEnvironment('SYNC_DEBUG', defaultValue: false);

/// Enable or disable verbose sync debug logging at runtime.
void setSyncDebug(bool enabled) {
  _syncDebug = enabled;
  _syncLog('Debug logging ${enabled ? "ENABLED" : "DISABLED"}');
}

/// Whether sync debug logging is currently enabled.
bool get isSyncDebugEnabled => _syncDebug;

/// Log a sync message with `[SYNC]` prefix. Always logs critical messages;
/// verbose messages only when [_syncDebug] is true.
void _syncLog(String message, {bool verbose = false}) {
  if (verbose && !_syncDebug) return;
  AppLogging.nodeDex('[SYNC] $message');
}

/// Log a sync error with `[SYNC]` prefix. Always logs.
void _syncLogError(String message, [Object? error, StackTrace? stack]) {
  AppLogging.nodeDex(
    '[SYNC] ERROR: $message${error != null ? ' - $error' : ''}',
  );
  if (stack != null && _syncDebug) {
    AppLogging.nodeDex('[SYNC] STACK: $stack');
  }
}

/// Cloud Sync service for NodeDex data.
///
/// Manages the bidirectional sync between the local SQLite store
/// and Firestore. The service is designed to be:
/// - Optional: does nothing when Cloud Sync is disabled
/// - Offline-first: all data lives in SQLite first
/// - Conflict-safe: uses merge semantics consistent with local merge
/// - Non-blocking: sync runs in the background
class NodeDexSyncService {
  final NodeDexSqliteStore _store;

  Timer? _syncTimer;
  bool _isSyncing = false;

  /// Whether an outbox drain is currently in progress.
  ///
  /// Prevents concurrent drains from reading overlapping outbox entries
  /// and uploading them to Firestore multiple times.
  bool _isDraining = false;

  /// Whether cloud sync is currently enabled.
  bool _enabled = false;

  /// Callback invoked after a sync pull applies remote entries to the
  /// local store. The argument is the number of entries applied.
  ///
  /// The NodeDex notifier sets this so it can reload its in-memory
  /// state after remote data arrives - without this, pulled data
  /// sits in SQLite but never reaches the UI until app restart.
  void Function(int appliedCount)? onPullApplied;

  /// Sync interval for periodic drain and pull.
  static const Duration _syncInterval = Duration(minutes: 2);

  /// Whether entry content may be uploaded. When false only deletions of
  /// the user's own cloud documents are sent (see
  /// `AppFeatureFlags.isNodeDexCloudUploadEnabled`).
  final bool uploadsEnabled;

  NodeDexSyncService(this._store, {required this.uploadsEnabled});

  /// Diagnostics tracker for sync observability.
  final SyncDiagnostics _diagnostics = SyncDiagnostics.instance;

  /// Enable or disable cloud sync.
  ///
  /// When enabled, starts periodic sync. When disabled,
  /// stops syncing and disables outbox enqueuing on the store.
  void setEnabled(bool enabled) {
    final wasEnabled = _enabled;
    _enabled = enabled;
    _store.syncEnabled = enabled;
    _store.uploadsEnabled = uploadsEnabled;
    _diagnostics.recordEntitlementState(enabled);

    if (enabled && !uploadsEnabled) {
      unawaited(_purgeQueuedUploads());
    }

    _syncLog(
      'setEnabled: $wasEnabled → $enabled ' // lint-allow: hardcoded-string
      '(store.syncEnabled=${_store.syncEnabled})', // lint-allow: hardcoded-string
    );

    if (enabled) {
      _startPeriodicSync();
      _syncLog('Sync engine STARTED (interval: ${_syncInterval.inSeconds}s)');
    } else {
      _stopPeriodicSync();
      _syncLog('Sync engine STOPPED');
    }
  }

  /// Whether sync is currently enabled.
  bool get isEnabled => _enabled;

  /// Discard queued uploads so no entry payload written before uploads
  /// were turned off can leave the device later.
  Future<void> _purgeQueuedUploads() async {
    try {
      final removed = await _store.purgeQueuedUploads();
      _syncLog('Uploads off: discarded $removed queued uploads');
    } catch (e, stack) {
      _syncLogError('Discarding queued uploads failed', e, stack);
    }
  }

  /// Trigger a one-shot sync cycle (drain outbox + pull updates).
  Future<void> syncNow() async {
    if (!_enabled) {
      _syncLog('syncNow: skipped - sync not enabled');
      return;
    }
    _syncLog('syncNow: triggering manual sync cycle');
    await _runSyncCycle();
  }

  /// Drain the outbox immediately without pulling.
  ///
  /// Call this after user-initiated mutations (social tag, user note)
  /// to ensure the change reaches Firestore promptly rather than
  /// waiting for the next periodic cycle.
  ///
  /// The store must be flushed before calling this so that the
  /// outbox entries exist in SQLite.
  ///
  /// If a drain is already in progress (from a sync cycle or another
  /// drainOutboxNow call), this is a no-op to avoid reading overlapping
  /// outbox entries and uploading them to Firestore multiple times.
  Future<void> drainOutboxNow() async {
    if (!_enabled) {
      _syncLog('drainOutboxNow: skipped - sync not enabled');
      return;
    }

    if (_isDraining) {
      _syncLog('drainOutboxNow: skipped - drain already in progress');
      return;
    }

    final user = FirebaseAuth.instance.currentUser;
    if (user == null) {
      _syncLog('drainOutboxNow: skipped - no authenticated user');
      return;
    }

    _syncLog(
      'drainOutboxNow: starting immediate drain for uid=${user.uid.substring(0, 8)}...', // lint-allow: hardcoded-string
    );

    try {
      await _drainOutbox(user.uid);
      _syncLog('drainOutboxNow: complete');
    } catch (e, stack) {
      _syncLogError('drainOutboxNow failed', e, stack);
    }
  }

  /// Start periodic sync.
  void _startPeriodicSync() {
    _syncTimer?.cancel();
    _syncTimer = Timer.periodic(_syncInterval, (_) {
      if (_enabled && !_isSyncing) {
        _runSyncCycle();
      }
    });
    // Also run immediately on enable.
    if (!_isSyncing) {
      _runSyncCycle();
    }
  }

  /// Stop periodic sync.
  void _stopPeriodicSync() {
    _syncTimer?.cancel();
    _syncTimer = null;
  }

  /// Run a single sync cycle: drain outbox then pull.
  Future<void> _runSyncCycle() async {
    if (_isSyncing) {
      _syncLog('_runSyncCycle: skipped - already syncing', verbose: true);
      return;
    }
    _isSyncing = true;

    final cycleStart = DateTime.now();
    _syncLog('--- Sync cycle START ---');

    try {
      final user = FirebaseAuth.instance.currentUser;
      if (user == null) {
        _syncLog('Sync cycle: no authenticated user - aborting');
        return;
      }

      _syncLog(
        'Sync cycle: uid=${user.uid.substring(0, 8)}... ' // lint-allow: hardcoded-string
        'enabled=$_enabled store.syncEnabled=${_store.syncEnabled}',
      );

      await _drainOutbox(user.uid);
      await _pullUpdates(user.uid);
      _diagnostics.recordSyncCycleComplete();

      final elapsed = DateTime.now().difference(cycleStart).inMilliseconds;
      _syncLog('--- Sync cycle COMPLETE (${elapsed}ms) ---');
    } catch (e, stack) {
      final elapsed = DateTime.now().difference(cycleStart).inMilliseconds;
      _syncLogError('Sync cycle FAILED after ${elapsed}ms', e, stack);
    } finally {
      _isSyncing = false;
    }
  }

  // ---------------------------------------------------------------------------
  // Outbox drain (push local changes to Firestore)
  // ---------------------------------------------------------------------------

  /// Drain pending outbox entries to Firestore.
  Future<void> _drainOutbox(String userId) async {
    if (_isDraining) {
      _syncLog('Drain: skipped - another drain already in progress');
      return;
    }
    _isDraining = true;

    try {
      await _drainOutboxInner(userId);
    } finally {
      _isDraining = false;
    }
  }

  /// Inner drain implementation, called only when [_isDraining] is held.
  Future<void> _drainOutboxInner(String userId) async {
    final outboxEntries = await _store.readOutbox(limit: _outboxDrainBatchSize);

    if (outboxEntries.isEmpty) {
      _syncLog('Drain: outbox empty - nothing to push', verbose: true);
      return;
    }

    final collectionPath = 'users/$userId/$_firestoreCollection';
    _syncLog(
      'Drain: ${outboxEntries.length} outbox entries to push ' // lint-allow: hardcoded-string
      '→ $collectionPath', // lint-allow: hardcoded-string
    );

    final collection = FirebaseFirestore.instance
        .collection('users')
        .doc(userId)
        .collection(_firestoreCollection);

    int successCount = 0;
    int failCount = 0;
    int skippedCount = 0;

    for (final row in outboxEntries) {
      final id = row['id'] as int;
      final entityType = row['entity_type'] as String;
      final entityId = row['entity_id'] as String;
      final op = row['op'] as String;
      final payloadJson = row['payload_json'] as String;
      final attemptCount = row['attempt_count'] as int? ?? 0;
      final updatedAtMs = row['updated_at_ms'] as int? ?? 0;

      if (attemptCount >= _maxOutboxRetries) {
        _syncLog(
          'Drain: SKIPPING outbox[$id] $entityType/$entityId ' // lint-allow: hardcoded-string
          '- max retries ($attemptCount) reached', // lint-allow: hardcoded-string
        );
        await _store.removeOutboxEntry(id);
        skippedCount++;
        continue;
      }

      final docId = _entityIdToDocId(entityType, entityId);

      if (op != 'delete' && !uploadsEnabled) {
        // Uploads are off: an entry payload never leaves the device, even
        // one queued before uploads were turned off.
        await _store.removeOutboxEntry(id);
        skippedCount++;
        continue;
      }

      _syncLog(
        'Drain: pushing outbox[$id] op=$op type=$entityType ' // lint-allow: hardcoded-string
        'id=$entityId → doc=$docId attempt=${attemptCount + 1}/$_maxOutboxRetries '
        'updatedAtMs=$updatedAtMs', // lint-allow: hardcoded-string
        verbose: true,
      );

      try {
        final nowMs = DateTime.now().millisecondsSinceEpoch;

        if (op == 'delete') {
          // Remove the whole document, payload included. Pull never acted
          // on tombstones, so other devices see the same result as before.
          await collection.doc(docId).delete();
          _syncLog(
            'Drain: DELETE success doc=$docId', // lint-allow: hardcoded-string
            verbose: true,
          );
        } else {
          final payload = jsonDecode(payloadJson) as Map<String, dynamic>;
          await collection.doc(docId).set({
            'data': payload,
            'deleted': false,
            'updated_at_ms': nowMs,
            'entity_type': entityType,
            'entity_id': entityId,
          }, SetOptions(merge: true));
          _syncLog(
            'Drain: UPSERT success doc=$docId updated_at_ms=$nowMs ' // lint-allow: hardcoded-string
            'payload_keys=${payload.keys.toList()}',
            verbose: true,
          );
        }

        await _store.removeOutboxEntry(id);
        _diagnostics.recordUploadSuccess(SyncType.nodedexEntry);
        successCount++;
      } catch (e, stack) {
        if (isCloudSyncPermissionDenied(e)) {
          // Entitlement lapsed or revoked. Stop the cycle without counting this
          // toward the retry cap, so the queued upload survives and syncs once
          // the user is entitled again. Remaining entries would fail identically.
          _syncLog(
            'Drain: permission denied (cloud sync entitlement lapsed or ' // lint-allow: hardcoded-string
            'revoked); stopping cycle, keeping queued uploads', // lint-allow: hardcoded-string
          );
          break;
        }
        _syncLogError(
          'Drain: FAILED outbox[$id] $entityType/$entityId ' // lint-allow: hardcoded-string
          'doc=$docId attempt=${attemptCount + 1}: $e',
          null,
          _syncDebug ? stack : null,
        );
        await _store.markOutboxAttemptFailed(id, e.toString());
        _diagnostics.recordError(
          SyncType.nodedexEntry,
          'Outbox push failed for $entityType/$entityId: $e', // lint-allow: hardcoded-string
        );
        failCount++;
      }
    }

    _syncLog(
      'Drain: complete - ' // lint-allow: hardcoded-string
      'success=$successCount fail=$failCount skipped=$skippedCount',
    );
  }

  // ---------------------------------------------------------------------------
  // Pull updates from Firestore
  // ---------------------------------------------------------------------------

  /// Pull remote changes since the last watermark.
  Future<void> _pullUpdates(String userId) async {
    final collectionPath = 'users/$userId/$_firestoreCollection';

    final wmKey = _watermarkKey(userId);

    try {
      final lastPullStr = await _store.getSyncState(wmKey);
      final lastPullMs = lastPullStr != null ? int.tryParse(lastPullStr) : null;

      _syncLog(
        'Pull: querying $collectionPath ' // lint-allow: hardcoded-string
        'since watermark=${lastPullMs ?? "NONE (first pull)"}', // lint-allow: hardcoded-string
      );

      final collection = FirebaseFirestore.instance
          .collection('users')
          .doc(userId)
          .collection(_firestoreCollection);

      Query<Map<String, dynamic>> query = collection.orderBy('updated_at_ms');

      if (lastPullMs != null) {
        query = query.where('updated_at_ms', isGreaterThan: lastPullMs);
      }

      final snapshot = await query.limit(200).get();

      if (snapshot.docs.isEmpty) {
        _syncLog('Pull: no remote updates since watermark', verbose: true);
        return;
      }

      _syncLog('Pull: fetched ${snapshot.docs.length} remote documents');

      int maxPullMs = lastPullMs ?? 0;
      final remoteEntries = <NodeDexEntry>[];
      int deletedCount = 0;
      int parseErrors = 0;

      for (final doc in snapshot.docs) {
        final docData = doc.data();
        final entityType = docData['entity_type'] as String?;
        final entityId = docData['entity_id'] as String?;
        final updatedAtMs = docData['updated_at_ms'] as int? ?? 0;
        final deleted = docData['deleted'] as bool? ?? false;

        _syncLog(
          'Pull: doc=${doc.id} type=$entityType id=$entityId ' // lint-allow: hardcoded-string
          'updated_at_ms=$updatedAtMs deleted=$deleted',
          verbose: true,
        );

        if (updatedAtMs > maxPullMs) {
          maxPullMs = updatedAtMs;
        }

        if (deleted) {
          deletedCount++;
          // Handle remote deletions - not implemented for entries
          // since we use soft-delete locally. The merge will handle it.
          _syncLog('Pull: skipping deleted doc=${doc.id}', verbose: true);
          continue;
        }

        if (entityType == 'entry') {
          final data = docData['data'] as Map<String, dynamic>?;
          if (data != null) {
            try {
              final entry = NodeDexEntry.fromJson(data);
              remoteEntries.add(entry);
              _syncLog(
                'Pull: parsed entry node=${entry.nodeNum} ' // lint-allow: hardcoded-string
                'socialTag=${entry.socialTag?.name ?? "null"} ' // lint-allow: hardcoded-string
                'userNote=${entry.userNote != null ? "${entry.userNote!.length} chars" : "null"} ' // lint-allow: hardcoded-string
                'socialTagMs=${entry.socialTagUpdatedAtMs} ' // lint-allow: hardcoded-string
                'userNoteMs=${entry.userNoteUpdatedAtMs}', // lint-allow: hardcoded-string
                verbose: true,
              );
            } catch (e) {
              parseErrors++;
              _syncLogError(
                'Pull: failed to parse entry from doc=${doc.id}', // lint-allow: hardcoded-string
                e,
              );
            }
          } else {
            _syncLog(
              'Pull: doc=${doc.id} has null data field - skipping', // lint-allow: hardcoded-string
              verbose: true,
            );
          }
        } else {
          _syncLog(
            'Pull: unknown entity_type=$entityType in doc=${doc.id} - skipping', // lint-allow: hardcoded-string
            verbose: true,
          );
        }
      }

      _syncLog(
        'Pull: parsed ${remoteEntries.length} entries, ' // lint-allow: hardcoded-string
        '$deletedCount deleted, $parseErrors parse errors',
      );

      if (remoteEntries.isNotEmpty) {
        _syncLog(
          'Pull: applying ${remoteEntries.length} entries via applySyncPull', // lint-allow: hardcoded-string
        );
        final applied = await _store.applySyncPull(remoteEntries);
        _diagnostics.recordPullApplied(SyncType.nodedexEntry, count: applied);
        _syncLog('Pull: applied $applied entries to local store');

        // Notify the notifier so it can reload its in-memory state.
        // Without this, pulled data sits in SQLite but the UI stays stale.
        onPullApplied?.call(applied);
        _syncLog(
          'Pull: notified UI callback (onPullApplied=$applied)', // lint-allow: hardcoded-string
          verbose: true,
        );
      }

      // Update watermark (per-uid so user switches don't leak).
      await _store.setSyncState(wmKey, maxPullMs.toString());

      _syncLog(
        'Pull: complete - ${remoteEntries.length} entries applied, ' // lint-allow: hardcoded-string
        'new watermark=$maxPullMs', // lint-allow: hardcoded-string
      );
    } catch (e, stack) {
      _syncLogError('Pull FAILED from $collectionPath', e, stack);
      _diagnostics.recordError(SyncType.nodedexEntry, 'Pull error: $e');
    }
  }

  // ---------------------------------------------------------------------------
  // Sync Probe - deterministic end-to-end sync validation
  // ---------------------------------------------------------------------------

  /// Run a deterministic end-to-end sync probe.
  ///
  /// This creates a test entry, enqueues it, flushes, drains to Firestore,
  /// pulls it back, and verifies the round-trip. The result is logged with
  /// a `[SYNC] PROBE_RESULT` line for easy grepping.
  ///
  /// Use this to diagnose sync failures without guessing.
  Future<SyncProbeResult> runSyncProbe() async {
    const probeNodeNum = 999999999; // Deterministic probe ID
    final probeTag = NodeSocialTag.trustedNode;
    const probeNote = 'sync_probe_note';
    final stages = <String, String>{};
    final logs = <String>[];

    void probeLog(String msg) {
      logs.add(msg);
      _syncLog('PROBE: $msg');
    }

    probeLog('=== SYNC PROBE START ===');

    // Stage 1: Check entitlement
    probeLog('Stage A: Checking entitlement...');
    if (!_enabled) {
      probeLog('Stage A: FAIL - sync not enabled (entitlement=$_enabled)');
      stages['A'] = 'FAIL: sync not enabled';
      return SyncProbeResult(
        ok: false,
        failedStage: 'A',
        stages: stages,
        logs: logs,
      );
    }
    if (!uploadsEnabled) {
      probeLog('Stage A: FAIL - NodeDex uploads are off');
      stages['A'] = 'FAIL: uploads off';
      return SyncProbeResult(
        ok: false,
        failedStage: 'A',
        stages: stages,
        logs: logs,
      );
    }
    stages['A'] =
        'OK: enabled=$_enabled store.syncEnabled=${_store.syncEnabled}'; // lint-allow: hardcoded-string
    probeLog('Stage A: OK');

    // Stage 2: Check auth
    probeLog('Stage B: Checking Firebase auth...');
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) {
      probeLog('Stage B: FAIL - no authenticated user');
      stages['B'] = 'FAIL: no authenticated user';
      return SyncProbeResult(
        ok: false,
        failedStage: 'B',
        stages: stages,
        logs: logs,
      );
    }
    final uid = user.uid;
    stages['B'] = 'OK: uid=${uid.substring(0, 8)}...';
    probeLog('Stage B: OK - uid=${uid.substring(0, 8)}...');

    // Stage 3: Create test entry locally
    probeLog('Stage C: Creating test entry node=$probeNodeNum...');
    try {
      final now = DateTime.now();
      final probeEntry = NodeDexEntry(
        nodeNum: probeNodeNum,
        firstSeen: now,
        lastSeen: now,
        socialTag: probeTag,
        socialTagUpdatedAtMs: now.millisecondsSinceEpoch,
        userNote: probeNote,
        userNoteUpdatedAtMs: now.millisecondsSinceEpoch,
      );
      await _store.saveEntryImmediate(probeEntry);
      stages['C'] = 'OK: entry saved to SQLite';
      probeLog('Stage C: OK - entry saved');
    } catch (e) {
      probeLog('Stage C: FAIL - $e');
      stages['C'] = 'FAIL: $e';
      return SyncProbeResult(
        ok: false,
        failedStage: 'C',
        stages: stages,
        logs: logs,
      );
    }

    // Stage 4: Check outbox
    probeLog('Stage D: Checking outbox...');
    try {
      final outboxCount = await _store.outboxCount;
      if (outboxCount == 0) {
        probeLog(
          'Stage D: WARN - outbox empty after save. ' // lint-allow: hardcoded-string
          'syncEnabled=${_store.syncEnabled}', // lint-allow: hardcoded-string
        );
        stages['D'] = 'WARN: outbox empty (syncEnabled=${_store.syncEnabled})';
        // Not a hard failure - the entry might have been deduped or
        // syncEnabled was false during save.
      } else {
        stages['D'] = 'OK: outbox has $outboxCount entries';
        probeLog('Stage D: OK - $outboxCount entries in outbox');
      }
    } catch (e) {
      probeLog('Stage D: FAIL - $e');
      stages['D'] = 'FAIL: $e';
    }

    // Stage 5: Drain outbox (upload)
    probeLog('Stage E: Draining outbox to Firestore...');
    try {
      await _drainOutbox(uid);
      final remainingOutbox = await _store.outboxCount;
      stages['E'] = 'OK: drain complete, remaining=$remainingOutbox';
      probeLog('Stage E: OK - remaining outbox=$remainingOutbox');
    } catch (e) {
      probeLog('Stage E: FAIL - $e');
      stages['E'] = 'FAIL: $e';
      return SyncProbeResult(
        ok: false,
        failedStage: 'E',
        stages: stages,
        logs: logs,
      );
    }

    // Stage 6: Verify document exists in Firestore
    probeLog('Stage F: Verifying document in Firestore...');
    final docId = _entityIdToDocId('entry', 'node:$probeNodeNum');
    final docPath = 'users/$uid/$_firestoreCollection/$docId';
    try {
      final docRef = FirebaseFirestore.instance
          .collection('users')
          .doc(uid)
          .collection(_firestoreCollection)
          .doc(docId);
      final docSnapshot = await docRef.get();

      if (!docSnapshot.exists) {
        probeLog('Stage F: FAIL - doc not found at $docPath');
        stages['F'] = 'FAIL: doc not found at $docPath';
        return SyncProbeResult(
          ok: false,
          failedStage: 'F',
          stages: stages,
          logs: logs,
        );
      }

      final docData = docSnapshot.data()!;
      final remoteData = docData['data'] as Map<String, dynamic>?;
      probeLog(
        'Stage F: OK - doc exists at $docPath ' // lint-allow: hardcoded-string
        'updated_at_ms=${docData['updated_at_ms']} '
        'has_data=${remoteData != null}',
      );
      stages['F'] = 'OK: doc exists at $docPath';
    } catch (e) {
      probeLog('Stage F: FAIL - $e');
      stages['F'] = 'FAIL: $e';
      return SyncProbeResult(
        ok: false,
        failedStage: 'F',
        stages: stages,
        logs: logs,
      );
    }

    // Stage 7: Reset watermark and pull
    probeLog('Stage G: Pulling from Firestore...');
    try {
      // Reset watermark to 0 so we pull everything including our probe
      await _store.setSyncState(_watermarkKey(uid), '0');
      await _pullUpdates(uid);
      stages['G'] = 'OK: pull complete';
      probeLog('Stage G: OK');
    } catch (e) {
      probeLog('Stage G: FAIL - $e');
      stages['G'] = 'FAIL: $e';
      return SyncProbeResult(
        ok: false,
        failedStage: 'G',
        stages: stages,
        logs: logs,
      );
    }

    // Stage 8: Verify entry exists locally after pull
    probeLog('Stage H: Verifying local entry after pull...');
    try {
      final localEntry = await _store.getEntry(probeNodeNum);
      if (localEntry == null) {
        probeLog('Stage H: FAIL - entry not found in local store');
        stages['H'] = 'FAIL: entry not in local store after pull';
        return SyncProbeResult(
          ok: false,
          failedStage: 'H',
          stages: stages,
          logs: logs,
        );
      }

      final tagMatch = localEntry.socialTag == probeTag;
      final noteMatch = localEntry.userNote == probeNote;
      probeLog(
        'Stage H: local entry found - ' // lint-allow: hardcoded-string
        'socialTag=${localEntry.socialTag?.name} (match=$tagMatch) ' // lint-allow: hardcoded-string
        'userNote=${localEntry.userNote} (match=$noteMatch)', // lint-allow: hardcoded-string
      );

      if (!tagMatch || !noteMatch) {
        stages['H'] = 'FAIL: data mismatch tag=$tagMatch note=$noteMatch';
        return SyncProbeResult(
          ok: false,
          failedStage: 'H',
          stages: stages,
          logs: logs,
        );
      }

      stages['H'] = 'OK: entry verified locally';
    } catch (e) {
      probeLog('Stage H: FAIL - $e');
      stages['H'] = 'FAIL: $e';
      return SyncProbeResult(
        ok: false,
        failedStage: 'H',
        stages: stages,
        logs: logs,
      );
    }

    // Stage 9: Clean up probe entry from Firestore
    probeLog('Stage I: Cleaning up probe data...');
    try {
      await _store.deleteEntry(probeNodeNum);
      final cleanupDocRef = FirebaseFirestore.instance
          .collection('users')
          .doc(uid)
          .collection(_firestoreCollection)
          .doc(docId);
      await cleanupDocRef.delete();
      stages['I'] = 'OK: cleaned up';
      probeLog('Stage I: OK - probe data cleaned up');
    } catch (e) {
      // Non-fatal - probe succeeded even if cleanup fails
      stages['I'] = 'WARN: cleanup failed: $e';
      probeLog('Stage I: WARN - cleanup failed: $e');
    }

    probeLog('=== SYNC PROBE COMPLETE: ALL STAGES PASSED ===');
    _syncLog(
      'PROBE_RESULT ok=true stages=${stages.entries.map((e) => "${e.key}=${e.value}").join(", ")}', // lint-allow: hardcoded-string
    );

    return SyncProbeResult(
      ok: true,
      failedStage: null,
      stages: stages,
      logs: logs,
    );
  }

  // ---------------------------------------------------------------------------
  // Helpers
  // ---------------------------------------------------------------------------

  /// Convert an entity type and ID pair to a Firestore document ID.
  ///
  /// Firestore doc IDs cannot contain '/' so we use '-' as separator.
  String _entityIdToDocId(String entityType, String entityId) {
    return '${entityType}_${entityId.replaceAll(':', '-')}';
  }

  /// Dispose the sync service.
  ///
  /// Drains any remaining outbox entries before shutting down so that
  /// user mutations (social tag, notes) are not silently lost when the
  /// user signs out or the provider is disposed.
  Future<void> dispose() async {
    _syncLog('Disposing sync service...');
    _stopPeriodicSync();

    // Best-effort drain before shutdown - if the user just set a social
    // tag or note and then signed out, this ensures the outbox is pushed.
    if (_enabled) {
      try {
        // Flush any debounced writes so outbox entries exist.
        await _store.flush();

        final user = FirebaseAuth.instance.currentUser;
        if (user != null) {
          final outboxCount = await _store.outboxCount;
          if (outboxCount > 0) {
            _syncLog(
              'Dispose: draining $outboxCount outbox entries before shutdown', // lint-allow: hardcoded-string
            );
            await _drainOutbox(user.uid);
          }
        }
      } catch (e) {
        _syncLogError('Dispose drain failed', e);
      }
    }

    _store.syncEnabled = false;
    onPullApplied = null;
    _syncLog('Sync service disposed');
  }
}
