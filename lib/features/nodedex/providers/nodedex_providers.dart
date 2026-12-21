// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)
import '../../../features/nodes/node_display_name_resolver.dart';

// NodeDex Providers - Riverpod 3.x state management for the mesh field journal.
//
// Provider hierarchy:
//
// nodeDexStoreProvider (FutureProvider)
//   └── nodeDexProvider (NotifierProvider) - source of truth for all entries
//         ├── nodeDexEntryProvider(int) - single entry lookup
//         ├── nodeDexStatsProvider - aggregate statistics
//         ├── nodeDexTraitProvider(int) - computed trait for a node
//         ├── nodeDexSortedEntriesProvider - sorted list for UI
//         └── nodeDexConstellationProvider - historical graph data for constellation view
//
// The nodeDexProvider listens to nodesProvider for automatic discovery
// tracking. When a new node appears or an existing node updates, the
// NodeDex entry is created or refreshed without any user action.
//
// Storage: SQLite via NodeDexSqliteStore.
// Cloud Sync: optional outbox-based sync via NodeDexSyncService.

import 'dart:async' show Timer, unawaited;
import 'dart:math' as math;

import 'package:clock/clock.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/constants.dart';
import '../../../core/platform/backup_exclusion.dart';
import '../../../core/platform/platform_capabilities_provider.dart';
import '../../../core/radio_scope.dart';
import '../../../core/logging.dart';
import '../../../models/mesh_models.dart';
import '../../../utils/text_sanitizer.dart';
import '../../../models/presence_confidence.dart';
import '../../../providers/app_lifecycle_provider.dart';
import '../../../providers/app_providers.dart';
import '../../../providers/cloud_sync_entitlement_providers.dart';
import '../models/import_preview.dart';
import '../models/node_activity_event.dart';
import '../models/nodedex_entry.dart';
import '../models/observation_source.dart';

import '../services/nodedex_database.dart';
import '../services/nodedex_history_limits.dart';
import '../services/nodedex_sqlite_store.dart';
import '../services/nodedex_sync_service.dart';
import 'nodedex_record_positions_provider.dart';
import '../services/node_summary_engine.dart';
import '../services/patina_score.dart';
import '../services/progressive_disclosure.dart';
import '../services/sigil_generator.dart';
import '../services/trait_engine.dart';
import '../services/trust_score.dart';

import 'package:socialmesh/l10n/l10n_utils.dart';

import '../../../providers/radio_scope_providers.dart';

const Duration _kCoSeenRecentActivityWindow = Duration(minutes: 30);

/// Most nodes linked to each other in one co-seen flush: 2,016 pairs at
/// most, however many nodes were heard in the window.
@visibleForTesting
const int kMaxCoSeenNodesPerFlush = 64;
const double _kCoSeenMaxPlausibleDistanceMeters = 100000.0;

/// Maximum age of a node's `lastHeard` before its update is treated as a
/// device-DB sync replay rather than a live sighting. Updates older than
/// this don't count as encounters, don't bump the activity histogram, and
/// don't refresh radio observation metadata. Tuned to match the firmware's
/// own freshness window and to absorb normal BLE/TCP backhaul latency.
const Duration _kLiveSightingMaxAge = Duration(minutes: 2);

/// Classification of how a node observation entered the NodeDex pipeline.
///
/// Encounters and activity stats only count [livePacket] sightings. Sync
/// replays - whether the device's NodeDB after reconnect, a buffered
/// MeshPacket whose `rxTime` is older than [_kLiveSightingMaxAge], or an
/// `_init` seed pass - must update metadata only.
///
/// Derived from `node.lastHeard` age: the protocol layer maps incoming
/// MeshPackets to the firmware's `packet.rxTime`, so a stale buffered
/// packet replayed at reconnect surfaces here with an old timestamp.
enum NodeIngestSource {
  /// Genuinely live RF sighting - `lastHeard` is within
  /// [_kLiveSightingMaxAge] of now. Counts as an encounter.
  livePacket,

  /// Replayed from the device's NodeDB or buffered packet queue at
  /// reconnect. `lastHeard` reflects when the device originally received
  /// the packet, which can be minutes to hours ago. Metadata-only.
  deviceDbSync,

  /// Bulk replay during NodeDex's `_init()` against `nodesProvider`'s
  /// current snapshot. Always metadata-only regardless of age.
  initSeed,

  /// `lastHeard` is missing or invalid. Cannot decide freshness, so we
  /// default to metadata-only and never inflate metrics.
  unknown,
}

NodeIngestSource _classifyIngestSource(
  MeshNode node,
  DateTime now, {
  required bool isInitSeed,
}) {
  if (isInitSeed) return NodeIngestSource.initSeed;
  final lastHeard = node.lastHeard;
  if (lastHeard == null) return NodeIngestSource.unknown;
  final age = now.difference(lastHeard);
  if (age.isNegative) {
    // Future-dated lastHeard - distrust and treat as unknown rather than
    // assuming live, since clock skew can fabricate "fresher than now".
    return NodeIngestSource.unknown;
  }
  if (age <= _kLiveSightingMaxAge) return NodeIngestSource.livePacket;
  return NodeIngestSource.deviceDbSync;
}

// =============================================================================
// Storage Provider
// =============================================================================

/// Provides the NodeDex SQLite database instance.
final nodeDexDatabaseProvider = Provider<NodeDexDatabase>((ref) {
  ref.watch(radioScopeProvider);
  final db = NodeDexDatabase();
  bindStoreToRadioScope(ref, db, db.close);
  return db;
});

/// Provides an initialized NodeDexSqliteStore instance.
///
/// The store is initialized once and shared across all providers.
final nodeDexStoreProvider = FutureProvider<NodeDexSqliteStore>((ref) async {
  final db = ref.watch(nodeDexDatabaseProvider);
  final store = NodeDexSqliteStore(db);
  await store.init();
  // Auto-prune excess entries (>10,000) on startup
  await store.pruneExcessEntries();
  final limits = NodeDexHistoryLimits(await SharedPreferences.getInstance());
  await store.applyRetentionLimits(protectBefore: await limits.protectBefore());
  // Upload rows left queued from builds that still uploaded are never sent.
  if (!AppFeatureFlags.isNodeDexCloudUploadEnabled) {
    await store.purgeQueuedUploads();
  }
  // NodeDex stays out of device backups; its data moves to a new phone
  // through the password-protected export. File operations can clear the
  // mark, so it is applied again whenever the app goes to the background.
  if (ref.read(platformCapabilitiesProvider).supportsBackupExclusion) {
    unawaited(_excludeNodeDexFromBackup());
    ref.listen<bool>(appLifecycleProvider, (_, foreground) {
      if (!foreground) unawaited(_excludeNodeDexFromBackup());
    });
  }

  ref.onDispose(() {
    store.flush();
  });

  return store;
});

Future<void> _excludeNodeDexFromBackup() async {
  final paths = await RadioScope.instance.databaseFilesInAllScopes(
    NodeDexDatabase.fileName,
  );
  await const BackupExclusion().exclude(paths);
}

/// Provides the NodeDex Cloud Sync service.
///
/// Enabled/disabled based on the user's Cloud Sync entitlement.
final nodeDexSyncServiceProvider = Provider<NodeDexSyncService?>((ref) {
  final storeAsync = ref.watch(nodeDexStoreProvider);
  final store = storeAsync.asData?.value;
  if (store == null) return null;

  final syncService = NodeDexSyncService(
    store,
    uploadsEnabled: AppFeatureFlags.isNodeDexCloudUploadEnabled,
  );

  // Watch cloud sync entitlement to enable/disable.
  final canWrite = ref.watch(canCloudSyncWriteProvider);
  syncService.setEnabled(canWrite);

  ref.onDispose(() async {
    await syncService.dispose();
  });

  return syncService;
});

// =============================================================================
// Core NodeDex Provider
// =============================================================================

/// The source of truth for all NodeDex entries.
///
/// This notifier:
/// - Loads entries from persistent storage on init
/// - Listens to nodesProvider for automatic discovery tracking
/// - Updates encounter records when nodes are re-seen
/// - Tracks co-seen relationships for the constellation
/// - Persists changes via debounced writes to NodeDexSqliteStore
///
/// All UI components read from this provider for NodeDex data.
class NodeDexNotifier extends Notifier<Map<int, NodeDexEntry>> {
  NodeDexSqliteStore? _store;
  Timer? _coSeenTimer;

  /// Snapshot of the last known state, used during dispose when
  /// accessing [state] is forbidden by Riverpod's lifecycle rules.
  Map<int, NodeDexEntry>? _lastKnownState;

  /// Set of node numbers seen in the current session, used for
  /// co-seen relationship tracking.
  final Set<int> _sessionSeenNodes = {};

  /// Tracks the last encounter time per node to implement cooldown.
  final Map<int, DateTime> _lastEncounterTime = {};

  /// Tracks the last `lastUsedAt` write per node, throttling SQL churn from
  /// redundant `myNodeNumProvider` re-emissions on stream re-subscription.
  /// Independent from [_lastEncounterTime] so the connection-identity
  /// pipeline stays separated from mesh-observation ingest.
  final Map<int, DateTime> _lastUsedFlushTime = {};

  /// Minimum gap between encounter recordings for the same node.
  /// Override via [encounterCooldownOverride] in tests.
  static Duration _defaultEncounterCooldown = const Duration(minutes: 5);

  /// Minimum gap between `lastUsedAt` SQL writes for the same node. The
  /// throttle absorbs `myNodeNumProvider` re-emissions from things like
  /// stream re-subscription and persistence rehydrate.
  /// Override via [lastUsedCooldownOverride] in tests.
  static Duration _defaultLastUsedCooldown = const Duration(minutes: 1);

  /// Interval for co-seen relationship batch updates.
  /// Override via [coSeenFlushIntervalOverride] in tests.
  static Duration _defaultCoSeenFlushInterval = const Duration(minutes: 2);

  /// Test-only override for encounter cooldown duration.
  @visibleForTesting
  static set encounterCooldownOverride(Duration value) =>
      _defaultEncounterCooldown = value;

  /// Test-only override for last-used cooldown duration.
  @visibleForTesting
  static set lastUsedCooldownOverride(Duration value) =>
      _defaultLastUsedCooldown = value;

  /// Test-only override for co-seen flush interval.
  @visibleForTesting
  static set coSeenFlushIntervalOverride(Duration value) =>
      _defaultCoSeenFlushInterval = value;

  /// Test-only: reset durations to production defaults.
  @visibleForTesting
  static void resetTestOverrides() {
    _defaultEncounterCooldown = const Duration(minutes: 5);
    _defaultLastUsedCooldown = const Duration(minutes: 1);
    _defaultCoSeenFlushInterval = const Duration(minutes: 2);
  }

  /// Test-only: manually trigger co-seen relationship flush.
  @visibleForTesting
  void flushCoSeenForTest() => _flushCoSeenRelationships();

  /// Resolve the current modem preset value from the connected radio.
  ///
  /// Returns the protobuf int value (0–9) of the local radio's active
  /// modem preset, or null if no radio is connected or config is unknown.
  /// This is observation metadata - it tells us what *our* radio was set
  /// to when we detected a node, not the remote node's own preset.
  int? _resolveCurrentPreset() {
    try {
      final protocol = ref.read(protocolServiceProvider);
      return protocol.currentLoraConfig?.modemPreset.value;
    } catch (_) {
      return null;
    }
  }

  /// Resolve the current frequency offset from the connected device's LoRa config.
  ///
  /// Returns the offset in Hz, or null if not available. Returns null for
  /// zero offset (no point storing the default).
  double? _resolveCurrentFrequencyOffset() {
    try {
      final protocol = ref.read(protocolServiceProvider);
      final offset = protocol.currentLoraConfig?.frequencyOffset;
      // Only store non-zero offsets - zero is the default and not interesting.
      if (offset == null || offset == 0.0) return null;
      return offset;
    } catch (_) {
      return null;
    }
  }

  /// Classify how this observation reached the local radio.
  ///
  /// Combines `viaMqtt` (firmware-stamped) with `hopCount` to produce one
  /// of: directRf, mqtt, indirectRf, unknown. We never synthesize
  /// `nodeDb` here because this helper is only called from the live
  /// encounter path; sync replays skip the write.
  ObservationSource _resolveObservationSource(MeshNode node) {
    if (node.viaMqtt) return ObservationSource.mqtt;
    final hops = node.hopCount;
    if (hops == null) return ObservationSource.unknown;
    return hops > 0 ? ObservationSource.indirectRf : ObservationSource.directRf;
  }

  bool _isRecentCoSeenActivity(MeshNode node, DateTime now) {
    final lastHeard = node.lastHeard;
    if (lastHeard == null) return false;
    final age = now.difference(lastHeard);
    if (age.isNegative) return false;
    return age <= _kCoSeenRecentActivityWindow;
  }

  @override
  Map<int, NodeDexEntry> build() {
    final storeAsync = ref.watch(nodeDexStoreProvider);
    _store = storeAsync.asData?.value;

    // Activate sync service (reads entitlement, enables/disables).
    // Wire up onPullApplied so remote data reloads into the UI.
    final syncService = ref.watch(nodeDexSyncServiceProvider);
    syncService?.onPullApplied = (appliedCount) {
      if (!ref.mounted || _store == null) return;
      AppLogging.nodeDex(
        'Sync pull applied $appliedCount entries - reloading state',
      );
      _reloadFromStore();
    };

    // Start loading the position-recording choice; until it loads, positions
    // are not recorded.
    ref.read(nodeDexRecordPositionsProvider);

    // Listen to node changes for automatic discovery tracking.
    ref.listen<Map<int, MeshNode>>(nodesProvider, (previous, next) {
      if (!ref.mounted) return;
      _handleNodesUpdate(previous ?? {}, next);
    });

    // Listen to local-identity transitions and stamp firstUsedAt /
    // lastUsedAt on the matching entry. Sourced from myNodeNumProvider
    // (which fires only when the protocol stream surfaces a real connected
    // identity) and NEVER from packet ingest - the encounter pipeline and
    // the connection-identity pipeline must stay separated, otherwise sync
    // replay of the local node's stale NodeDB entry would falsely advance
    // lastUsedAt.
    //
    // The initial value at subscription time is handled separately by
    // `_init()` (after `state` is populated), since `ref.listen` with
    // `fireImmediately: true` would invoke the callback during `build()`,
    // before `state` is initialised - and `_stampLocalIdentity` reads it.
    ref.listen<int?>(myNodeNumProvider, (_, next) {
      if (!ref.mounted) return;
      if (next == null) return;
      _stampLocalIdentity(next);
    });

    ref.onDispose(() {
      _coSeenTimer?.cancel();
      // Use persistOnly to avoid setting state during dispose, which
      // would violate Riverpod's lifecycle rules.
      _flushCoSeenRelationships(persistOnly: true);
      _store?.flush();
    });

    // Initialize: load from storage and sync with current nodes.
    _init();

    return {};
  }

  Duration get _encounterCooldown => _defaultEncounterCooldown;
  Duration get _coSeenFlushInterval => _defaultCoSeenFlushInterval;
  Duration get _lastUsedCooldown => _defaultLastUsedCooldown;

  Future<void> _init() async {
    if (_store == null) return;

    try {
      AppLogging.nodeDex('Initializing - loading entries from storage');
      final entries = await _store!.loadAllAsMap();
      if (!ref.mounted) return;

      state = entries;
      _lastKnownState = entries;

      AppLogging.nodeDex('Loaded ${entries.length} entries from storage');

      // Sync with current nodes to pick up any that were discovered
      // while NodeDex was not loaded.
      final currentNodes = ref.read(nodesProvider);
      if (currentNodes.isNotEmpty) {
        _handleNodesUpdate({}, currentNodes, seedOnly: true);
      }

      // Stamp the initial connection-identity if it's already known. This
      // mirrors what the myNodeNumProvider listener does on subsequent
      // changes - the listener can't fire for the value that was present
      // at subscription time, so we read it explicitly here. Runs after
      // the seed so any newly-created self entry is in `state` already.
      final initialMyNodeNum = ref.read(myNodeNumProvider);
      if (initialMyNodeNum != null) {
        _stampLocalIdentity(initialMyNodeNum);
      }

      // Start periodic co-seen relationship flush.
      _coSeenTimer?.cancel();
      _coSeenTimer = Timer.periodic(_coSeenFlushInterval, (_) {
        if (ref.mounted) {
          _flushCoSeenRelationships();
        }
      });

      AppLogging.nodeDex(
        'Init complete - ${entries.length} entries, '
        'co-seen flush interval: ${_coSeenFlushInterval.inSeconds}s',
      );
    } catch (e, stack) {
      AppLogging.nodeDex('Error initializing: $e');
      AppLogging.storage('NodeDex: Error initializing: $e\n$stack');
    }
  }

  /// Handle node updates from the Meshtastic protocol layer.
  ///
  /// Creates new entries for newly discovered nodes and updates
  /// Stamp `firstUsedAt` / `lastUsedAt` on the entry for [nodeNum] when the
  /// app's local-identity stream emits it as the connected radio.
  ///
  /// **Driven by `myNodeNumProvider` only** - never invoked from packet
  /// ingest. The two pipelines are kept separate so that sync-replay of the
  /// local node's stale NodeDB entry through `_handleNodesUpdate` cannot
  /// falsely advance these timestamps.
  ///
  /// Throttled by `[_lastUsedFlushTime]` + `[_lastUsedCooldown]` so the
  /// myNodeNumProvider re-emissions that fire on stream re-subscription
  /// don't churn SQL.
  ///
  /// If the entry doesn't exist yet, defer silently - the discovery path
  /// in `_handleNodesUpdate` will create it shortly and the next emission
  /// (or stream rehydrate) will catch up. We don't pre-create here because
  /// `NodeDexEntry` requires a `firstSeen` and we shouldn't synthesize one
  /// from connection-identity context.
  void _stampLocalIdentity(int nodeNum) {
    if (_store == null) return;
    final entry = state[nodeNum];
    if (entry == null) {
      AppLogging.nodeDex(
        'Local identity stamp deferred for node $nodeNum: '
        'entry not yet created',
      );
      return;
    }

    final now = clock.now();
    final lastFlush = _lastUsedFlushTime[nodeNum];
    if (lastFlush != null && now.difference(lastFlush) < _lastUsedCooldown) {
      return;
    }
    _lastUsedFlushTime[nodeNum] = now;

    // Backfill firstUsedAt from firstSeen when the column has never been
    // stamped: firstUsedAt was added in schema v11, so entries that
    // existed before that update had it written as NULL, and the first
    // post-update call would otherwise stamp "now" and lose the real
    // start date. For the self entry, firstSeen has been tracked since
    // v1 and reflects when this phone first observed the node, which is
    // what the user expects "First used" to mean. For brand-new self
    // entries, firstSeen == now anyway, so the backfill is a no-op.
    final updated = entry.copyWith(
      firstUsedAt: entry.firstUsedAt ?? entry.firstSeen,
      lastUsedAt: now,
    );
    state = {...state, nodeNum: updated};
    _lastKnownState = state;
    _store!.saveEntry(updated);

    AppLogging.nodeDex(
      'Local identity stamp: node $nodeNum, '
      'firstUsedAt=${updated.firstUsedAt}, lastUsedAt=${updated.lastUsedAt}',
    );
  }

  /// encounter records for re-seen nodes.
  ///
  /// Each node update is classified via [NodeIngestSource]:
  /// - [NodeIngestSource.livePacket] → may record an encounter, refresh
  ///   activity stats, and bump co-seen / region metadata.
  /// - [NodeIngestSource.deviceDbSync] / [NodeIngestSource.initSeed] /
  ///   [NodeIngestSource.unknown] → metadata-only. lastSeen/encounter
  ///   counts/activity histograms are not inflated by reconnect replay.
  Future<void> _handleNodesUpdate(
    Map<int, MeshNode> previous,
    Map<int, MeshNode> current, {
    bool seedOnly = false,
  }) async {
    if (_store == null) return;

    final myNodeNum = ref.read(myNodeNumProvider);
    // Local radio's MeshNode (when known). Used to stamp observed-from
    // regions on remote-node entries: the coarse cell of *our* GPS at
    // encounter time, distinct from the remote node's own broadcast
    // region (seenRegions).
    final localNode = myNodeNum != null ? current[myNodeNum] : null;
    // Positions, seen areas and observed-from areas are recorded only when
    // the user has turned position recording on.
    final recordPositions =
        ref.read(nodeDexRecordPositionsProvider).asData?.value ?? false;
    final updated = Map<int, NodeDexEntry>.from(state);
    var changed = false;

    // Per-call counters for structured logging - surface how many node
    // updates landed as live sightings vs. sync replay vs. unknown so
    // production logs can confirm the bug-fix gate is firing.
    var liveCount = 0;
    var syncReplayCount = 0;
    var unknownCount = 0;
    var initSeedCount = 0;
    var encountersRecorded = 0;
    var encountersSkippedSyncReplay = 0;

    for (final entry in current.entries) {
      final nodeNum = entry.key;
      final node = entry.value;

      // Skip nodes with nodeNum 0 (invalid).
      if (nodeNum == 0) continue;

      // Own node gets a NodeDex entry (so it appears in "Your Device"
      // section and has a correct sigil), but we skip encounter counting
      // and co-seen tracking - you're always with your own device so
      // those metrics are meaningless and would pollute the graph.
      // When the user switches to a different device, the previous
      // device naturally moves to "Discovered Nodes" because
      // myNodeNumProvider changes to the newly connected device.
      final isOwnNode = nodeNum == myNodeNum;

      var existing = updated[nodeNum];
      final now = clock.now();

      // A node removed by Clear NodeDex or Forget is added again only once
      // the radio hears it after that; the radio's stored node list must not
      // bring it straight back.
      if (existing == null && !isOwnNode) {
        final cutoff = _store?.reAddCutoff(nodeNum);
        if (cutoff != null && !(node.lastHeard?.isAfter(cutoff) ?? false)) {
          continue;
        }
      }

      final source = _classifyIngestSource(node, now, isInitSeed: seedOnly);

      // Identity tracking: detect when a node's User.public_key has rotated
      // across firmware reset / factory wipe. If so, the existing row's
      // accumulators are archived and reset in place by the store before
      // any further encounter logic runs against it.
      if (existing != null) {
        final observedPubkey = _extractIdentityPubkey(node);
        if (observedPubkey != null) {
          final resolution = await _store!.resolveIdentity(
            existing: existing,
            observedPubkey: observedPubkey,
            now: now,
          );
          existing = resolution.entry;
          updated[nodeNum] = existing;
          if (resolution.outcome == IdentityResolutionOutcome.rotated) {
            changed = true;
            final hexId =
                '!${nodeNum.toRadixString(16).toUpperCase().padLeft(4, '0')}';
            AppLogging.nodeDex(
              'Identity rotation detected: $hexId, '
              'changeCount=${existing.identityChangeCount}, '
              'logged to nodedex_identity_changes (stats preserved)',
            );
          }
        }
      }

      // Tally for the per-call summary log.
      switch (source) {
        case NodeIngestSource.livePacket:
          liveCount++;
        case NodeIngestSource.deviceDbSync:
          syncReplayCount++;
        case NodeIngestSource.initSeed:
          initSeedCount++;
        case NodeIngestSource.unknown:
          unknownCount++;
      }

      // Resolve a meaningful display name from the live node data.
      // Only cache non-hex names (longName/shortName set by the user
      // or firmware, not the fallback "!AABBCCDD" format).
      final String? liveName = _resolveCacheableName(node);

      if (existing == null) {
        // New discovery: create a fresh NodeDex entry.
        final sigil = SigilGenerator.generate(nodeNum);
        // Only attach the local radio's current preset/frequency offset
        // when the node is actually freshly heard. Stale entries from the
        // device's NodeDB (heard hours or days ago on some other preset)
        // must not be tagged with whatever preset the radio happens to be
        // on right now.
        final isLive = !isOwnNode && source == NodeIngestSource.livePacket;
        final currentPreset = isLive ? _resolveCurrentPreset() : null;
        final currentFreqOffset = isLive
            ? _resolveCurrentFrequencyOffset()
            : null;
        // Observation context (transport classification + hop count) is
        // only meaningful for live remote sightings. Self-node and
        // sync-replay paths leave it null so historical reachability
        // signals don't get overwritten with stale or self values.
        final observationSource = isLive
            ? _resolveObservationSource(node)
            : null;
        final hopsAway = isLive ? node.hopCount : null;
        // `firstHeard` is when the phone first parsed the node, so a node
        // from the radio's stored node list or the init seed is dated from
        // the radio's own `lastHeard` instead (now when that is missing or
        // in the future), and it is not an encounter: nobody heard it just
        // now, and its signal and distance belong to that old reception.
        final heard = node.lastHeard;
        final discoveryTimestamp = isLive || isOwnNode
            ? node.firstHeard ?? heard ?? now
            : heard != null && !heard.isAfter(now)
            ? heard
            : now;
        final newEntry = NodeDexEntry.discovered(
          nodeNum: nodeNum,
          timestamp: discoveryTimestamp,
          encountered: isLive || isOwnNode,
          distance: isLive ? node.distance : null,
          snr: isLive ? node.snr : null,
          rssi: isLive ? node.rssi : null,
          // A position from the radio's stored node list or MQTT may be hours
          // or days old, so only a live sighting records one.
          latitude: recordPositions && isLive && node.hasPosition
              ? node.latitude
              : null,
          longitude: recordPositions && isLive && node.hasPosition
              ? node.longitude
              : null,
          observedOnPreset: currentPreset,
          frequencyOffset: currentFreqOffset,
          observationSource: observationSource,
          hopsAway: hopsAway,
          sigil: sigil,
          lastKnownName: liveName,
          lastKnownHardware: node.hardwareModel,
          lastKnownRole: node.role,
          lastKnownFirmware: node.firmwareVersion,
        );

        // Add region only when this is a live sighting; a discovered-
        // from-sync node should not anchor a region pin at a location
        // the user wasn't actually at.
        final withRegion = isLive && recordPositions
            ? _addRegionFromNode(newEntry, node, timestamp: discoveryTimestamp)
            : newEntry;
        // Also capture the local radio's region (where *we* were when the
        // remote was first heard). Gated on isLive for the same reason as
        // above: a sync-replay discovery should not stamp our current cell.
        final withObservedFrom = isLive && recordPositions
            ? _addObservedFromRegionFromLocal(
                withRegion,
                localNode,
                timestamp: discoveryTimestamp,
              )
            : withRegion;
        // Stamp the active identity pubkey so subsequent observations can
        // detect rotation. Safe to backfill at creation time - no prior
        // identity to archive yet.
        final observedPubkey = _extractIdentityPubkey(node);
        final withIdentity = observedPubkey != null
            ? withObservedFrom.copyWith(
                identityPubkey: observedPubkey,
                identityObservedAt: now,
              )
            : withObservedFrom;
        updated[nodeNum] = withIdentity;

        // Only track encounters and co-seen for nodes that are
        // genuinely heard recently - stale entries from the device's
        // node database should not inflate co-seen metrics.
        if (!seedOnly && !isOwnNode && _isRecentCoSeenActivity(node, now)) {
          _lastEncounterTime[nodeNum] = now;
          _sessionSeenNodes.add(nodeNum);
        }
        changed = true;

        final hexId =
            '!${nodeNum.toRadixString(16).toUpperCase().padLeft(4, '0')}';
        AppLogging.nodeDex(
          '${isOwnNode ? "Own device added" : "New discovery"}: '
          '$hexId (${node.displayName}), '
          'source: ${source.name}, '
          'lastHeard: ${node.lastHeard?.toIso8601String() ?? "null"}, '
          'SNR: ${node.snr ?? "n/a"}, '
          'distance: ${node.distance != null ? "${node.distance!.round()}m" : "n/a"}, '
          'viaMqtt: ${node.viaMqtt}, '
          'hopCount: ${node.hopCount ?? "n/a"}',
        );
      } else if (isOwnNode) {
        // Own node already exists - update position/region and name,
        // skip encounter counting entirely.
        var updatedEntry = existing;

        // Ensure sigil is generated if missing (e.g., from older data).
        if (updatedEntry.sigil == null) {
          updatedEntry = updatedEntry.copyWith(
            sigil: SigilGenerator.generate(nodeNum),
          );
        }

        // Update cached name if the live node has a better one.
        if (liveName != null && liveName != updatedEntry.lastKnownName) {
          updatedEntry = updatedEntry.copyWith(lastKnownName: liveName);
        }

        // Cache device info from live node data.
        updatedEntry = _updateDeviceInfo(updatedEntry, node);

        // Update region data (own device can change location).
        final withRegion = recordPositions
            ? _addRegionFromNode(updatedEntry, node)
            : updatedEntry;
        if (withRegion != existing) {
          updated[nodeNum] = withRegion;
          changed = true;
        }
      } else {
        // Existing node: check if we should record a new encounter.
        // Encounters require a live sighting - a sync-replay update with
        // a stale `node.lastHeard` (the device replayed a packet it
        // received hours ago) must not count as a fresh encounter.
        // A packet was genuinely heard since our last tick only when the
        // device's lastHeard has advanced. Without this, a nodesProvider
        // refresh (e.g. triggered by a local config change such as a
        // preset switch) would re-record encounters for every online-
        // window node and smear the new preset across nodes that were
        // actually heard on the previous one.
        final prevLastHeard = previous[nodeNum]?.lastHeard;
        final hasFreshLastHeard =
            node.lastHeard != null &&
            (prevLastHeard == null || node.lastHeard!.isAfter(prevLastHeard));
        final lastEncounter = _lastEncounterTime[nodeNum];
        final isLive = source == NodeIngestSource.livePacket;
        // isOwnNode is checked again here (in addition to the new-discovery
        // branch above) so a reconnect or nodesProvider refresh that surfaces
        // the local node with an advanced lastHeard cannot record a fake
        // self-encounter or mark self as a remote peer.
        final shouldRecord =
            !seedOnly &&
            !isOwnNode &&
            isLive &&
            hasFreshLastHeard &&
            (lastEncounter == null ||
                now.difference(lastEncounter) >= _encounterCooldown);

        if (shouldRecord) {
          final currentPreset = _resolveCurrentPreset();
          final currentFreqOffset = _resolveCurrentFrequencyOffset();
          final observationSource = _resolveObservationSource(node);
          final hopsAway = node.hopCount;
          // Encounter timestamp tracks when the node was actually heard
          // (the firmware-stamped `node.lastHeard`), not when the phone
          // processed the update. This keeps the activity histogram and
          // recent-activity bucket aligned with reality even when there
          // is a small delay between receipt and ingestion.
          final encounterTimestamp = node.lastHeard ?? now;
          var updatedEntry = existing.recordEncounter(
            timestamp: encounterTimestamp,
            distance: node.distance,
            snr: node.snr,
            rssi: node.rssi,
            latitude: recordPositions && node.hasPosition
                ? node.latitude
                : null,
            longitude: recordPositions && node.hasPosition
                ? node.longitude
                : null,
            observedOnPreset: currentPreset,
            frequencyOffset: currentFreqOffset,
            observationSource: observationSource,
            hopsAway: hopsAway,
          );

          // Ensure sigil is generated if missing (e.g., from older data).
          if (updatedEntry.sigil == null) {
            updatedEntry = updatedEntry.copyWith(
              sigil: SigilGenerator.generate(nodeNum),
            );
          }

          // Update cached name if the live node has a better one.
          if (liveName != null && liveName != updatedEntry.lastKnownName) {
            updatedEntry = updatedEntry.copyWith(lastKnownName: liveName);
          }

          // Cache device info from live node data.
          updatedEntry = _updateDeviceInfo(updatedEntry, node);

          if (recordPositions) {
            // Update region data.
            updatedEntry = _addRegionFromNode(
              updatedEntry,
              node,
              timestamp: encounterTimestamp,
            );

            // Stamp the local radio's region too (where we were when the
            // remote was heard). Distinct from the seenRegions list above,
            // which records where the remote was broadcasting from.
            updatedEntry = _addObservedFromRegionFromLocal(
              updatedEntry,
              localNode,
              timestamp: encounterTimestamp,
            );
          }

          updated[nodeNum] = updatedEntry;
          _lastEncounterTime[nodeNum] = now;
          if (_isRecentCoSeenActivity(node, now)) {
            _sessionSeenNodes.add(nodeNum);
          }
          changed = true;
          encountersRecorded++;

          final hexId =
              '!${nodeNum.toRadixString(16).toUpperCase().padLeft(4, '0')}';
          AppLogging.nodeDex(
            'Encounter recorded: $hexId, '
            'source: ${source.name}, '
            'total encounters: ${updatedEntry.encounterCount}, '
            'lastHeard: ${node.lastHeard?.toIso8601String() ?? "null"}, '
            'SNR: ${node.snr ?? "n/a"}, RSSI: ${node.rssi ?? "n/a"}',
          );
        } else {
          if (!isOwnNode &&
              !seedOnly &&
              !isLive &&
              hasFreshLastHeard &&
              source == NodeIngestSource.deviceDbSync) {
            // The node update advanced its lastHeard but the new
            // timestamp is still old enough to be classified as sync
            // replay. Track it for the per-call summary log so it's
            // visible how many encounters the gate suppressed.
            encountersSkippedSyncReplay++;
          }
          // Node didn't qualify for a new encounter (stale or within
          // cooldown), but we should still refresh cached metadata
          // from the live node data. Metadata updates don't inflate
          // any metrics - they just keep the display name, hardware
          // model, role, firmware version, and sigil current.
          var updatedEntry = existing;
          var metadataChanged = false;

          // Backfill sigil for entries created before sigil generation.
          if (updatedEntry.sigil == null) {
            updatedEntry = updatedEntry.copyWith(
              sigil: SigilGenerator.generate(nodeNum),
            );
            metadataChanged = true;
          }

          // Update cached name if the live node has a better one.
          if (liveName != null && liveName != updatedEntry.lastKnownName) {
            updatedEntry = updatedEntry.copyWith(lastKnownName: liveName);
            metadataChanged = true;
          }

          // Cache device info from live node data.
          final withDeviceInfo = _updateDeviceInfo(updatedEntry, node);
          if (withDeviceInfo != updatedEntry) {
            updatedEntry = withDeviceInfo;
            metadataChanged = true;
          }

          // NOTE: intentionally NO _addRegionFromNode, _sessionSeenNodes,
          // or _lastEncounterTime here - region updates and encounter
          // tracking are only meaningful when paired with a real encounter.

          if (metadataChanged) {
            updated[nodeNum] = updatedEntry;
            changed = true;
          }
        }
      }
    }

    if (changed) {
      state = updated;
      _lastKnownState = updated;
      // Persist changed entries.
      final changedEntries = <NodeDexEntry>[];
      for (final nodeNum in current.keys) {
        final entry = updated[nodeNum];
        if (entry != null) {
          changedEntries.add(entry);
        }
      }
      if (changedEntries.isNotEmpty) {
        _store!.saveEntries(changedEntries);
        AppLogging.nodeDex(
          'Nodes update persisted: ${changedEntries.length} entries saved, '
          'total in state: ${updated.length}, '
          'session seen: ${_sessionSeenNodes.length}',
        );
      }
    }

    // Per-call ingest summary. Surfaces whether reconnect replay is
    // being correctly classified as deviceDbSync and shows how many
    // encounters were suppressed because of it. Suppress when nothing
    // would be informative to keep production logs quiet.
    final totalProcessed =
        liveCount + syncReplayCount + initSeedCount + unknownCount;
    if (totalProcessed > 0 &&
        (syncReplayCount > 0 ||
            unknownCount > 0 ||
            encountersRecorded > 0 ||
            encountersSkippedSyncReplay > 0)) {
      AppLogging.nodeDex(
        'NodesIngest summary: total=$totalProcessed '
        'live=$liveCount syncReplay=$syncReplayCount '
        'initSeed=$initSeedCount unknown=$unknownCount '
        'encountersRecorded=$encountersRecorded '
        'encountersSkippedSyncReplay=$encountersSkippedSyncReplay '
        'seedOnly=$seedOnly',
      );
    }
  }

  /// Extract the Meshtastic-protocol `User.public_key` bytes from a
  /// [MeshNode]. Returns null when the node has no advertised pubkey
  /// (pre-v2.5 firmware or unconfigured node). Empty pubkeys map to null
  /// so a missing key never masks a real one in identity resolution.
  Uint8List? _extractIdentityPubkey(MeshNode node) {
    final pk = node.publicKey;
    if (pk == null || pk.isEmpty) return null;
    return Uint8List.fromList(pk);
  }

  /// Resolve a cacheable display name from a live MeshNode.
  /// Update cached device info (hardware model, role, firmware) from
  /// the live [MeshNode] data. Only overwrites existing values when
  /// the live node provides non-null data.
  NodeDexEntry _updateDeviceInfo(NodeDexEntry entry, MeshNode node) {
    final hw = node.hardwareModel;
    final role = node.role;
    final fw = node.firmwareVersion;

    // Only copyWith when there's actually new data to cache.
    final needsHw = hw != null && hw != entry.lastKnownHardware;
    final needsRole = role != null && role != entry.lastKnownRole;
    final needsFw = fw != null && fw != entry.lastKnownFirmware;

    if (!needsHw && !needsRole && !needsFw) return entry;

    return entry.copyWith(
      lastKnownHardware: needsHw ? hw : null,
      lastKnownRole: needsRole ? role : null,
      lastKnownFirmware: needsFw ? fw : null,
    );
  }

  ///
  /// Returns null if the node only has a placeholder name (hex ID,
  /// firmware default like "Meshtastic 2d94", or BLE advertising
  /// name) which is derivable from the nodeNum and not worth caching.
  /// Returns the longName or shortName only when it is a genuine
  /// user-configured or firmware-assigned name.
  String? _resolveCacheableName(MeshNode node) {
    // Use the centralized resolver to filter out all placeholder
    // patterns (hex IDs, firmware defaults, BLE names, etc.).
    final sanitizedLong = NodeDisplayNameResolver.sanitizeName(node.longName);
    if (sanitizedLong != null) return sanitizedLong;
    final sanitizedShort = NodeDisplayNameResolver.sanitizeName(node.shortName);
    if (sanitizedShort != null) return sanitizedShort;
    return null;
  }

  /// Add region information to an entry based on node data.
  ///
  /// Uses position-derived geohash prefix when available, or falls
  /// back to the LoRa region code from device configuration.
  NodeDexEntry _addRegionFromNode(
    NodeDexEntry entry,
    MeshNode node, {
    DateTime? timestamp,
  }) {
    if (node.hasPosition && node.latitude != null && node.longitude != null) {
      final regionId = _coarseGeohash(node.latitude!, node.longitude!);
      final label = _regionLabel(node.latitude!, node.longitude!);
      return entry.addRegion(regionId, label, timestamp: timestamp);
    }
    return entry;
  }

  /// Stamp the local radio's coarse region onto a remote-node entry.
  ///
  /// Records where *our* radio was when the remote node was encountered,
  /// derived from the local MeshNode's lat/lon. No-op when the local
  /// node is unknown or has no position. Use the same coarse-geohash
  /// grid as [_addRegionFromNode] so the two lists are comparable.
  NodeDexEntry _addObservedFromRegionFromLocal(
    NodeDexEntry entry,
    MeshNode? localNode, {
    DateTime? timestamp,
  }) {
    if (localNode == null) return entry;
    if (!localNode.hasPosition ||
        localNode.latitude == null ||
        localNode.longitude == null) {
      return entry;
    }
    final regionId = _coarseGeohash(localNode.latitude!, localNode.longitude!);
    final label = _regionLabel(localNode.latitude!, localNode.longitude!);
    return entry.addObservedFromRegion(regionId, label, timestamp: timestamp);
  }

  /// Generate a coarse geohash-like region identifier.
  ///
  /// Uses a simple grid-based approach rather than full geohash
  /// to keep the implementation lightweight. Each cell is roughly
  /// 1 degree x 1 degree (~111km at the equator).
  String _coarseGeohash(double lat, double lon) {
    // Round to 1-degree grid.
    final latGrid = lat.floor();
    final lonGrid = lon.floor();
    return 'g${latGrid}_$lonGrid';
  }

  /// Generate a human-readable region label from coordinates.
  ///
  /// Uses cardinal direction and degree range for now.
  /// A future version could use reverse geocoding.
  String _regionLabel(double lat, double lon) {
    final ns = lat >= 0 ? 'N' : 'S';
    final ew = lon >= 0 ? 'E' : 'W';
    final latDeg = lat.abs().floor();
    final lonDeg = lon.abs().floor();
    return '$latDeg\u00B0$ns $lonDeg\u00B0$ew';
  }

  /// Flush co-seen relationships for all nodes seen this session.
  ///
  /// For each pair of nodes seen in this session, increments their
  /// co-seen counter. This powers the constellation visualization.
  /// Flush co-seen relationships to state and storage.
  ///
  /// When [persistOnly] is true (e.g. during dispose), the method writes
  /// directly to the store without setting [state], which would violate
  /// Riverpod's lifecycle rules. During normal periodic flushes,
  /// [persistOnly] is false and both state and storage are updated.
  void _flushCoSeenRelationships({bool persistOnly = false}) {
    if (_sessionSeenNodes.length < 2) return;

    AppLogging.nodeDex(
      'Flushing co-seen relationships for ${_sessionSeenNodes.length} nodes '
      '(persistOnly: $persistOnly)',
    );

    // During dispose (persistOnly), reading `state` is forbidden by Riverpod.
    // Use the store's last-known cache instead so we can still persist
    // relationships that were accumulated during this session.
    final Map<int, NodeDexEntry> source;
    if (persistOnly) {
      // _lastKnownState is snapshotted whenever state is set normally.
      if (_lastKnownState == null || _lastKnownState!.isEmpty) {
        _sessionSeenNodes.clear();
        return;
      }
      source = _lastKnownState!;
    } else {
      source = state;
    }

    final flushTimestamp = clock.now();
    // Every pair is linked, so the work is quadratic in the nodes seen. A
    // window on a busy mesh can hold thousands, which froze the app; only
    // the most recently encountered take part.
    final nodeList = _sessionSeenNodes.toList()
      ..sort(
        (a, b) => (_lastEncounterTime[b] ?? flushTimestamp).compareTo(
          _lastEncounterTime[a] ?? flushTimestamp,
        ),
      );
    final linked = nodeList.take(kMaxCoSeenNodesPerFlush).toList();
    final updated = Map<int, NodeDexEntry>.from(source);
    var changed = false;

    for (final nodeNum in linked) {
      final entry = updated[nodeNum];
      if (entry == null) continue;
      updated[nodeNum] = entry.addCoSeenMany(linked, timestamp: flushTimestamp);
      changed = true;
    }

    if (changed) {
      final pairCount = (linked.length * (linked.length - 1)) ~/ 2;
      AppLogging.nodeDex(
        'Co-seen flush complete: $pairCount pairs processed '
        'across ${linked.length} of ${nodeList.length} nodes',
      );
      if (!persistOnly) {
        state = updated;
        _lastKnownState = updated;
      }
      _store?.saveEntries(updated.values.toList());
    }

    // Clear session tracking for the next interval.
    _sessionSeenNodes.clear();
  }

  // ---------------------------------------------------------------------------
  // Public mutation methods
  // ---------------------------------------------------------------------------

  /// Set the social tag for a node.
  void setSocialTag(int nodeNum, NodeSocialTag? tag) {
    final entry = state[nodeNum];
    if (entry == null) {
      AppLogging.nodeDex(
        'setSocialTag failed - node $nodeNum not found in state',
      );
      return;
    }

    final previousTag = entry.socialTag?.name ?? 'none';
    final newTag = tag?.name ?? 'cleared';

    final updated = tag != null
        ? entry.copyWith(socialTag: tag)
        : entry.copyWith(clearSocialTag: true);

    final newState = {...state, nodeNum: updated};
    state = newState;
    _lastKnownState = newState;
    _store?.saveEntry(updated);

    final hexId = '!${nodeNum.toRadixString(16).toUpperCase().padLeft(4, '0')}';
    AppLogging.nodeDex(
      'Social tag updated for $hexId: $previousTag -> $newTag',
    );

    // Push to cloud immediately so user mutations are not lost if the
    // app is closed or the user signs out before the periodic cycle.
    _triggerImmediateSync();
  }

  /// Set the user note for a node.
  void setUserNote(int nodeNum, String? note) {
    final entry = state[nodeNum];
    if (entry == null) {
      AppLogging.nodeDex(
        'setUserNote failed - node $nodeNum not found in state',
      );
      return;
    }

    final trimmed = note?.trim();
    final updated = (trimmed == null || trimmed.isEmpty)
        ? entry.copyWith(clearUserNote: true)
        : entry.copyWith(userNote: safeTruncate(trimmed, 280));

    final newState = {...state, nodeNum: updated};
    state = newState;
    _lastKnownState = newState;
    _store?.saveEntry(updated);

    final hexId = '!${nodeNum.toRadixString(16).toUpperCase().padLeft(4, '0')}';
    AppLogging.nodeDex(
      'User note updated for $hexId: '
      '${(trimmed == null || trimmed.isEmpty) ? "(cleared)" : "${trimmed.length} chars"}',
    );

    // Push to cloud immediately so user mutations are not lost if the
    // app is closed or the user signs out before the periodic cycle.
    _triggerImmediateSync();
  }

  /// Set a local nickname for a node.
  ///
  /// The nickname overrides all other name resolution sources (live mesh
  /// name, cached name, hex fallback). Pass null or empty to clear.
  /// Capped at 40 characters.
  void setLocalNickname(int nodeNum, String? nickname) {
    final entry = state[nodeNum];
    if (entry == null) {
      AppLogging.nodeDex(
        'setLocalNickname failed - node $nodeNum not found in state',
      );
      return;
    }

    final trimmed = nickname?.trim();
    final updated = (trimmed == null || trimmed.isEmpty)
        ? entry.copyWith(clearLocalNickname: true)
        : entry.copyWith(localNickname: safeTruncate(trimmed, 40));

    final newState = {...state, nodeNum: updated};
    state = newState;
    _lastKnownState = newState;
    _store?.saveEntry(updated);

    final hexId = '!${nodeNum.toRadixString(16).toUpperCase().padLeft(4, '0')}';
    AppLogging.nodeDex(
      'Local nickname updated for $hexId: '
      '${(trimmed == null || trimmed.isEmpty) ? "(cleared)" : '"$trimmed"'}',
    );

    _triggerImmediateSync();
  }

  /// Apply a SIP identity/capability update to a NodeDex entry.
  ///
  /// Called by the SIP NodeDex bridge when a peer is discovered or
  /// an identity claim is verified. The [updatedEntry] comes from
  /// [SipNodeDexBridge] with SIP fields already applied.
  void applySipUpdate(NodeDexEntry updatedEntry) {
    final nodeNum = updatedEntry.nodeNum;
    if (state[nodeNum] == null) {
      AppLogging.nodeDex(
        'applySipUpdate - node $nodeNum not in state, inserting',
      );
    }

    final newState = {...state, nodeNum: updatedEntry};
    state = newState;
    _lastKnownState = newState;
    _store?.saveEntry(updatedEntry);
  }

  /// Apply the retention limits to all history, including history recorded
  /// before they took effect. Irreversible; called only after the user
  /// confirms. Pending saves are flushed first and the state reloaded after,
  /// so the in-memory entries never write the old history back. A node saved
  /// in the moment between the two keeps its older positions until the
  /// limits run again at the next launch.
  Future<void> applyHistoryLimitsToAll() async {
    final store = _store;
    if (store == null) return;
    await store.flush();
    await store.applyRetentionLimits();
    await _reloadFromStore();
  }

  /// Delete everything NodeDex recorded about [nodeNum]. Irreversible; called
  /// only after the user confirms. The node is added again only if the radio
  /// hears it after this.
  Future<void> forgetNode(int nodeNum) async {
    final store = _store;
    if (store == null) return;
    _sessionSeenNodes.remove(nodeNum);
    _lastEncounterTime.remove(nodeNum);
    await store.flush();
    await store.forgetNode(nodeNum);
    await _reloadFromStore();
    AppLogging.nodeDex('Forgot node $nodeNum');
  }

  /// Delete every saved position and area for the radio in use. Irreversible;
  /// called only after the user confirms.
  Future<void> clearLocationHistory() async {
    final store = _store;
    if (store == null) return;
    await store.flush();
    await store.clearLocationHistory();
    await _reloadFromStore();
    AppLogging.nodeDex('Location history cleared');
  }

  // ---------------------------------------------------------------------------
  // Cloud sync helpers
  // ---------------------------------------------------------------------------

  /// Reload the notifier's in-memory state from the SQLite store.
  ///
  /// Called after the sync service pulls remote changes so the UI
  /// reflects data that was merged into SQLite by [applySyncPull].
  Future<void> _reloadFromStore() async {
    if (_store == null) return;

    try {
      final entries = await _store!.loadAllAsMap();
      if (!ref.mounted) return;

      state = entries;
      _lastKnownState = entries;
      AppLogging.nodeDex(
        'Reloaded ${entries.length} entries from store after sync pull',
      );
    } catch (e) {
      AppLogging.nodeDex('Error reloading from store after sync pull: $e');
    }
  }

  /// Flush pending saves to SQLite and drain the outbox immediately.
  ///
  /// This ensures user-initiated mutations (social tag, notes) reach
  /// Firestore promptly rather than waiting for the 2-minute periodic
  /// sync cycle. Without this, data is silently lost if the user signs
  /// out or closes the app before the next cycle.
  void _triggerImmediateSync() {
    if (_store == null) return;

    // Read the sync service once - do not watch (this is a callback,
    // not a build method).
    final syncService = ref.read(nodeDexSyncServiceProvider);
    if (syncService == null || !syncService.isEnabled) return;

    // Fire-and-forget: flush debounced saves then drain outbox.
    unawaited(_doImmediateSync(syncService));
  }

  Future<void> _doImmediateSync(NodeDexSyncService syncService) async {
    try {
      // Flush ensures the outbox entry exists in SQLite.
      await _store!.flush();
      // Drain pushes it to Firestore.
      await syncService.drainOutboxNow();
    } catch (e) {
      AppLogging.nodeDex('Immediate sync after mutation failed: $e');
    }
  }

  /// Increment the message count for a node and its co-seen edges.
  ///
  /// In addition to incrementing the node's own message count, this also
  /// increments [CoSeenRelationship.messageCount] for every co-seen
  /// relationship between this node and other nodes that are currently
  /// active in the session.
  ///
  /// Pair this with [recordEncounter] when the message is also proof of
  /// recent activity (i.e. fresh inbound traffic) so that
  /// [NodeDexEntry.lastSeen] advances even when the node-tick encounter
  /// gates (`isRecentlyHeard` + `hasFreshLastHeard` + cooldown) would
  /// have suppressed an encounter.
  void recordMessage(int nodeNum, {int count = 1}) {
    final entry = state[nodeNum];
    if (entry == null) return;

    AppLogging.nodeDex(
      'Recording $count message(s) for node $nodeNum, '
      'previous total: ${entry.messageCount}',
    );

    var updated = entry.incrementMessages(by: count);

    // Increment per-edge message counts for all session peers that
    // have an existing co-seen relationship with this node.
    if (_sessionSeenNodes.contains(nodeNum)) {
      for (final peerNum in _sessionSeenNodes) {
        if (peerNum == nodeNum) continue;
        // Only increment if the relationship already exists - we do not
        // create new co-seen relationships from message activity alone.
        if (updated.coSeenNodes.containsKey(peerNum)) {
          updated = updated.incrementCoSeenMessages(peerNum, by: count);
        }
      }
    }

    final newState = {...state, nodeNum: updated};
    state = newState;
    _lastKnownState = newState;
    _store?.saveEntry(updated);

    final hexId = '!${nodeNum.toRadixString(16).toUpperCase().padLeft(4, '0')}';
    AppLogging.nodeDex(
      'Message count updated for $hexId: ${updated.messageCount} total',
    );
  }

  /// Record an encounter that did not arrive through the [nodesProvider]
  /// `lastHeard` polling path - typically a received text message, which
  /// is direct proof that the sender was on-mesh at [timestamp].
  ///
  /// Bypasses the tick-path freshness gate (`hasFreshLastHeard`) and the
  /// tick-path cooldown bookkeeping (`_lastEncounterTime`) - those guard
  /// against re-recording the same `node.lastHeard` value. The
  /// entry-level cooldown inside [NodeDexEntry.recordEncounter]
  /// (`encounterCooldownMinutes`) still applies, so chatty channels do
  /// not inflate `encounterCount`.
  ///
  /// Skips updates whose [timestamp] is not newer than the entry's
  /// current `lastSeen`, so background-merged stale messages cannot
  /// regress the timeline. Returns `true` when the entry was updated.
  bool recordEncounter(int nodeNum, {required DateTime timestamp}) {
    final entry = state[nodeNum];
    if (entry == null) {
      AppLogging.nodeDex(
        'Skipping message-derived encounter: node $nodeNum not in NodeDex',
      );
      return false;
    }

    if (!timestamp.isAfter(entry.lastSeen)) {
      AppLogging.nodeDex(
        'Skipping message-derived encounter for $nodeNum: '
        'timestamp ${timestamp.toIso8601String()} not newer than '
        'lastSeen ${entry.lastSeen.toIso8601String()}',
      );
      return false;
    }

    final updated = entry.recordEncounter(timestamp: timestamp);
    final newState = {...state, nodeNum: updated};
    state = newState;
    _lastKnownState = newState;
    _store?.saveEntry(updated);

    final hexId = '!${nodeNum.toRadixString(16).toUpperCase().padLeft(4, '0')}';
    AppLogging.nodeDex(
      'Message-derived encounter: $hexId at ${timestamp.toIso8601String()}, '
      'encounterCount: ${updated.encounterCount}, '
      'lastSeen: ${updated.lastSeen.toIso8601String()}',
    );
    return true;
  }

  /// Force a refresh from storage.
  Future<void> refresh() async {
    if (_store == null) return;

    AppLogging.nodeDex('Refreshing entries from storage');

    try {
      final entries = await _store!.loadAllAsMap();
      if (!ref.mounted) return;
      state = entries;
      _lastKnownState = entries;

      AppLogging.nodeDex('Refresh complete - ${entries.length} entries loaded');
    } catch (e) {
      AppLogging.nodeDex('Error refreshing: $e');
      AppLogging.storage('NodeDex: Error refreshing: $e');
    }
  }

  /// Clear all NodeDex data.
  Future<void> clearAll() async {
    AppLogging.nodeDex('Clearing all NodeDex data (${state.length} entries)');
    state = {};
    _lastKnownState = {};
    _sessionSeenNodes.clear();
    _lastEncounterTime.clear();
    await _store?.clearAll();
    AppLogging.nodeDex('All NodeDex data cleared');
  }

  /// Export all entries as JSON.
  Future<String?> exportJson() async {
    AppLogging.nodeDex('Exporting ${state.length} entries as JSON');
    final json = await _store?.exportJson();
    AppLogging.nodeDex(
      'Export complete: ${json != null ? "${json.length} chars" : "failed"}',
    );
    return json;
  }

  /// Import entries from JSON.
  Future<int> importJson(String jsonString) async {
    AppLogging.nodeDex(
      'Importing entries from JSON (${jsonString.length} chars)',
    );
    final count = await _store?.importJson(jsonString) ?? 0;
    if (count > 0) {
      await refresh();
    }
    AppLogging.nodeDex('Import complete - $count entries imported');
    return count;
  }

  /// Parse a JSON import string without modifying state.
  ///
  /// Returns an empty list on invalid input.
  List<NodeDexEntry> parseImportJson(String jsonString) {
    return _store?.parseImportJson(jsonString) ?? [];
  }

  /// Build an [ImportPreview] by analyzing the given entries against
  /// the current local state.
  ///
  /// Uses live [nodesProvider] data to resolve display names.
  /// Does not modify any state.
  Future<ImportPreview> previewImport(List<NodeDexEntry> entries) async {
    if (_store == null) {
      return const ImportPreview(entries: [], totalImported: 0);
    }

    final nodes = ref.read(nodesProvider);
    String nameResolver(int nodeNum) {
      final node = nodes[nodeNum];
      if (node != null) return node.displayName;
      // Fall back to cached name from NodeDex entry.
      final entry = state[nodeNum];
      if (entry?.lastKnownName != null) return entry!.lastKnownName!;
      return NodeDisplayNameResolver.defaultName(nodeNum);
    }

    return _store!.previewImport(entries, displayNameResolver: nameResolver);
  }

  /// Apply an import using a specific [MergeStrategy] and optional
  /// per-entry [ConflictResolution] overrides.
  ///
  /// Returns the number of entries that were added or updated.
  Future<int> importWithStrategy({
    required ImportPreview preview,
    required MergeStrategy strategy,
    Map<int, ConflictResolution> resolutions = const {},
  }) async {
    if (_store == null) return 0;

    AppLogging.nodeDex(
      'Importing with strategy: ${strategy.name}, '
      '${preview.entries.length} entries to process, '
      '${resolutions.length} custom resolutions',
    );

    final count = await _store!.importWithMerge(
      preview: preview,
      strategy: strategy,
      resolutions: resolutions,
    );

    if (count > 0) {
      await refresh();
    }

    AppLogging.nodeDex(
      'Strategy import complete - $count entries added/updated',
    );
    return count;
  }
}

final nodeDexProvider =
    NotifierProvider<NodeDexNotifier, Map<int, NodeDexEntry>>(
      NodeDexNotifier.new,
    );

// =============================================================================
// Derived Providers
// =============================================================================

/// Provider for a single NodeDex entry by node number.
///
/// Returns null if the node has not been discovered yet.
/// Loads the logged identity changes (pubkey rotations) for a node,
/// newest-first. Powers the compact "Identity changes" sheet opened
/// from the detail-screen banner when `entry.identityChangeCount > 0`.
/// Resolves to an empty list when the node has never rotated.
final nodeDexIdentityChangesProvider =
    FutureProvider.family<List<IdentityChangeRecord>, int>((
      ref,
      nodeNum,
    ) async {
      final store = await ref.watch(nodeDexStoreProvider.future);
      return store.getIdentityChanges(nodeNum);
    });

final nodeDexEntryProvider = Provider.family<NodeDexEntry?, int>((
  ref,
  nodeNum,
) {
  final entries = ref.watch(nodeDexProvider);
  return entries[nodeNum];
});

/// Single authority for "is this NodeDex entry the user's own connected device?".
///
/// Every NodeDex UI/widget that needs to branch on self vs. remote MUST consume
/// this provider - never compare nodeNum to myNodeNum inline. Centralizing the
/// check keeps the rule consistent if the source of identity ever changes
/// (e.g. multi-radio context) and lets us add tests at one boundary.
///
/// Returns false when the local node identity is not yet known so callers
/// default to the safe (remote-peer) presentation.
final nodeDexIsSelfProvider = Provider.family<bool, int>((ref, nodeNum) {
  final myNodeNum = ref.watch(myNodeNumProvider);
  if (myNodeNum == null) return false;
  return myNodeNum == nodeNum;
});

@immutable
class NodeDexCoSeenLink {
  final int otherNodeNum;
  final CoSeenRelationship relationship;

  const NodeDexCoSeenLink({
    required this.otherNodeNum,
    required this.relationship,
  });
}

final nodeDexHistoricalCoSeenLinksProvider =
    Provider.family<List<NodeDexCoSeenLink>, int>((ref, nodeNum) {
      final entry = ref.watch(nodeDexEntryProvider(nodeNum));
      if (entry == null || entry.coSeenNodes.isEmpty) return const [];

      final links = <NodeDexCoSeenLink>[];
      for (final link in entry.coSeenNodes.entries) {
        links.add(
          NodeDexCoSeenLink(otherNodeNum: link.key, relationship: link.value),
        );
      }

      links.sort(_compareNodeDexCoSeenLinks);
      return List<NodeDexCoSeenLink>.unmodifiable(links);
    });

final nodeDexRecentCoSeenLinksProvider =
    Provider.family<List<NodeDexCoSeenLink>, int>((ref, nodeNum) {
      final entry = ref.watch(nodeDexEntryProvider(nodeNum));
      if (entry == null) return const [];

      final historicalLinks = ref.watch(
        nodeDexHistoricalCoSeenLinksProvider(nodeNum),
      );
      if (historicalLinks.isEmpty) return const [];

      final entries = ref.watch(nodeDexProvider);
      final liveNodes = ref.watch(nodesProvider);
      final now = clock.now();
      final selfNode = liveNodes[nodeNum];

      if (!_isCoSeenNodeRecentlyActive(entry, selfNode, now)) {
        return const [];
      }

      final links = <NodeDexCoSeenLink>[];
      for (final link in historicalLinks) {
        final otherNodeNum = link.otherNodeNum;
        final relationship = link.relationship;
        final otherEntry = entries[otherNodeNum];
        if (otherEntry == null) continue;

        final otherNode = liveNodes[otherNodeNum];
        if (!_isCoSeenRelationshipRecent(relationship, now)) continue;
        if (!_isCoSeenNodeRecentlyActive(otherEntry, otherNode, now)) {
          continue;
        }
        if (!_isCoSeenLocallyPlausible(
          entry,
          selfNode,
          otherEntry,
          otherNode,
          now,
        )) {
          continue;
        }

        links.add(
          NodeDexCoSeenLink(
            otherNodeNum: otherNodeNum,
            relationship: relationship,
          ),
        );
      }

      links.sort(_compareNodeDexCoSeenLinks);
      return List<NodeDexCoSeenLink>.unmodifiable(links);
    });

int _compareNodeDexCoSeenLinks(NodeDexCoSeenLink a, NodeDexCoSeenLink b) {
  final countCompare = b.relationship.count.compareTo(a.relationship.count);
  if (countCompare != 0) return countCompare;

  final lastSeenCompare = b.relationship.lastSeen.compareTo(
    a.relationship.lastSeen,
  );
  if (lastSeenCompare != 0) return lastSeenCompare;

  return a.otherNodeNum.compareTo(b.otherNodeNum);
}

bool _isCoSeenRelationshipRecent(
  CoSeenRelationship relationship,
  DateTime now,
) {
  final age = now.difference(relationship.lastSeen);
  if (age.isNegative) return false;
  return age <= _kCoSeenRecentActivityWindow;
}

bool _isCoSeenNodeRecentlyActive(
  NodeDexEntry entry,
  MeshNode? liveNode,
  DateTime now,
) {
  if (liveNode != null) {
    final liveLastHeard = liveNode.lastHeard;
    if (liveLastHeard == null) return false;
    final age = now.difference(liveLastHeard);
    if (age.isNegative) return false;
    return age <= _kCoSeenRecentActivityWindow;
  }

  final entryAge = now.difference(entry.lastSeen);
  if (entryAge.isNegative) return false;
  return entryAge <= _kCoSeenRecentActivityWindow;
}

bool _isCoSeenLocallyPlausible(
  NodeDexEntry entry,
  MeshNode? liveNode,
  NodeDexEntry otherEntry,
  MeshNode? otherNode,
  DateTime now,
) {
  final a = _resolveRecentCoSeenPosition(entry, liveNode, now);
  final b = _resolveRecentCoSeenPosition(otherEntry, otherNode, now);
  if (a == null || b == null) return true;

  final distance = _coSeenHaversineMeters(a.$1, a.$2, b.$1, b.$2);
  return distance <= _kCoSeenMaxPlausibleDistanceMeters;
}

(double, double)? _resolveRecentCoSeenPosition(
  NodeDexEntry entry,
  MeshNode? liveNode,
  DateTime now,
) {
  if (liveNode != null &&
      liveNode.hasPosition &&
      _isMeshNodeLastHeardRecent(liveNode, now)) {
    return (liveNode.latitude!, liveNode.longitude!);
  }

  for (final encounter in entry.encounters.reversed) {
    if (encounter.latitude == null || encounter.longitude == null) {
      continue;
    }
    final age = now.difference(encounter.timestamp);
    if (!age.isNegative && age <= _kCoSeenRecentActivityWindow) {
      return (encounter.latitude!, encounter.longitude!);
    }
  }

  return null;
}

bool _isMeshNodeLastHeardRecent(MeshNode node, DateTime now) {
  final lastHeard = node.lastHeard;
  if (lastHeard == null) return false;
  final age = now.difference(lastHeard);
  if (age.isNegative) return false;
  return age <= _kCoSeenRecentActivityWindow;
}

double _coSeenHaversineMeters(
  double lat1,
  double lon1,
  double lat2,
  double lon2,
) {
  const earthRadius = 6371000.0;
  final dLat = (lat2 - lat1) * (math.pi / 180.0);
  final dLon = (lon2 - lon1) * (math.pi / 180.0);
  final a =
      math.sin(dLat / 2.0) * math.sin(dLat / 2.0) +
      math.cos(lat1 * (math.pi / 180.0)) *
          math.cos(lat2 * (math.pi / 180.0)) *
          math.sin(dLon / 2.0) *
          math.sin(dLon / 2.0);
  final c = 2.0 * math.atan2(math.sqrt(a), math.sqrt(1.0 - a));
  return earthRadius * c;
}

/// Provider for the computed trait of a specific node.
///
/// Combines NodeDex encounter history with live MeshNode telemetry
/// to produce a trait classification.
final nodeDexTraitProvider = Provider.family<TraitResult, int>((ref, nodeNum) {
  final entry = ref.watch(nodeDexEntryProvider(nodeNum));
  if (entry == null) {
    return const TraitResult(primary: NodeTrait.unknown, confidence: 1.0);
  }

  // Get live telemetry from the nodes provider for richer inference.
  final nodes = ref.watch(nodesProvider);
  final node = nodes[nodeNum];

  return TraitEngine.infer(
    entry: entry,
    role: node?.role,
    uptimeSeconds: node?.uptimeSeconds,
    channelUtilization: node?.channelUtilization,
    airUtilTx: node?.airUtilTx,
  );
});

/// Provider for the full ranked trait list with evidence for a node.
///
/// Returns 3–7 [ScoredTrait] entries sorted by descending confidence,
/// each with evidence lines explaining the score. Used by the field
/// journal detail view to show "why this trait" information.
final nodeDexScoredTraitsProvider = Provider.family<List<ScoredTrait>, int>((
  ref,
  nodeNum,
) {
  final entry = ref.watch(nodeDexEntryProvider(nodeNum));
  if (entry == null) {
    return const [
      ScoredTrait(
        trait: NodeTrait.unknown,
        confidence: 1.0,
        evidence: [
          TraitEvidence(observation: 'Node not found in NodeDex', weight: 1.0),
        ],
      ),
    ];
  }

  final nodes = ref.watch(nodesProvider);
  final node = nodes[nodeNum];

  return TraitEngine.inferAll(
    entry: entry,
    role: node?.role,
    uptimeSeconds: node?.uptimeSeconds,
    channelUtilization: node?.channelUtilization,
    airUtilTx: node?.airUtilTx,
  );
});

/// Provider for the patina score of a specific node.
///
/// Computes the 0–100 digital history score from six orthogonal
/// axes: tenure, encounters, reach, signal depth, social, and recency.
final nodeDexPatinaProvider = Provider.family<PatinaResult, int>((
  ref,
  nodeNum,
) {
  final entry = ref.watch(nodeDexEntryProvider(nodeNum));
  if (entry == null) {
    return const PatinaResult(
      score: 0,
      tenure: 0,
      encounters: 0,
      reach: 0,
      signalDepth: 0,
      social: 0,
      recency: 0,
      stampLabel: 'Trace',
    );
  }
  return PatinaScore.compute(entry);
});

/// Provider for the computed trust level of a specific node.
///
/// Combines encounter frequency, node age, message count, relay role,
/// and recency into a single trust classification. Only meaningful
/// at disclosure tier 1+ (>= 2 encounters, >= 1 hour age).
final nodeDexTrustProvider = Provider.family<TrustResult, int>((ref, nodeNum) {
  final entry = ref.watch(nodeDexEntryProvider(nodeNum));
  if (entry == null) {
    return const TrustResult(
      score: 0,
      level: TrustLevel.unknown,
      frequentlySeen: 0,
      longLived: 0,
      directContact: 0,
      relayUsefulness: 0,
      networkPresence: 0,
    );
  }

  // Use live role from mesh node when available.
  final nodes = ref.watch(nodesProvider);
  final node = nodes[nodeNum];

  return TrustScore.compute(entry, role: node?.role);
});

/// Provider for the progressive disclosure state of a specific node.
///
/// Determines which field journal elements are visible based on
/// the node's accumulated history. Controls overlay density,
/// trait evidence visibility, field note display, and more.
final nodeDexDisclosureProvider = Provider.family<DisclosureState, int>((
  ref,
  nodeNum,
) {
  final entry = ref.watch(nodeDexEntryProvider(nodeNum));
  if (entry == null) {
    return const DisclosureState(
      showSigil: true,
      showPrimaryTrait: false,
      showTraitEvidence: false,
      showFieldNote: false,
      showAllTraits: false,
      showPatinaStamp: false,
      showTimeline: false,
      showOverlay: false,
      overlayDensity: 0,
      tier: DisclosureTier.trace,
    );
  }
  return ProgressiveDisclosure.compute(entry);
});

// =============================================================================
// Node Summary Provider
// =============================================================================

/// Computed summary insights for a specific node.
///
/// Returns a deterministic [NodeSummary] derived from the node's
/// encounter history. Same entry always produces the same summary.
final nodeSummaryProvider = Provider.family<NodeSummary, int>((ref, nodeNum) {
  final entry = ref.watch(nodeDexEntryProvider(nodeNum));
  if (entry == null) {
    return NodeSummary(
      timeDistribution: {for (final b in TimeOfDayBucket.values) b: 0},
      currentStreak: 0,
      totalEncounters: 0,
      summaryText:
          'Keep observing to build a profile', // lint-allow: hardcoded-string
      activeDaysLast14: 0,
    );
  }
  return NodeSummaryEngine.compute(entry);
});

// =============================================================================
// Node Activity Timeline Provider
// =============================================================================

/// Aggregates all observable events for a single node into a unified
/// chronological feed sorted by timestamp descending.
///
/// Data sources:
///   - Encounter records (SQLite via NodeDexEntry)
///   - Messages to/from the node (in-memory via messagesProvider)
///   - Presence transitions (SQLite via presence_transitions table)
///   - Signals from the node (in-memory via signalsFromNodeProvider)
///   - First-seen milestone (NodeDexEntry.firstSeen)
///
/// Returns the complete event list. Pagination (how many events to
/// reveal at once) is handled on the widget side via display count.
final nodeActivityTimelineProvider =
    FutureProvider.family<List<NodeActivityEvent>, int>((ref, nodeNum) async {
      return _buildTimeline(ref, nodeNum);
    });

/// Maximum gap between consecutive encounters before a new session starts.
const Duration _kSessionGap = Duration(minutes: 30);

/// Groups consecutive [EncounterRecord]s into session-level events.
///
/// Encounters separated by less than [_kSessionGap] are merged into a
/// single [EncounterActivityEvent] whose [timestamp] is the newest
/// encounter, [sessionStart] is the oldest, and metric fields hold the
/// best values from the session.
List<EncounterActivityEvent> _groupEncounters(List<EncounterRecord> records) {
  if (records.isEmpty) return const [];

  // Sort ascending (oldest first) so we can iterate forward.
  final sorted = records.toList()
    ..sort((a, b) => a.timestamp.compareTo(b.timestamp));

  final sessions = <EncounterActivityEvent>[];
  var sessionRecords = <EncounterRecord>[sorted.first];

  for (int i = 1; i < sorted.length; i++) {
    final gap = sorted[i].timestamp.difference(sessionRecords.last.timestamp);
    if (gap <= _kSessionGap) {
      sessionRecords.add(sorted[i]);
    } else {
      sessions.add(_collapseSession(sessionRecords));
      sessionRecords = [sorted[i]];
    }
  }
  sessions.add(_collapseSession(sessionRecords));
  return sessions;
}

EncounterActivityEvent _collapseSession(List<EncounterRecord> records) {
  assert(records.isNotEmpty);

  // Latest encounter = timestamp (sorts newest-first in the timeline).
  final newest = records.last;
  final oldest = records.first;

  // Best metrics across the session.
  double? bestDistance;
  int? bestSnr;
  int? bestRssi;

  for (final r in records) {
    if (r.distanceMeters != null) {
      if (bestDistance == null || r.distanceMeters! < bestDistance) {
        bestDistance = r.distanceMeters;
      }
    }
    if (r.snr != null) {
      if (bestSnr == null || r.snr! > bestSnr) {
        bestSnr = r.snr;
      }
    }
    if (r.rssi != null) {
      if (bestRssi == null || r.rssi! > bestRssi) {
        bestRssi = r.rssi;
      }
    }
  }

  return EncounterActivityEvent(
    timestamp: newest.timestamp,
    sessionStart: oldest.timestamp,
    count: records.length,
    distanceMeters: bestDistance,
    snr: bestSnr,
    rssi: bestRssi,
    latitude: newest.latitude,
    longitude: newest.longitude,
  );
}

Future<List<NodeActivityEvent>> _buildTimeline(Ref ref, int nodeNum) async {
  final events = <NodeActivityEvent>[];

  // Watch all reactive in-memory sources before the async gap so that
  // the provider recomputes when underlying data changes.
  final entry = ref.watch(nodeDexEntryProvider(nodeNum));
  final myNodeNum = ref.watch(myNodeNumProvider);
  final messages = ref.watch(messagesProvider);
  final storeAsync = ref.watch(nodeDexStoreProvider);

  // 1. Encounters from the NodeDex entry - grouped into sessions.
  if (entry != null) {
    events.addAll(_groupEncounters(entry.encounters));

    final l10n = safeL10n();

    // 2. First-seen milestone.
    events.add(
      MilestoneActivityEvent(
        timestamp: entry.firstSeen,
        kind: MilestoneKind.firstSeen,
        label: l10n.nodedexMilestoneFirstDiscovered,
      ),
    );

    // Encounter count milestones.
    for (final m in [10, 25, 50, 100, 250, 500, 1000]) {
      if (entry.encounterCount >= m && entry.encounters.length >= m) {
        final milestone = entry.encounters[m - 1];
        events.add(
          MilestoneActivityEvent(
            timestamp: milestone.timestamp,
            kind: MilestoneKind.encounterMilestone,
            label: l10n.nodedexMilestoneEncounterN(m),
          ),
        );
      }
    }
  }

  // 3. Messages to/from this node.
  for (final msg in messages) {
    // Skip tapback emoji reactions - they are metadata, not messages
    if (msg.isEmoji) continue;
    if (msg.from == nodeNum || msg.to == nodeNum) {
      events.add(
        MessageActivityEvent(
          timestamp: msg.timestamp,
          text: msg.text,
          outgoing: msg.from == myNodeNum,
          channel: msg.channel,
        ),
      );
    }
  }

  // 4. Presence transitions from SQLite.
  final store = storeAsync.asData?.value;
  if (store != null) {
    final rows = await store.loadPresenceTransitions(nodeNum: nodeNum);
    for (final row in rows) {
      final fromName = row[NodeDexTables.colPtFromState] as String;
      final toName = row[NodeDexTables.colPtToState] as String;
      final tsMs = row[NodeDexTables.colPtTsMs] as int;

      final from = PresenceConfidence.values.firstWhere(
        (e) => e.name == fromName,
        orElse: () => PresenceConfidence.unknown,
      );
      final to = PresenceConfidence.values.firstWhere(
        (e) => e.name == toName,
        orElse: () => PresenceConfidence.unknown,
      );

      events.add(
        PresenceChangeActivityEvent(
          timestamp: DateTime.fromMillisecondsSinceEpoch(tsMs),
          fromState: from,
          toState: to,
        ),
      );
    }

    // 6. Identity changes (pubkey rotations) from SQLite.
    final changes = await store.getIdentityChanges(nodeNum);
    for (final change in changes) {
      events.add(
        IdentityChangeActivityEvent(
          timestamp: change.timestamp,
          previousPubkey: change.previousPubkey,
          newPubkey: change.newPubkey,
        ),
      );
    }
  }

  // Sort descending by timestamp.
  events.sort();
  return events;
}

/// Aggregate statistics across all NodeDex entries.
///
/// Recomputed whenever entries change. Used for the stats header
/// on the main NodeDex screen and for explorer title derivation.
final nodeDexStatsProvider = Provider<NodeDexStats>((ref) {
  final entries = ref.watch(nodeDexProvider);
  if (entries.isEmpty) {
    return const NodeDexStats();
  }

  final allEntries = entries.values.toList();

  // Compute aggregate stats.
  double? longestDistance;
  int totalEncounters = 0;
  DateTime? oldest;
  DateTime? newest;
  int? bestSnr;
  int? bestRssi;
  final allRegionIds = <String>{};
  final traitCounts = <NodeTrait, int>{};
  final tagCounts = <NodeSocialTag, int>{};

  for (final entry in allEntries) {
    // Distance.
    if (entry.maxDistanceSeen != null) {
      if (longestDistance == null || entry.maxDistanceSeen! > longestDistance) {
        longestDistance = entry.maxDistanceSeen;
      }
    }

    // Encounters.
    totalEncounters += entry.encounterCount;

    // Date range.
    if (oldest == null || entry.firstSeen.isBefore(oldest)) {
      oldest = entry.firstSeen;
    }
    if (newest == null || entry.firstSeen.isAfter(newest)) {
      newest = entry.firstSeen;
    }

    // Best signals.
    if (entry.bestSnr != null) {
      if (bestSnr == null || entry.bestSnr! > bestSnr) {
        bestSnr = entry.bestSnr;
      }
    }
    if (entry.bestRssi != null) {
      if (bestRssi == null || entry.bestRssi! > bestRssi) {
        bestRssi = entry.bestRssi;
      }
    }

    // Regions.
    for (final region in entry.seenRegions) {
      allRegionIds.add(region.regionId);
    }

    // Traits (computed per node).
    final trait = ref.read(nodeDexTraitProvider(entry.nodeNum));
    traitCounts[trait.primary] = (traitCounts[trait.primary] ?? 0) + 1;

    // Social tags.
    if (entry.socialTag != null) {
      tagCounts[entry.socialTag!] = (tagCounts[entry.socialTag!] ?? 0) + 1;
    }
  }

  return NodeDexStats(
    totalNodes: allEntries.length,
    totalRegions: allRegionIds.length,
    longestDistance: longestDistance,
    totalEncounters: totalEncounters,
    oldestDiscovery: oldest,
    newestDiscovery: newest,
    traitDistribution: traitCounts,
    socialTagDistribution: tagCounts,
    bestSnrOverall: bestSnr,
    bestRssiOverall: bestRssi,
  );
});

/// Sorting options for the NodeDex entry list.
enum NodeDexSortOrder {
  /// Most recently seen first.
  lastSeen,

  /// Most recently discovered first.
  firstSeen,

  /// Most encounters first.
  encounters,

  /// Longest distance first.
  distance,

  /// Alphabetical by display name.
  name,
}

/// Filter options for the NodeDex entry list.
enum NodeDexFilter {
  /// Show all entries.
  all,

  /// Only entries with a social tag (any tag).
  tagged,

  /// Only entries classified as Contact.
  tagContact,

  /// Only entries classified as Trusted Node.
  tagTrustedNode,

  /// Only entries classified as Known Relay.
  tagKnownRelay,

  /// Only entries classified as Frequent Peer.
  tagFrequentPeer,

  /// Only recently discovered (last 24h).
  recent,

  /// Only entries with the Wanderer trait.
  wanderers,

  /// Only entries with the Beacon trait.
  beacons,

  /// Only entries with the Ghost trait.
  ghosts,

  /// Only entries with the Sentinel trait.
  sentinels,

  /// Only entries with the Relay trait.
  relays,
}

/// Notifier for the current sort order.
class NodeDexSortNotifier extends Notifier<NodeDexSortOrder> {
  @override
  NodeDexSortOrder build() => NodeDexSortOrder.lastSeen;

  void setOrder(NodeDexSortOrder order) => state = order;
}

final nodeDexSortProvider =
    NotifierProvider<NodeDexSortNotifier, NodeDexSortOrder>(
      NodeDexSortNotifier.new,
    );

/// Notifier for the current filter.
class NodeDexFilterNotifier extends Notifier<NodeDexFilter> {
  @override
  NodeDexFilter build() => NodeDexFilter.all;

  void setFilter(NodeDexFilter filter) => state = filter;
}

final nodeDexFilterProvider =
    NotifierProvider.autoDispose<NodeDexFilterNotifier, NodeDexFilter>(
      NodeDexFilterNotifier.new,
    );

/// Search query for the NodeDex list.
class NodeDexSearchNotifier extends Notifier<String> {
  @override
  String build() => '';

  void setQuery(String query) => state = query;
  void clear() => state = '';
}

final nodeDexSearchProvider =
    NotifierProvider.autoDispose<NodeDexSearchNotifier, String>(
      NodeDexSearchNotifier.new,
    );

/// Notifier for filtering NodeDex entries by observed radio preset.
///
/// State is a [Set<int>] of protobuf modem preset values. When empty,
/// no filtering is applied (all presets shown). When non-empty, only
/// nodes whose [lastObservedOnPreset] is in the set are shown.
///
/// This is an additional filter dimension that coexists with
/// [NodeDexFilter] and search, similar to how search coexists with
/// the main filter.
class NodeDexRadioPresetFilterNotifier extends Notifier<Set<int>> {
  @override
  Set<int> build() => const {};

  /// Toggle a preset value in/out of the filter set.
  void toggle(int presetValue) {
    if (state.contains(presetValue)) {
      state = Set<int>.from(state)..remove(presetValue);
    } else {
      state = Set<int>.from(state)..add(presetValue);
    }
  }

  /// Clear all preset filters (show all).
  void clear() => state = const {};

  /// Replace the entire filter set.
  void setPresets(Set<int> presets) => state = Set<int>.unmodifiable(presets);
}

final nodeDexRadioPresetFilterProvider =
    NotifierProvider.autoDispose<NodeDexRadioPresetFilterNotifier, Set<int>>(
      NodeDexRadioPresetFilterNotifier.new,
    );

/// Derives the set of distinct observed radio presets across all NodeDex
/// entries. Used to populate the radio preset filter UI with only presets
/// that have actually been observed.
final nodeDexObservedPresetsProvider = Provider<Set<int>>((ref) {
  final entries = ref.watch(nodeDexProvider);
  final presets = <int>{};
  for (final entry in entries.values) {
    if (entry.lastObservedOnPreset != null) {
      presets.add(entry.lastObservedOnPreset!);
    }
  }
  return presets;
});

/// Sorted and filtered list of NodeDex entries for the main screen.
///
/// Combines the entries from nodeDexProvider with the current sort order,
/// filter, and search query. Returns a list of (NodeDexEntry, MeshNode?)
/// pairs so the UI has access to both enriched and live data.
final nodeDexSortedEntriesProvider = Provider<List<(NodeDexEntry, MeshNode?)>>((
  ref,
) {
  final entries = ref.watch(nodeDexProvider);
  final nodes = ref.watch(nodesProvider);
  final sort = ref.watch(nodeDexSortProvider);
  final filter = ref.watch(nodeDexFilterProvider);
  final search = ref.watch(nodeDexSearchProvider).toLowerCase();
  final radioPresetFilter = ref.watch(nodeDexRadioPresetFilterProvider);

  if (entries.isEmpty) return [];

  // Build paired list.
  var paired = entries.values.map((entry) {
    final node = nodes[entry.nodeNum];
    return (entry, node);
  }).toList();

  // Apply filter.
  paired = _applyFilter(paired, filter, ref);

  // Apply radio preset filter (additional dimension).
  if (radioPresetFilter.isNotEmpty) {
    paired = paired.where((pair) {
      final (entry, _) = pair;
      return entry.lastObservedOnPreset != null &&
          radioPresetFilter.contains(entry.lastObservedOnPreset);
    }).toList();
  }

  // Apply search. NodeDex is a journal of encounters - entries persist after
  // the live node drops out of nodesProvider, so we must search the entry's
  // own stored names too. Searching only against the live MeshNode would
  // make any historical / out-of-range node unfindable.
  if (search.isNotEmpty) {
    paired = paired.where((pair) {
      final (entry, node) = pair;
      final liveName = node?.displayName.toLowerCase() ?? '';
      final lastKnown = entry.lastKnownName?.toLowerCase() ?? '';
      final nickname = entry.localNickname?.toLowerCase() ?? '';
      final hexId = entry.nodeNum.toRadixString(16).toLowerCase();
      final note = entry.userNote?.toLowerCase() ?? '';
      final tag = entry.socialTag?.name.toLowerCase() ?? '';
      return liveName.contains(search) ||
          lastKnown.contains(search) ||
          nickname.contains(search) ||
          hexId.contains(search) ||
          note.contains(search) ||
          tag.contains(search);
    }).toList();
  }

  // Apply sort.
  paired.sort((a, b) {
    final (entryA, nodeA) = a;
    final (entryB, nodeB) = b;

    return switch (sort) {
      // Sort by the canonical "last received any packet" timestamp
      // (live MeshNode.lastHeard), falling back to the encounter
      // tracker's lastSeen when the device no longer knows about the
      // node. Sorting purely on entry.lastSeen would have the album
      // disagree with the nodes-list bucketing, since the encounter
      // tracker only updates on presence-active transitions.
      NodeDexSortOrder.lastSeen =>
        (nodeB?.lastHeard ?? entryB.lastSeen).compareTo(
          nodeA?.lastHeard ?? entryA.lastSeen,
        ),
      NodeDexSortOrder.firstSeen => entryB.firstSeen.compareTo(
        entryA.firstSeen,
      ),
      NodeDexSortOrder.encounters => entryB.encounterCount.compareTo(
        entryA.encounterCount,
      ),
      NodeDexSortOrder.distance => _compareDistance(entryA, entryB),
      NodeDexSortOrder.name =>
        (entryA.localNickname ??
                nodeA?.displayName ??
                entryA.lastKnownName ??
                '')
            .compareTo(
              entryB.localNickname ??
                  nodeB?.displayName ??
                  entryB.lastKnownName ??
                  '',
            ),
    };
  });

  return paired;
});

/// Compare two entries by max distance (descending, nulls last).
int _compareDistance(NodeDexEntry a, NodeDexEntry b) {
  if (a.maxDistanceSeen == null && b.maxDistanceSeen == null) return 0;
  if (a.maxDistanceSeen == null) return 1;
  if (b.maxDistanceSeen == null) return -1;
  return b.maxDistanceSeen!.compareTo(a.maxDistanceSeen!);
}

/// Apply the current filter to the entry list.
List<(NodeDexEntry, MeshNode?)> _applyFilter(
  List<(NodeDexEntry, MeshNode?)> entries,
  NodeDexFilter filter,
  Ref ref,
) {
  if (filter == NodeDexFilter.all) return entries;

  return entries.where((pair) {
    final (entry, _) = pair;
    return switch (filter) {
      NodeDexFilter.all => true,
      NodeDexFilter.tagged => entry.socialTag != null,
      NodeDexFilter.tagContact => entry.socialTag == NodeSocialTag.contact,
      NodeDexFilter.tagTrustedNode =>
        entry.socialTag == NodeSocialTag.trustedNode,
      NodeDexFilter.tagKnownRelay =>
        entry.socialTag == NodeSocialTag.knownRelay,
      NodeDexFilter.tagFrequentPeer =>
        entry.socialTag == NodeSocialTag.frequentPeer,
      NodeDexFilter.recent => entry.isRecentlyDiscovered,
      NodeDexFilter.wanderers =>
        ref.read(nodeDexTraitProvider(entry.nodeNum)).primary ==
            NodeTrait.wanderer,
      NodeDexFilter.beacons =>
        ref.read(nodeDexTraitProvider(entry.nodeNum)).primary ==
            NodeTrait.beacon,
      NodeDexFilter.ghosts =>
        ref.read(nodeDexTraitProvider(entry.nodeNum)).primary ==
            NodeTrait.ghost,
      NodeDexFilter.sentinels =>
        ref.read(nodeDexTraitProvider(entry.nodeNum)).primary ==
            NodeTrait.sentinel,
      NodeDexFilter.relays =>
        ref.read(nodeDexTraitProvider(entry.nodeNum)).primary ==
            NodeTrait.relay,
    };
  }).toList();
}

// =============================================================================
// Constellation Provider
// =============================================================================

/// A node in the constellation graph.
class ConstellationNode {
  /// The node number.
  final int nodeNum;

  /// Display name for the node.
  final String displayName;

  /// The sigil data for visual rendering.
  final SigilData? sigil;

  /// The primary trait.
  final NodeTrait trait;

  /// Number of total connections (co-seen relationships).
  final int connectionCount;

  /// X position in the constellation (0.0 to 1.0, deterministic).
  final double x;

  /// Y position in the constellation (0.0 to 1.0, deterministic).
  final double y;

  const ConstellationNode({
    required this.nodeNum,
    required this.displayName,
    this.sigil,
    required this.trait,
    required this.connectionCount,
    required this.x,
    required this.y,
  });
}

/// An edge in the constellation graph.
class ConstellationEdge {
  /// Source node number.
  final int from;

  /// Target node number.
  final int to;

  /// Weight (co-seen count) - higher means stronger connection.
  final int weight;

  /// When this co-seen relationship was first recorded.
  final DateTime? firstSeen;

  /// When this co-seen relationship was most recently recorded.
  final DateTime? lastSeen;

  /// Number of messages exchanged while both nodes were co-seen.
  final int messageCount;

  const ConstellationEdge({
    required this.from,
    required this.to,
    required this.weight,
    this.firstSeen,
    this.lastSeen,
    this.messageCount = 0,
  });

  /// Duration of the relationship from first to last sighting.
  Duration? get relationshipAge {
    if (firstSeen == null || lastSeen == null) return null;
    return lastSeen!.difference(firstSeen!);
  }
}

/// The complete constellation graph data.
class ConstellationData {
  /// All nodes in the constellation.
  final List<ConstellationNode> nodes;

  /// All edges (connections) between nodes.
  final List<ConstellationEdge> edges;

  /// Maximum edge weight for normalization.
  final int maxWeight;

  /// Sorted edge weights for percentile lookups.
  final List<int> _sortedWeights;

  ConstellationData({
    this.nodes = const [],
    this.edges = const [],
    this.maxWeight = 1,
  }) : _sortedWeights = edges.map((e) => e.weight).toList()..sort();

  bool get isEmpty => nodes.isEmpty;
  int get nodeCount => nodes.length;
  int get edgeCount => edges.length;

  /// Returns the edge weight at the given percentile (0.0–1.0).
  ///
  /// For example, `weightAtPercentile(0.75)` returns the weight value
  /// below which 75% of edges fall. Used for edge density filtering.
  int weightAtPercentile(double percentile) {
    if (_sortedWeights.isEmpty) return 0;
    final index = (percentile * (_sortedWeights.length - 1)).round();
    return _sortedWeights[index.clamp(0, _sortedWeights.length - 1)];
  }

  /// Median edge weight - the natural threshold for "significant" edges.
  int get medianWeight => weightAtPercentile(0.5);
}

/// Provider for the constellation graph data.
///
/// Builds a force-directed layout where strongly-connected nodes cluster
/// together. The layout is deterministic - seeded from node number hashes
/// and then refined through force simulation. Edge weight statistics are
/// computed for UI-side density filtering.
final nodeDexConstellationProvider = Provider<ConstellationData>((ref) {
  final entries = ref.watch(nodeDexProvider);
  final nodes = ref.watch(nodesProvider);

  if (entries.isEmpty) {
    return ConstellationData();
  }

  final allEntries = entries.values.toList();

  // Build edges from co-seen relationships.
  final edgeSet = <String, ConstellationEdge>{};
  int maxWeight = 1;

  for (final entry in allEntries) {
    final historicalLinks = ref.read(
      nodeDexHistoricalCoSeenLinksProvider(entry.nodeNum),
    );
    for (final coSeen in historicalLinks) {
      final other = coSeen.otherNodeNum;
      final relationship = coSeen.relationship;
      final weight = relationship.count;

      // Only include edges where both nodes exist in the dex.
      if (!entries.containsKey(other)) continue;

      // Create a canonical edge key to avoid duplicates.
      final a = entry.nodeNum < other ? entry.nodeNum : other;
      final b = entry.nodeNum < other ? other : entry.nodeNum;
      final key = '${a}_$b';

      if (!edgeSet.containsKey(key) || edgeSet[key]!.weight < weight) {
        edgeSet[key] = ConstellationEdge(
          from: a,
          to: b,
          weight: weight,
          firstSeen: relationship.firstSeen,
          lastSeen: relationship.lastSeen,
          messageCount: relationship.messageCount,
        );
        if (weight > maxWeight) maxWeight = weight;
      }
    }
  }

  final edgeList = edgeSet.values.toList();

  // --- Force-directed layout ---
  //
  // 1. Seed positions deterministically from node number hashes.
  // 2. Run force simulation: repulsion between all nodes, attraction
  //    along edges (weighted by strength).
  // 3. Gravity pulls all nodes gently toward center to prevent outliers.
  // 4. Normalize final positions to [0.08, 0.92] with aspect-ratio awareness.
  //
  // Key design: strong repulsion + weak attraction + gravity produces
  // a well-spread organic constellation rather than a collapsed hairball.
  // The "ideal edge length" concept from Fruchterman-Reingold ensures
  // connected nodes are close but not on top of each other.

  final nodeCount = allEntries.length;
  final posX = List<double>.filled(nodeCount, 0);
  final posY = List<double>.filled(nodeCount, 0);
  final nodeNumToIndex = <int, int>{};

  // Compute degree (connection count) for each node to inform layout.
  final degree = List<int>.filled(nodeCount, 0);

  // Seed initial positions from hash - spread in a wider circle.
  for (int i = 0; i < nodeCount; i++) {
    final hash = _positionHash(allEntries[i].nodeNum);
    final angle = (hash & 0xFFFF) / 65535.0 * 2.0 * 3.14159265358979;
    // Start with a wider spread (0.2..0.5 radius from center).
    final radius = 0.20 + ((hash >> 16) & 0xFFFF) / 65535.0 * 0.30;
    posX[i] = 0.5 + radius * _fastCos(angle);
    posY[i] = 0.5 + radius * _fastSin(angle);
    nodeNumToIndex[allEntries[i].nodeNum] = i;
  }

  // Compute median weight for attraction weighting.
  final sortedWeights = edgeList.map((e) => e.weight).toList()..sort();
  final medianWeight = sortedWeights.isEmpty
      ? 1
      : sortedWeights[sortedWeights.length ~/ 2];

  // Build edge index for simulation. ALL edges participate in attraction,
  // but weak edges attract much less than strong ones.
  final attractionEdges = <(int, int, double)>[];
  for (final edge in edgeList) {
    final fromIdx = nodeNumToIndex[edge.from];
    final toIdx = nodeNumToIndex[edge.to];
    if (fromIdx == null || toIdx == null) continue;

    degree[fromIdx]++;
    degree[toIdx]++;

    // Normalize weight: weak edges get very little pull.
    // Strong edges (above median) get more, but still bounded.
    final rawWeight = edge.weight / maxWeight;
    // Sigmoid-like scaling: suppresses weak edges, boosts strong ones.
    final effectiveWeight = edge.weight >= medianWeight
        ? 0.3 + rawWeight * 0.7
        : rawWeight * 0.2;
    attractionEdges.add((fromIdx, toIdx, effectiveWeight));
  }

  // Fruchterman-Reingold inspired parameters.
  // The ideal edge length scales with the number of nodes so that
  // larger graphs naturally spread further.
  final area = 1.0; // Unit square.
  final idealLength = _sqrt(area / nodeCount) * 1.8;
  final idealLengthSq = idealLength * idealLength;

  // Force simulation parameters - tuned for spread, not collapse.
  const iterations = 350;
  // Strong repulsion prevents hairball formation.
  final repulsionStrength = idealLengthSq * 0.8;
  // Weak attraction keeps connected nodes loosely grouped.
  const attractionStrength = 0.015;
  // Gentle gravity prevents disconnected nodes from flying to infinity.
  const gravityStrength = 0.002;
  const gravityCenter = 0.5;
  // Temperature schedule (simulated annealing).
  final tempStart = idealLength * 0.5;
  const tempEnd = 0.001;

  for (int iter = 0; iter < iterations; iter++) {
    final t = iter / iterations;
    // Exponential cooling for smooth convergence.
    final temp = tempStart * _pow(tempEnd / tempStart, t);

    final forceX = List<double>.filled(nodeCount, 0);
    final forceY = List<double>.filled(nodeCount, 0);

    // 1) Repulsion: all pairs push apart (Coulomb's law).
    // O(n^2) but fine for hundreds of nodes on mobile.
    for (int i = 0; i < nodeCount; i++) {
      for (int j = i + 1; j < nodeCount; j++) {
        var dx = posX[i] - posX[j];
        var dy = posY[i] - posY[j];
        var distSq = dx * dx + dy * dy;
        if (distSq < 1e-8) {
          // Deterministic jitter to break exact overlaps.
          dx = ((_positionHash(i * 31 + j) & 0xFFFF) / 65535.0 - 0.5) * 0.01;
          dy = ((_positionHash(j * 31 + i) & 0xFFFF) / 65535.0 - 0.5) * 0.01;
          distSq = dx * dx + dy * dy;
        }
        final dist = _sqrt(distSq);
        // Repulsion force: F = k^2 / d (FR model).
        final force = repulsionStrength / (dist * distSq.clamp(0.001, 1e6));
        final fx = dx / dist * force;
        final fy = dy / dist * force;
        forceX[i] += fx;
        forceY[i] += fy;
        forceX[j] -= fx;
        forceY[j] -= fy;
      }
    }

    // 2) Attraction: edges pull endpoints together (Hooke's law).
    // Force is proportional to distance, weighted by edge strength.
    for (final (fromIdx, toIdx, weight) in attractionEdges) {
      final dx = posX[toIdx] - posX[fromIdx];
      final dy = posY[toIdx] - posY[fromIdx];
      final distSq = dx * dx + dy * dy;
      if (distSq < 1e-8) continue;
      final dist = _sqrt(distSq);

      // Attraction force: F = d^2 / k (FR model), scaled by weight.
      // High-degree nodes have weaker per-edge attraction to prevent
      // them from collapsing all their neighbors onto themselves.
      final degreeScale =
          1.0 / (1.0 + 0.15 * (degree[fromIdx] + degree[toIdx]));
      final force =
          dist * dist / idealLength * attractionStrength * weight * degreeScale;
      final fx = dx / dist * force;
      final fy = dy / dist * force;
      forceX[fromIdx] += fx;
      forceY[fromIdx] += fy;
      forceX[toIdx] -= fx;
      forceY[toIdx] -= fy;
    }

    // 3) Gravity: gentle pull toward center prevents drift.
    for (int i = 0; i < nodeCount; i++) {
      final dx = gravityCenter - posX[i];
      final dy = gravityCenter - posY[i];
      forceX[i] += dx * gravityStrength;
      forceY[i] += dy * gravityStrength;
    }

    // 4) Apply forces, clamped by temperature.
    for (int i = 0; i < nodeCount; i++) {
      final fx = forceX[i];
      final fy = forceY[i];
      final forceMag = _sqrt(fx * fx + fy * fy);
      if (forceMag < 1e-8) continue;

      // Clamp displacement by temperature.
      final scale = (forceMag < temp) ? 1.0 : temp / forceMag;
      posX[i] += fx * scale;
      posY[i] += fy * scale;
    }
  }

  // Normalize positions to [0.08, 0.92] with aspect-ratio preservation.
  // Use independent X and Y ranges to fill the available space better,
  // while maintaining the relative shape of the layout.
  double minX = double.infinity, maxXPos = double.negativeInfinity;
  double minY = double.infinity, maxYPos = double.negativeInfinity;
  for (int i = 0; i < nodeCount; i++) {
    if (posX[i] < minX) minX = posX[i];
    if (posX[i] > maxXPos) maxXPos = posX[i];
    if (posY[i] < minY) minY = posY[i];
    if (posY[i] > maxYPos) maxYPos = posY[i];
  }
  final rangeX = maxXPos - minX;
  final rangeY = maxYPos - minY;
  // Use the larger range to preserve aspect ratio, but ensure both
  // axes use at least 70% of available space for better spread.
  final maxRange = rangeX > rangeY ? rangeX : rangeY;
  final effectiveRangeX = maxRange > 1e-6
      ? rangeX.clamp(maxRange * 0.7, maxRange)
      : 1.0;
  final effectiveRangeY = maxRange > 1e-6
      ? rangeY.clamp(maxRange * 0.7, maxRange)
      : 1.0;

  if (maxRange > 1e-6) {
    final cxLayout = (minX + maxXPos) / 2.0;
    final cyLayout = (minY + maxYPos) / 2.0;
    const spread = 0.82; // Use 82% of the [0,1] space.
    for (int i = 0; i < nodeCount; i++) {
      posX[i] = 0.5 + (posX[i] - cxLayout) / effectiveRangeX * spread;
      posY[i] = 0.5 + (posY[i] - cyLayout) / effectiveRangeY * spread;
      posX[i] = posX[i].clamp(0.08, 0.92);
      posY[i] = posY[i].clamp(0.08, 0.92);
    }
  }

  // Build constellation nodes.
  final constellationNodes = <ConstellationNode>[];
  for (int i = 0; i < nodeCount; i++) {
    final entry = allEntries[i];
    final node = nodes[entry.nodeNum];
    final trait = ref.read(nodeDexTraitProvider(entry.nodeNum));

    constellationNodes.add(
      ConstellationNode(
        nodeNum: entry.nodeNum,
        displayName:
            entry.localNickname ??
            node?.displayName ??
            entry.lastKnownName ??
            NodeDisplayNameResolver.defaultName(entry.nodeNum),
        sigil: entry.sigil,
        trait: trait.primary,
        connectionCount: entry.historicalCoSeenCount,
        x: posX[i],
        y: posY[i],
      ),
    );
  }

  // Sort by connection count ascending so high-degree nodes render on top.
  constellationNodes.sort(
    (a, b) => a.connectionCount.compareTo(b.connectionCount),
  );

  return ConstellationData(
    nodes: constellationNodes,
    edges: edgeList,
    maxWeight: maxWeight,
  );
});

/// Hash function for deterministic constellation positioning.
int _positionHash(int nodeNum) {
  int h = nodeNum & 0xFFFFFFFF;
  h ^= h >> 16;
  h = (h * 0x45d9f3b) & 0xFFFFFFFF;
  h ^= h >> 16;
  h = (h * 0x45d9f3b) & 0xFFFFFFFF;
  h ^= h >> 16;
  return h;
}

/// Fast sine approximation for constellation layout.
double _fastSin(double x) {
  const pi = 3.14159265358979;
  const twoPi = pi * 2.0;
  x = x % twoPi;
  if (x > pi) x -= twoPi;
  if (x < -pi) x += twoPi;
  final num = 16.0 * x * (pi - x);
  final den = 5.0 * pi * pi - 4.0 * x * (pi - x);
  if (den.abs() < 1e-10) return 0.0;
  return num / den;
}

/// Fast cosine approximation for constellation layout.
double _fastCos(double x) {
  return _fastSin(x + 3.14159265358979 / 2.0);
}

/// Fast square root (dart:math is fine but this avoids the import).
double _sqrt(double x) {
  if (x <= 0) return 0;
  double guess = x / 2;
  for (int i = 0; i < 8; i++) {
    guess = (guess + x / guess) / 2;
  }
  return guess;
}

/// Fast power approximation for exponential temperature cooling.
/// Uses exp(exponent * ln(base)) via a simple Taylor-ish approach.
double _pow(double base, double exponent) {
  if (base <= 0) return 0;
  if (exponent == 0) return 1;
  if (exponent == 1) return base;
  // Use dart:math for correctness - this is called once per iteration,
  // not per-node, so performance is not critical.
  // ln(base) * exponent, then exp().
  // Approximation: repeated squaring for integer-ish exponents,
  // but for fractional exponents we need the real thing.
  // Since we avoid importing dart:math in this file, use a series
  // approximation of exp(y * ln(x)).
  double lnBase = _ln(base);
  double y = lnBase * exponent;
  return _exp(y);
}

/// Natural logarithm approximation using the series expansion.
/// Accurate enough for layout temperature scheduling.
double _ln(double x) {
  if (x <= 0) return -1e10;
  // Reduce x to [0.5, 2) range, then use series.
  int k = 0;
  double v = x;
  while (v > 2.0) {
    v /= 2.718281828459045;
    k++;
  }
  while (v < 0.5) {
    v *= 2.718281828459045;
    k--;
  }
  // Now v is near 1. Use ln(1+u) series where u = v - 1.
  final u = v - 1.0;
  double sum = 0;
  double term = u;
  for (int n = 1; n <= 20; n++) {
    sum += term / n;
    term *= -u;
  }
  return sum + k;
}

/// Exponential function approximation using Taylor series.
double _exp(double x) {
  // Clamp to avoid overflow.
  if (x > 20) return 4.85165195e8;
  if (x < -20) return 0;
  double sum = 1.0;
  double term = 1.0;
  for (int n = 1; n <= 25; n++) {
    term *= x / n;
    sum += term;
  }
  return sum;
}
