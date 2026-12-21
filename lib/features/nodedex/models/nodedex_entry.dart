// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

// NodeDex Entry - the core data model for the mesh field journal.
//
// Each discovered Meshtastic node gets a NodeDexEntry that tracks
// discovery history, encounter statistics, social tags, and the
// data needed to derive procedural identity (sigils and traits).
//
// This model is independent of MeshNode - it reads from node data
// but persists its own enrichment layer.

import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui';

import 'package:socialmesh/core/theme.dart';
import 'package:socialmesh/features/nodedex/models/observation_source.dart';
import 'package:socialmesh/l10n/app_localizations.dart';
import 'package:socialmesh/services/protocol/sip/sip_types.dart';
import 'package:socialmesh/utils/text_sanitizer.dart';

/// Social classification a user can assign to a node.
///
/// These are user-driven labels that add meaning to discovered nodes.
/// A node can have at most one social tag.
enum NodeSocialTag {
  /// A known person - someone the user communicates with.
  contact,

  /// A trusted infrastructure node - verified relay or gateway.
  trustedNode,

  /// A known relay - a node that forwards traffic reliably.
  knownRelay,

  /// A frequent peer - regularly co-seen on the mesh.
  frequentPeer;

  String displayLabel(AppLocalizations l10n) {
    return switch (this) {
      NodeSocialTag.contact => l10n.nodedexTagContact,
      NodeSocialTag.trustedNode => l10n.nodedexTagTrustedNode,
      NodeSocialTag.knownRelay => l10n.nodedexTagKnownRelay,
      NodeSocialTag.frequentPeer => l10n.nodedexTagFrequentPeer,
    };
  }

  String get icon {
    return switch (this) {
      NodeSocialTag.contact => '\u{1F4AC}', // lint-allow: hardcoded-string
      NodeSocialTag.trustedNode => '\u{1F6E1}', // lint-allow: hardcoded-string
      NodeSocialTag.knownRelay => '\u{1F4E1}', // lint-allow: hardcoded-string
      NodeSocialTag.frequentPeer => '\u{1F91D}', // lint-allow: hardcoded-string
    };
  }
}

/// Passive personality trait inferred from telemetry and behavior.
///
/// Traits are never user-editable. They are always derived from
/// real metrics: encounter patterns, position history, uptime,
/// role, and activity frequency.
enum NodeTrait {
  /// Seen across multiple regions or positions - a mobile node.
  wanderer,

  /// Always active, high uptime, frequently heard.
  beacon,

  /// Rarely seen, low encounter count relative to age.
  ghost,

  /// Fixed position, long-lived, stable presence.
  sentinel,

  /// High throughput role (ROUTER, ROUTER_CLIENT), forwarding traffic.
  relay,

  /// High message volume relative to encounters - carries data.
  courier,

  /// Persistent fixed infrastructure with high co-seen connectivity.
  anchor,

  /// Intermittent presence with irregular timing - appears and fades.
  drifter,

  /// Recently discovered, not enough data to classify.
  unknown;

  String displayLabel(AppLocalizations l10n) {
    return switch (this) {
      NodeTrait.wanderer => l10n.nodedexTraitWanderer,
      NodeTrait.beacon => l10n.nodedexTraitBeacon,
      NodeTrait.ghost => l10n.nodedexTraitGhost,
      NodeTrait.sentinel => l10n.nodedexTraitSentinel,
      NodeTrait.relay => l10n.nodedexTraitRelay,
      NodeTrait.courier => l10n.nodedexTraitCourier,
      NodeTrait.anchor => l10n.nodedexTraitAnchor,
      NodeTrait.drifter => l10n.nodedexTraitDrifter,
      NodeTrait.unknown => l10n.nodedexTraitUnknown,
    };
  }

  String description(AppLocalizations l10n) {
    return switch (this) {
      NodeTrait.wanderer => l10n.nodedexTraitWandererDescription,
      NodeTrait.beacon => l10n.nodedexTraitBeaconDescription,
      NodeTrait.ghost => l10n.nodedexTraitGhostDescription,
      NodeTrait.sentinel => l10n.nodedexTraitSentinelDescription,
      NodeTrait.relay => l10n.nodedexTraitRelayDescription,
      NodeTrait.courier => l10n.nodedexTraitCourierDescription,
      NodeTrait.anchor => l10n.nodedexTraitAnchorDescription,
      NodeTrait.drifter => l10n.nodedexTraitDrifterDescription,
      NodeTrait.unknown => l10n.nodedexTraitUnknownDescription,
    };
  }

  /// Accent color associated with this trait for UI rendering.
  Color get color {
    return switch (this) {
      NodeTrait.wanderer => AccentColors.sky,
      NodeTrait.beacon => AppTheme.warningYellow,
      NodeTrait.ghost => AppTheme.primaryPurple,
      NodeTrait.sentinel => AccentColors.emerald,
      NodeTrait.relay => AccentColors.orange,
      NodeTrait.courier => AccentColors.cyan,
      NodeTrait.anchor => AccentColors.indigo,
      NodeTrait.drifter => AccentColors.pink,
      NodeTrait.unknown => AppTheme.textTertiary,
    };
  }
}

/// A single encounter record - one observation of a node at a point in time.
///
/// Encounter records are kept in a rolling window (most recent N entries)
/// to avoid unbounded storage growth while preserving useful history.
class EncounterRecord {
  /// When this encounter was recorded.
  final DateTime timestamp;

  /// Distance in meters at time of encounter, if available.
  final double? distanceMeters;

  /// Signal-to-noise ratio at time of encounter.
  final int? snr;

  /// Received signal strength indicator at time of encounter.
  final int? rssi;

  /// Latitude at time of encounter, if position was available.
  final double? latitude;

  /// Longitude at time of encounter, if position was available.
  final double? longitude;

  /// The modem preset (protobuf int value) of the local radio when this
  /// encounter was recorded. Null if the preset was unknown at the time.
  /// This is the *local* radio's preset, not the remote node's.
  final int? observedOnPreset;

  /// The frequency offset (Hz) of the local radio when this encounter
  /// was recorded. Null if unknown. Only stored when non-zero.
  final double? frequencyOffset;

  const EncounterRecord({
    required this.timestamp,
    this.distanceMeters,
    this.snr,
    this.rssi,
    this.latitude,
    this.longitude,
    this.observedOnPreset,
    this.frequencyOffset,
  });

  Map<String, dynamic> toJson() {
    return {
      'ts': timestamp.millisecondsSinceEpoch,
      if (distanceMeters != null) 'd': distanceMeters,
      if (snr != null) 's': snr,
      if (rssi != null) 'r': rssi,
      if (latitude != null) 'lat': latitude,
      if (longitude != null) 'lon': longitude,
      if (observedOnPreset != null) 'op': observedOnPreset,
      if (frequencyOffset != null) 'fo': frequencyOffset,
    };
  }

  factory EncounterRecord.fromJson(Map<String, dynamic> json) {
    return EncounterRecord(
      timestamp: DateTime.fromMillisecondsSinceEpoch(json['ts'] as int),
      distanceMeters: (json['d'] as num?)?.toDouble(),
      snr: json['s'] as int?,
      rssi: json['r'] as int?,
      latitude: (json['lat'] as num?)?.toDouble(),
      longitude: (json['lon'] as num?)?.toDouble(),
      observedOnPreset: json['op'] as int?,
      frequencyOffset: (json['fo'] as num?)?.toDouble(),
    );
  }

  EncounterRecord copyWith({
    DateTime? timestamp,
    double? distanceMeters,
    int? snr,
    int? rssi,
    double? latitude,
    double? longitude,
    int? observedOnPreset,
    bool clearObservedOnPreset = false,
    double? frequencyOffset,
    bool clearFrequencyOffset = false,
  }) {
    return EncounterRecord(
      timestamp: timestamp ?? this.timestamp,
      distanceMeters: distanceMeters ?? this.distanceMeters,
      snr: snr ?? this.snr,
      rssi: rssi ?? this.rssi,
      latitude: latitude ?? this.latitude,
      longitude: longitude ?? this.longitude,
      observedOnPreset: clearObservedOnPreset
          ? null
          : (observedOnPreset ?? this.observedOnPreset),
      frequencyOffset: clearFrequencyOffset
          ? null
          : (frequencyOffset ?? this.frequencyOffset),
    );
  }
}

/// Deterministic sigil data derived from a node's identity.
///
/// The sigil is a geometric visual identity generated from the node's
/// numeric ID. It never changes for a given node - the same nodeNum
/// always produces the same sigil.
class SigilData {
  /// Number of vertices in the outer polygon (3-8).
  final int vertices;

  /// Rotation offset in radians for the outer polygon.
  final double rotation;

  /// Number of inner rings (0-3).
  final int innerRings;

  /// Whether to draw connecting lines from center to vertices.
  final bool drawRadials;

  /// Whether to draw a dot at the center.
  final bool centerDot;

  /// Symmetry fold count for inner pattern (2-6).
  final int symmetryFold;

  /// Primary color for the sigil.
  final Color primaryColor;

  /// Secondary color for accents and inner elements.
  final Color secondaryColor;

  /// Tertiary color for subtle details.
  final Color tertiaryColor;

  const SigilData({
    required this.vertices,
    required this.rotation,
    required this.innerRings,
    required this.drawRadials,
    required this.centerDot,
    required this.symmetryFold,
    required this.primaryColor,
    required this.secondaryColor,
    required this.tertiaryColor,
  });

  Map<String, dynamic> toJson() {
    return {
      'v': vertices,
      'r': rotation,
      'ir': innerRings,
      'dr': drawRadials,
      'cd': centerDot,
      'sf': symmetryFold,
      'pc': primaryColor.value,
      'sc': secondaryColor.value,
      'tc': tertiaryColor.value,
    };
  }

  factory SigilData.fromJson(Map<String, dynamic> json) {
    return SigilData(
      vertices: json['v'] as int,
      rotation: (json['r'] as num).toDouble(),
      innerRings: json['ir'] as int,
      drawRadials: json['dr'] as bool,
      centerDot: json['cd'] as bool,
      symmetryFold: json['sf'] as int,
      primaryColor: Color(json['pc'] as int),
      secondaryColor: Color(json['sc'] as int),
      tertiaryColor: Color(json['tc'] as int),
    );
  }
}

/// A coarse-grid region (~1°x1°) attached to a node, either as the
/// remote node's broadcast position (entry.seenRegions) or as the
/// local radio's position at the time the remote node was observed
/// (entry.observedFromRegions). Same shape for both - the meaning
/// is determined by which list the value lives in.
class SeenRegion {
  /// Region identifier - either a geohash prefix or LoRa region code.
  final String regionId;

  /// Human-readable region label.
  final String label;

  /// First time this node was seen in this region.
  final DateTime firstSeen;

  /// Last time this node was seen in this region.
  final DateTime lastSeen;

  /// Number of encounters in this region.
  final int encounterCount;

  const SeenRegion({
    required this.regionId,
    required this.label,
    required this.firstSeen,
    required this.lastSeen,
    required this.encounterCount,
  });

  SeenRegion copyWith({DateTime? lastSeen, int? encounterCount}) {
    return SeenRegion(
      regionId: regionId,
      label: label,
      firstSeen: firstSeen,
      lastSeen: lastSeen ?? this.lastSeen,
      encounterCount: encounterCount ?? this.encounterCount,
    );
  }

  /// Merge two records for the same region, keeping the broadest time
  /// span and the highest encounter count.
  SeenRegion merge(SeenRegion other) {
    assert(regionId == other.regionId, 'Cannot merge different regions');
    return SeenRegion(
      regionId: regionId,
      label: label.isNotEmpty ? label : other.label,
      firstSeen: firstSeen.isBefore(other.firstSeen)
          ? firstSeen
          : other.firstSeen,
      lastSeen: lastSeen.isAfter(other.lastSeen) ? lastSeen : other.lastSeen,
      encounterCount: encounterCount > other.encounterCount
          ? encounterCount
          : other.encounterCount,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': regionId,
      'l': label,
      'fs': firstSeen.millisecondsSinceEpoch,
      'ls': lastSeen.millisecondsSinceEpoch,
      'ec': encounterCount,
    };
  }

  factory SeenRegion.fromJson(Map<String, dynamic> json) {
    return SeenRegion(
      regionId: json['id'] as String,
      label: json['l'] as String,
      firstSeen: DateTime.fromMillisecondsSinceEpoch(json['fs'] as int),
      lastSeen: DateTime.fromMillisecondsSinceEpoch(json['ls'] as int),
      encounterCount: json['ec'] as int,
    );
  }
}

/// Explorer prestige title derived from real discovery data.
///
/// Titles are earned through actual mesh exploration - node count,
/// region diversity, distance records, and encounter breadth.
/// No grinding, no gamification. Just recognition of real activity.
enum ExplorerTitle {
  /// Fewer than 5 nodes discovered.
  newcomer,

  /// 5-19 nodes discovered.
  observer,

  /// 20-49 nodes discovered.
  explorer,

  /// 50-99 nodes discovered.
  cartographer,

  /// 100-199 nodes discovered.
  signalHunter,

  /// 200+ nodes discovered.
  meshVeteran,

  /// 200+ nodes AND 5+ regions.
  meshCartographer,

  /// Has the longest distance record above 10km.
  longRangeRecordHolder;

  String displayLabel(AppLocalizations l10n) {
    return switch (this) {
      ExplorerTitle.newcomer => l10n.explorerTitleNewcomer,
      ExplorerTitle.observer => l10n.explorerTitleObserver,
      ExplorerTitle.explorer => l10n.explorerTitleExplorer,
      ExplorerTitle.cartographer => l10n.explorerTitleCartographer,
      ExplorerTitle.signalHunter => l10n.explorerTitleSignalHunter,
      ExplorerTitle.meshVeteran => l10n.explorerTitleMeshVeteran,
      ExplorerTitle.meshCartographer => l10n.explorerTitleMeshCartographer,
      ExplorerTitle.longRangeRecordHolder =>
        l10n.explorerTitleLongRangeRecordHolder,
    };
  }

  String description(AppLocalizations l10n) {
    return switch (this) {
      ExplorerTitle.newcomer => l10n.explorerTitleNewcomerDescription,
      ExplorerTitle.observer => l10n.explorerTitleObserverDescription,
      ExplorerTitle.explorer => l10n.explorerTitleExplorerDescription,
      ExplorerTitle.cartographer => l10n.explorerTitleCartographerDescription,
      ExplorerTitle.signalHunter => l10n.explorerTitleSignalHunterDescription,
      ExplorerTitle.meshVeteran => l10n.explorerTitleMeshVeteranDescription,
      ExplorerTitle.meshCartographer =>
        l10n.explorerTitleMeshCartographerDescription,
      ExplorerTitle.longRangeRecordHolder =>
        l10n.explorerTitleLongRangeRecordHolderDescription,
    };
  }
}

// =============================================================================
// Co-Seen Relationship
// =============================================================================

/// A relationship record between two co-seen nodes.
///
/// Two nodes are "co-seen" when they appear in the same session.
/// This rich relationship model tracks the full history of the
/// co-occurrence - when it started, when it was last observed,
/// how many times they have been seen together, and how many
/// messages were exchanged while both were present.
///
/// Schema v2 replaces the legacy v1 format where coSeenNodes was
/// a simple `Map<int, int>` (nodeNum -> count). The fromJson
/// factory handles both formats transparently for migration.
class CoSeenRelationship {
  /// Number of times these two nodes have been co-seen.
  final int count;

  /// When this co-seen relationship was first recorded.
  final DateTime firstSeen;

  /// When this co-seen relationship was most recently recorded.
  final DateTime lastSeen;

  /// Number of messages exchanged while both nodes were co-seen.
  final int messageCount;

  const CoSeenRelationship({
    required this.count,
    required this.firstSeen,
    required this.lastSeen,
    this.messageCount = 0,
  });

  /// Create a new relationship from a first co-sighting.
  factory CoSeenRelationship.initial({DateTime? timestamp}) {
    final now = timestamp ?? DateTime.now();
    return CoSeenRelationship(count: 1, firstSeen: now, lastSeen: now);
  }

  /// Record another co-sighting, incrementing count and updating lastSeen.
  CoSeenRelationship recordSighting({DateTime? timestamp}) {
    final now = timestamp ?? DateTime.now();
    return CoSeenRelationship(
      count: count + 1,
      firstSeen: firstSeen,
      lastSeen: now,
      messageCount: messageCount,
    );
  }

  /// Increment the message count for this relationship.
  CoSeenRelationship incrementMessages({int by = 1}) {
    return CoSeenRelationship(
      count: count,
      firstSeen: firstSeen,
      lastSeen: lastSeen,
      messageCount: messageCount + by,
    );
  }

  /// Duration of the relationship from first to last sighting.
  Duration get relationshipAge => lastSeen.difference(firstSeen);

  /// Time since the last co-sighting.
  Duration get timeSinceLastSeen => DateTime.now().difference(lastSeen);

  CoSeenRelationship copyWith({
    int? count,
    DateTime? firstSeen,
    DateTime? lastSeen,
    int? messageCount,
  }) {
    return CoSeenRelationship(
      count: count ?? this.count,
      firstSeen: firstSeen ?? this.firstSeen,
      lastSeen: lastSeen ?? this.lastSeen,
      messageCount: messageCount ?? this.messageCount,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'c': count,
      'fs': firstSeen.millisecondsSinceEpoch,
      'ls': lastSeen.millisecondsSinceEpoch,
      if (messageCount > 0) 'mc': messageCount,
    };
  }

  /// Deserialize from JSON, supporting both v2 (object) and v1 (int) formats.
  ///
  /// V2 format: `{"c": 5, "fs": 1700000000000, "ls": 1700100000000, "mc": 2}`
  /// V1 legacy format: just an `int` count value (migrated transparently).
  ///
  /// When migrating from v1, [fallbackFirstSeen] is used as the firstSeen
  /// and lastSeen timestamps since the legacy format did not track them.
  factory CoSeenRelationship.fromJson(
    dynamic json, {
    DateTime? fallbackFirstSeen,
  }) {
    if (json is int) {
      // Legacy v1 migration: plain count integer.
      final fallback = fallbackFirstSeen ?? DateTime.now();
      return CoSeenRelationship(
        count: json,
        firstSeen: fallback,
        lastSeen: fallback,
      );
    }

    final map = json as Map<String, dynamic>;
    return CoSeenRelationship(
      count: map['c'] as int? ?? 1,
      firstSeen: map['fs'] != null
          ? DateTime.fromMillisecondsSinceEpoch(map['fs'] as int)
          : (fallbackFirstSeen ?? DateTime.now()),
      lastSeen: map['ls'] != null
          ? DateTime.fromMillisecondsSinceEpoch(map['ls'] as int)
          : (fallbackFirstSeen ?? DateTime.now()),
      messageCount: map['mc'] as int? ?? 0,
    );
  }

  /// Merge two relationship records, keeping the broadest time span
  /// and the highest counts.
  CoSeenRelationship merge(CoSeenRelationship other) {
    return CoSeenRelationship(
      count: count > other.count ? count : other.count,
      firstSeen: firstSeen.isBefore(other.firstSeen)
          ? firstSeen
          : other.firstSeen,
      lastSeen: lastSeen.isAfter(other.lastSeen) ? lastSeen : other.lastSeen,
      messageCount: messageCount > other.messageCount
          ? messageCount
          : other.messageCount,
    );
  }

  @override
  String toString() =>
      'CoSeenRelationship(count: $count, '
      'first: $firstSeen, last: $lastSeen, ' // lint-allow: hardcoded-string
      'messages: $messageCount)'; // lint-allow: hardcoded-string
}

// =============================================================================
// NodeDex Entry
// =============================================================================

/// The core NodeDex entry for a single discovered node.
///
/// This is the enrichment layer that sits on top of MeshNode data.
/// It tracks discovery history, encounter statistics, user-assigned
/// social tags, and derived data for procedural identity.
class NodeDexEntry {
  /// Meshtastic node number - primary key, matches MeshNode.nodeNum.
  final int nodeNum;

  /// When this node was first discovered by the user.
  final DateTime firstSeen;

  /// When this node was most recently seen.
  final DateTime lastSeen;

  /// Total number of distinct encounter sessions.
  ///
  /// An encounter is counted when a node appears after being absent
  /// for at least the encounter cooldown period (default: 5 minutes).
  final int encounterCount;

  /// Maximum distance (meters) at which this node has been observed.
  final double? maxDistanceSeen;

  /// Best SNR ever recorded for this node.
  final int? bestSnr;

  /// Best RSSI ever recorded for this node.
  final int? bestRssi;

  /// Number of messages exchanged with this node.
  final int messageCount;

  /// User-assigned social classification.
  final NodeSocialTag? socialTag;

  /// Timestamp (ms since epoch) when socialTag was last modified.
  ///
  /// Used for last-write-wins conflict resolution during Cloud Sync.
  /// When null, the field is treated as "never explicitly set" and
  /// loses to any timestamped value during merge.
  final int? socialTagUpdatedAtMs;

  /// User-written note about this node (optional, max 280 chars).
  final String? userNote;

  /// Timestamp (ms since epoch) when userNote was last modified.
  ///
  /// Used for last-write-wins conflict resolution during Cloud Sync.
  /// When null, the field is treated as "never explicitly set" and
  /// loses to any timestamped value during merge.
  final int? userNoteUpdatedAtMs;

  /// Rolling window of recent encounters (most recent 50).
  final List<EncounterRecord> encounters;

  /// Regions where this node has been observed broadcasting its own
  /// position (derived from the remote MeshNode's lat/lon when present).
  final List<SeenRegion> seenRegions;

  /// Regions where the local radio was when this node was encountered
  /// (derived from the user's own MeshNode position at encounter time).
  /// Empty when the local radio never had GPS during encounters with
  /// this node.
  final List<SeenRegion> observedFromRegions;

  /// Co-seen node relationships: nodeNum -> CoSeenRelationship.
  ///
  /// Two nodes are "co-seen" when they appear in the same session.
  /// This powers the constellation visualization. Each relationship
  /// tracks count, firstSeen, lastSeen, and messageCount.
  final Map<int, CoSeenRelationship> coSeenNodes;

  /// Cached sigil data for this node's procedural identity.
  final SigilData? sigil;

  /// Last known display name for this node, cached from MeshNode.displayName.
  ///
  /// Persisted so that NodeDex can show meaningful names even when the node
  /// is no longer in the live nodesProvider (e.g. after reconnecting to a
  /// different device). Updated whenever the node is seen with a non-null
  /// longName or shortName.
  final String? lastKnownName;

  /// Last known hardware model string (e.g. "HELTEC_V3"), cached from
  /// MeshNode.hardwareModel so cards display device info even when the
  /// node is offline. Updated on every encounter.
  final String? lastKnownHardware;

  /// Last known node role string (e.g. "ROUTER"), cached from
  /// MeshNode.role. Updated on every encounter.
  final String? lastKnownRole;

  /// Last known firmware version string, cached from
  /// MeshNode.firmwareVersion. Updated on every encounter.
  final String? lastKnownFirmware;

  /// User-assigned local nickname that overrides all other name resolution
  /// sources (live mesh, cached name, hex fallback). Persisted in SQLite
  /// and synced via Cloud Sync with last-write-wins semantics.
  final String? localNickname;

  /// Epoch-ms timestamp of the last localNickname edit.
  /// Used for last-write-wins conflict resolution during Cloud Sync.
  final int? localNicknameUpdatedAtMs;

  /// Whether this peer runs SIP (SocialMesh Interop Profile).
  ///
  /// Set to true when a verified SIP beacon or identity claim is received.
  /// Null means SIP status is unknown (pre-SIP node).
  final bool? sipCapable;

  /// Ed25519 public key (32 bytes) from the peer's SIP identity claim.
  ///
  /// Used to derive the persona_id and for signature verification.
  /// Null for non-SIP or unverified peers.
  final Uint8List? sipPubkey;

  /// Persona ID (16 bytes) derived from the peer's public key.
  ///
  /// Used to generate a deterministic sigil that is stable across
  /// different node IDs if the same key is used. Null for non-SIP peers.
  final Uint8List? sipPersonaId;

  /// Current SIP identity verification state.
  ///
  /// Tracks TOFU trust progression: unverified -> verifiedTofu -> pinned,
  /// with changedKey and stale as error/expiry states.
  final SipIdentityState? sipIdentityState;

  /// Display name advertised via the SIP identity claim.
  ///
  /// This is the peer's self-reported name from the SIP protocol,
  /// independent of the Meshtastic long/short name. Null for non-SIP peers.
  final String? sipDisplayName;

  /// Comma-separated list of MRRP service IDs advertised by this peer.
  ///
  /// Populated when a SERVICE_ADVERT frame is received from the peer.
  /// Each value is a decimal service ID (e.g. "1,2,3").
  /// Null for non-MRRP or pre-MRRP peers.
  final String? mrrpServiceIds;

  /// The modem preset (protobuf int value) of the local radio when this
  /// node was last observed. Updated on each encounter where the preset
  /// is known. Null for legacy entries or when preset was unavailable.
  ///
  /// **Semantic note**: This is the preset of *our* radio, not the remote
  /// node's own preset. We cannot determine a remote node's modem preset
  /// from received packets. Named `lastObservedOnPreset` to be explicit
  /// about this provenance.
  final int? lastObservedOnPreset;

  /// The frequency offset (Hz) of the local radio when this node was
  /// last observed. Updated on each encounter where the offset is
  /// known and non-zero. Null for legacy entries or zero offset.
  ///
  /// **Semantic note**: Like lastObservedOnPreset, this is *our* radio's
  /// setting, not the remote node's.
  final double? lastObservedFrequencyOffset;

  /// Classification of how the latest observation reached this device.
  /// Stamped at ingest from `MeshPacket.via_mqtt` + `MeshNode.hopsAway`.
  /// Null for legacy entries; the radio compatibility helper falls back
  /// to live MeshNode metadata when this is null.
  final ObservationSource? lastObservationSource;

  /// Hop count of the latest observation. 0 = direct, >0 = relayed.
  /// Sourced from `NodeInfo.hopsAway`. Null for legacy entries; the
  /// radio compatibility helper falls back to the live MeshNode value
  /// when this is null.
  final int? lastHopsAway;

  /// First time this app connected to this nodeNum as the local radio.
  ///
  /// **Connection-identity semantics**, not mesh-observation. Stamped from
  /// `myNodeNumProvider` emissions only - never from `_handleNodesUpdate`
  /// ingest, which would falsely advance from sync-replay NodeDB data.
  /// Null for entries that have never been the user's connected device
  /// (i.e. all remote nodes, and self-entries persisted before this field
  /// shipped).
  final DateTime? firstUsedAt;

  /// Most recent time this app connected to this nodeNum as the local
  /// radio. Same connection-identity semantics as [firstUsedAt]; throttled
  /// in the notifier to roughly one update per minute.
  final DateTime? lastUsedAt;

  /// Meshtastic-protocol `User.public_key` bytes for the active identity
  /// of this node_num. Used to detect identity rotation across firmware
  /// reset / factory wipe: node_num is preserved but pubkey is re-derived.
  /// Null for legacy entries observed before v13, or for pre-v2.5 firmware
  /// that does not advertise a User.public_key. Distinct from [sipPubkey].
  final Uint8List? identityPubkey;

  /// When [identityPubkey] was first observed on this row.
  ///
  /// Set on backfill (legacy row first sees a pubkey) and on rotation
  /// (new pubkey replaces the previous one in place). Null when pubkey
  /// has never been observed.
  final DateTime? identityObservedAt;

  /// Number of times this row's Meshtastic pubkey has rotated. Incremented
  /// each time a different non-null pubkey replaces the previous one
  /// (firmware reset, factory wipe). The entry's observation stats are
  /// preserved across rotation: the physical device is continuous. Used by
  /// the detail screen to surface an info banner and a compact "Identity
  /// changes" sheet listing the prior pubkeys with the dates they were
  /// last observed.
  final int identityChangeCount;

  /// Timestamp of the most recent identity rotation, or null if no
  /// rotation has been observed.
  final DateTime? lastIdentityChangeAt;

  /// Maximum number of encounter records to retain.
  static const int maxEncounterRecords = 50;

  /// Minimum gap between encounters to count as a new encounter (minutes).
  static const int encounterCooldownMinutes = 5;

  /// Conflict window for near-simultaneous edits (milliseconds).
  ///
  /// If two devices modify the same field within this window and produce
  /// different values, the merge produces a conflict indicator rather
  /// than silently dropping one value.
  static const int conflictWindowMs = 5000;

  const NodeDexEntry({
    required this.nodeNum,
    required this.firstSeen,
    required this.lastSeen,
    this.encounterCount = 1,
    this.maxDistanceSeen,
    this.bestSnr,
    this.bestRssi,
    this.messageCount = 0,
    this.socialTag,
    this.socialTagUpdatedAtMs,
    this.userNote,
    this.userNoteUpdatedAtMs,
    this.encounters = const [],
    this.seenRegions = const [],
    this.observedFromRegions = const [],
    this.coSeenNodes = const {},
    this.sigil,
    this.lastKnownName,
    this.lastKnownHardware,
    this.lastKnownRole,
    this.lastKnownFirmware,
    this.localNickname,
    this.localNicknameUpdatedAtMs,
    this.sipCapable,
    this.sipPubkey,
    this.sipPersonaId,
    this.sipIdentityState,
    this.sipDisplayName,
    this.mrrpServiceIds,
    this.lastObservedOnPreset,
    this.lastObservedFrequencyOffset,
    this.lastObservationSource,
    this.lastHopsAway,
    this.firstUsedAt,
    this.lastUsedAt,
    this.identityPubkey,
    this.identityObservedAt,
    this.identityChangeCount = 0,
    this.lastIdentityChangeAt,
  });

  /// Create a new entry for a freshly discovered node. [encountered] false
  /// creates it with no encounter, for a node known only from the radio's
  /// stored node list.
  factory NodeDexEntry.discovered({
    required int nodeNum,
    DateTime? timestamp,
    bool encountered = true,
    double? distance,
    int? snr,
    int? rssi,
    double? latitude,
    double? longitude,
    int? observedOnPreset,
    double? frequencyOffset,
    ObservationSource? observationSource,
    int? hopsAway,
    SigilData? sigil,
    String? lastKnownName,
    String? lastKnownHardware,
    String? lastKnownRole,
    String? lastKnownFirmware,
  }) {
    final now = timestamp ?? DateTime.now();
    final encounter = EncounterRecord(
      timestamp: now,
      distanceMeters: distance,
      snr: snr,
      rssi: rssi,
      latitude: latitude,
      longitude: longitude,
      observedOnPreset: observedOnPreset,
      frequencyOffset: frequencyOffset,
    );

    return NodeDexEntry(
      nodeNum: nodeNum,
      firstSeen: now,
      lastSeen: now,
      encounterCount: encountered ? 1 : 0,
      maxDistanceSeen: distance,
      bestSnr: snr,
      bestRssi: rssi,
      encounters: encountered ? [encounter] : const [],
      sigil: sigil,
      lastKnownName: lastKnownName,
      lastKnownHardware: lastKnownHardware,
      lastKnownRole: lastKnownRole,
      lastKnownFirmware: lastKnownFirmware,
      lastObservedOnPreset: observedOnPreset,
      lastObservedFrequencyOffset: frequencyOffset,
      lastObservationSource: observationSource,
      lastHopsAway: hopsAway,
    );
  }

  /// Whether this node was discovered in the last 24 hours.
  bool get isRecentlyDiscovered {
    return DateTime.now().difference(firstSeen).inHours < 24;
  }

  /// Age of this entry since first discovery.
  Duration get age => DateTime.now().difference(firstSeen);

  /// Time since last seen.
  Duration get timeSinceLastSeen => DateTime.now().difference(lastSeen);

  /// Number of distinct broadcast regions (remote node's positions).
  int get regionCount => seenRegions.length;

  /// Number of distinct regions where the local radio was when this
  /// node was encountered.
  int get observedFromRegionCount => observedFromRegions.length;

  /// Number of nodes historically co-seen with this one.
  int get historicalCoSeenCount => coSeenNodes.length;

  /// Legacy alias for the historical co-seen count.
  int get coSeenCount => historicalCoSeenCount;

  /// The highest co-seen weight (count) among all relationships.
  ///
  /// Returns 0 if no co-seen relationships exist.
  int get topCoSeenWeight {
    if (coSeenNodes.isEmpty) return 0;
    int max = 0;
    for (final rel in coSeenNodes.values) {
      if (rel.count > max) max = rel.count;
    }
    return max;
  }

  /// Total number of distinct positions recorded across encounters.
  int get distinctPositionCount {
    final positions = <String>{};
    for (final encounter in encounters) {
      if (encounter.latitude != null && encounter.longitude != null) {
        // Round to ~100m precision for distinct position counting
        final lat = (encounter.latitude! * 1000).round();
        final lon = (encounter.longitude! * 1000).round();
        positions.add('$lat,$lon');
      }
    }
    return positions.length;
  }

  /// Whether enough data exists to infer a trait beyond "unknown".
  bool get hasEnoughDataForTrait => encounterCount >= 3 || age.inDays >= 1;

  NodeDexEntry copyWith({
    int? nodeNum,
    DateTime? firstSeen,
    DateTime? lastSeen,
    int? encounterCount,
    double? maxDistanceSeen,
    int? bestSnr,
    int? bestRssi,
    int? messageCount,
    NodeSocialTag? socialTag,
    bool clearSocialTag = false,
    int? socialTagUpdatedAtMs,
    String? userNote,
    bool clearUserNote = false,
    int? userNoteUpdatedAtMs,
    String? localNickname,
    bool clearLocalNickname = false,
    int? localNicknameUpdatedAtMs,
    List<EncounterRecord>? encounters,
    List<SeenRegion>? seenRegions,
    List<SeenRegion>? observedFromRegions,
    Map<int, CoSeenRelationship>? coSeenNodes,
    SigilData? sigil,
    String? lastKnownName,
    String? lastKnownHardware,
    String? lastKnownRole,
    String? lastKnownFirmware,
    bool? sipCapable,
    bool clearSipCapable = false,
    Uint8List? sipPubkey,
    bool clearSipPubkey = false,
    Uint8List? sipPersonaId,
    bool clearSipPersonaId = false,
    SipIdentityState? sipIdentityState,
    bool clearSipIdentityState = false,
    String? sipDisplayName,
    bool clearSipDisplayName = false,
    String? mrrpServiceIds,
    bool clearMrrpServiceIds = false,
    int? lastObservedOnPreset,
    bool clearLastObservedOnPreset = false,
    double? lastObservedFrequencyOffset,
    bool clearLastObservedFrequencyOffset = false,
    ObservationSource? lastObservationSource,
    bool clearLastObservationSource = false,
    int? lastHopsAway,
    bool clearLastHopsAway = false,
    DateTime? firstUsedAt,
    bool clearFirstUsedAt = false,
    DateTime? lastUsedAt,
    bool clearLastUsedAt = false,
    Uint8List? identityPubkey,
    bool clearIdentityPubkey = false,
    DateTime? identityObservedAt,
    bool clearIdentityObservedAt = false,
    int? identityChangeCount,
    DateTime? lastIdentityChangeAt,
    bool clearLastIdentityChangeAt = false,
  }) {
    // Auto-stamp when socialTag changes via copyWith.
    final effectiveStMs = clearSocialTag || socialTag != null
        ? (socialTagUpdatedAtMs ?? DateTime.now().millisecondsSinceEpoch)
        : (socialTagUpdatedAtMs ?? this.socialTagUpdatedAtMs);

    // Auto-stamp when userNote changes via copyWith.
    final effectiveUnMs = clearUserNote || userNote != null
        ? (userNoteUpdatedAtMs ?? DateTime.now().millisecondsSinceEpoch)
        : (userNoteUpdatedAtMs ?? this.userNoteUpdatedAtMs);

    // Auto-stamp when localNickname changes via copyWith.
    final effectiveLnMs = clearLocalNickname || localNickname != null
        ? (localNicknameUpdatedAtMs ?? DateTime.now().millisecondsSinceEpoch)
        : (localNicknameUpdatedAtMs ?? this.localNicknameUpdatedAtMs);

    return NodeDexEntry(
      nodeNum: nodeNum ?? this.nodeNum,
      firstSeen: firstSeen ?? this.firstSeen,
      lastSeen: lastSeen ?? this.lastSeen,
      encounterCount: encounterCount ?? this.encounterCount,
      maxDistanceSeen: maxDistanceSeen ?? this.maxDistanceSeen,
      bestSnr: bestSnr ?? this.bestSnr,
      bestRssi: bestRssi ?? this.bestRssi,
      messageCount: messageCount ?? this.messageCount,
      socialTag: clearSocialTag ? null : (socialTag ?? this.socialTag),
      socialTagUpdatedAtMs: effectiveStMs,
      userNote: clearUserNote ? null : (userNote ?? this.userNote),
      userNoteUpdatedAtMs: effectiveUnMs,
      encounters: encounters ?? this.encounters,
      seenRegions: seenRegions ?? this.seenRegions,
      observedFromRegions: observedFromRegions ?? this.observedFromRegions,
      coSeenNodes: coSeenNodes ?? this.coSeenNodes,
      sigil: sigil ?? this.sigil,
      lastKnownName: lastKnownName ?? this.lastKnownName,
      lastKnownHardware: lastKnownHardware ?? this.lastKnownHardware,
      lastKnownRole: lastKnownRole ?? this.lastKnownRole,
      lastKnownFirmware: lastKnownFirmware ?? this.lastKnownFirmware,
      localNickname: clearLocalNickname
          ? null
          : (localNickname ?? this.localNickname),
      localNicknameUpdatedAtMs: effectiveLnMs,
      sipCapable: clearSipCapable ? null : (sipCapable ?? this.sipCapable),
      sipPubkey: clearSipPubkey ? null : (sipPubkey ?? this.sipPubkey),
      sipPersonaId: clearSipPersonaId
          ? null
          : (sipPersonaId ?? this.sipPersonaId),
      sipIdentityState: clearSipIdentityState
          ? null
          : (sipIdentityState ?? this.sipIdentityState),
      sipDisplayName: clearSipDisplayName
          ? null
          : (sipDisplayName ?? this.sipDisplayName),
      mrrpServiceIds: clearMrrpServiceIds
          ? null
          : (mrrpServiceIds ?? this.mrrpServiceIds),
      lastObservedOnPreset: clearLastObservedOnPreset
          ? null
          : (lastObservedOnPreset ?? this.lastObservedOnPreset),
      lastObservedFrequencyOffset: clearLastObservedFrequencyOffset
          ? null
          : (lastObservedFrequencyOffset ?? this.lastObservedFrequencyOffset),
      lastObservationSource: clearLastObservationSource
          ? null
          : (lastObservationSource ?? this.lastObservationSource),
      lastHopsAway: clearLastHopsAway
          ? null
          : (lastHopsAway ?? this.lastHopsAway),
      firstUsedAt: clearFirstUsedAt ? null : (firstUsedAt ?? this.firstUsedAt),
      lastUsedAt: clearLastUsedAt ? null : (lastUsedAt ?? this.lastUsedAt),
      identityPubkey: clearIdentityPubkey
          ? null
          : (identityPubkey ?? this.identityPubkey),
      identityObservedAt: clearIdentityObservedAt
          ? null
          : (identityObservedAt ?? this.identityObservedAt),
      identityChangeCount: identityChangeCount ?? this.identityChangeCount,
      lastIdentityChangeAt: clearLastIdentityChangeAt
          ? null
          : (lastIdentityChangeAt ?? this.lastIdentityChangeAt),
    );
  }

  /// Record a new encounter with this node.
  ///
  /// Only increments encounterCount if enough time has passed since
  /// the last encounter (cooldown period). Always updates lastSeen
  /// and appends to the encounter log.
  NodeDexEntry recordEncounter({
    DateTime? timestamp,
    double? distance,
    int? snr,
    int? rssi,
    double? latitude,
    double? longitude,
    int? observedOnPreset,
    double? frequencyOffset,
    ObservationSource? observationSource,
    int? hopsAway,
  }) {
    final now = timestamp ?? DateTime.now();
    final encounter = EncounterRecord(
      timestamp: now,
      distanceMeters: distance,
      snr: snr,
      rssi: rssi,
      latitude: latitude,
      longitude: longitude,
      observedOnPreset: observedOnPreset,
      frequencyOffset: frequencyOffset,
    );

    // Determine if this counts as a new encounter
    final isNewEncounter =
        encounters.isEmpty ||
        now.difference(encounters.last.timestamp).inMinutes >=
            encounterCooldownMinutes;

    // Update best metrics
    double? newMaxDistance = maxDistanceSeen;
    if (distance != null) {
      if (newMaxDistance == null || distance > newMaxDistance) {
        newMaxDistance = distance;
      }
    }

    int? newBestSnr = bestSnr;
    if (snr != null) {
      if (newBestSnr == null || snr > newBestSnr) {
        newBestSnr = snr;
      }
    }

    int? newBestRssi = bestRssi;
    if (rssi != null) {
      // RSSI is negative; closer to 0 is better
      if (newBestRssi == null || rssi > newBestRssi) {
        newBestRssi = rssi;
      }
    }

    // Maintain rolling window of encounters
    final updatedEncounters = List<EncounterRecord>.from(encounters)
      ..add(encounter);
    while (updatedEncounters.length > maxEncounterRecords) {
      updatedEncounters.removeAt(0);
    }

    return copyWith(
      lastSeen: now,
      encounterCount: isNewEncounter ? encounterCount + 1 : encounterCount,
      maxDistanceSeen: newMaxDistance,
      bestSnr: newBestSnr,
      bestRssi: newBestRssi,
      encounters: updatedEncounters,
      lastObservedOnPreset: observedOnPreset ?? lastObservedOnPreset,
      lastObservedFrequencyOffset:
          frequencyOffset ?? lastObservedFrequencyOffset,
      lastObservationSource: observationSource ?? lastObservationSource,
      lastHopsAway: hopsAway ?? lastHopsAway,
    );
  }

  /// Most co-seen relationships one entry keeps. Past this, the weakest
  /// (fewest sightings, then oldest) are dropped, so a node on a mesh of
  /// thousands cannot grow a relationship map of thousands.
  static const int maxCoSeenRelationships = 256;

  /// Records one co-sighting with each of [otherNodeNums], copying the
  /// relationship map once rather than once per node, then trims it to
  /// [maxCoSeenRelationships].
  NodeDexEntry addCoSeenMany(
    Iterable<int> otherNodeNums, {
    DateTime? timestamp,
  }) {
    final updated = Map<int, CoSeenRelationship>.from(coSeenNodes);
    var added = false;
    for (final other in otherNodeNums) {
      if (other == nodeNum) continue;
      final existing = updated[other];
      updated[other] = existing == null
          ? CoSeenRelationship.initial(timestamp: timestamp)
          : existing.recordSighting(timestamp: timestamp);
      added = true;
    }
    if (!added) return this;
    if (updated.length > maxCoSeenRelationships) {
      final weakestFirst = updated.entries.toList()
        ..sort((a, b) {
          final byCount = a.value.count.compareTo(b.value.count);
          return byCount != 0
              ? byCount
              : a.value.lastSeen.compareTo(b.value.lastSeen);
        });
      for (final e in weakestFirst.take(
        updated.length - maxCoSeenRelationships,
      )) {
        updated.remove(e.key);
      }
    }
    return copyWith(coSeenNodes: updated);
  }

  /// Increment the message count for a co-seen relationship.
  ///
  /// If the relationship does not exist, this is a no-op.
  NodeDexEntry incrementCoSeenMessages(int otherNodeNum, {int by = 1}) {
    if (otherNodeNum == nodeNum) return this;
    final existing = coSeenNodes[otherNodeNum];
    if (existing == null) return this;
    final updated = Map<int, CoSeenRelationship>.from(coSeenNodes);
    updated[otherNodeNum] = existing.incrementMessages(by: by);
    return copyWith(coSeenNodes: updated);
  }

  /// Add or update a broadcast-region observation (where the remote
  /// node has broadcast its position from).
  NodeDexEntry addRegion(String regionId, String label, {DateTime? timestamp}) {
    final now = timestamp ?? DateTime.now();
    final updated = List<SeenRegion>.from(seenRegions);
    final existingIndex = updated.indexWhere((r) => r.regionId == regionId);

    if (existingIndex >= 0) {
      updated[existingIndex] = updated[existingIndex].copyWith(
        lastSeen: now,
        encounterCount: updated[existingIndex].encounterCount + 1,
      );
    } else {
      updated.add(
        SeenRegion(
          regionId: regionId,
          label: label,
          firstSeen: now,
          lastSeen: now,
          encounterCount: 1,
        ),
      );
    }

    return copyWith(seenRegions: updated);
  }

  /// Add or update an observed-from region (where the local radio was
  /// when this node was encountered).
  NodeDexEntry addObservedFromRegion(
    String regionId,
    String label, {
    DateTime? timestamp,
  }) {
    final now = timestamp ?? DateTime.now();
    final updated = List<SeenRegion>.from(observedFromRegions);
    final existingIndex = updated.indexWhere((r) => r.regionId == regionId);

    if (existingIndex >= 0) {
      updated[existingIndex] = updated[existingIndex].copyWith(
        lastSeen: now,
        encounterCount: updated[existingIndex].encounterCount + 1,
      );
    } else {
      updated.add(
        SeenRegion(
          regionId: regionId,
          label: label,
          firstSeen: now,
          lastSeen: now,
          encounterCount: 1,
        ),
      );
    }

    return copyWith(observedFromRegions: updated);
  }

  /// Increment message count.
  NodeDexEntry incrementMessages({int by = 1}) {
    return copyWith(messageCount: messageCount + by);
  }

  // -------------------------------------------------------------------------
  // Merge
  // -------------------------------------------------------------------------

  /// Merge another entry for the same node into this one.
  ///
  /// Produces a combined entry that preserves the broadest time spans,
  /// highest metric values, and intelligently merged sub-collections
  /// (co-seen relationships, regions, encounters).
  ///
  /// Merge rules:
  /// - firstSeen: earliest of the two
  /// - lastSeen: latest of the two
  /// - encounterCount: maximum of the two
  /// - maxDistanceSeen: maximum of the two
  /// - bestSnr: maximum of the two
  /// - bestRssi: maximum of the two (closer to 0)
  /// - messageCount: maximum of the two
  /// - socialTag: last-write-wins by socialTagUpdatedAtMs timestamp;
  ///   if both edited within [conflictWindowMs] with different values,
  ///   the later timestamp wins but a conflict is flagged
  /// - userNote: last-write-wins by userNoteUpdatedAtMs timestamp;
  ///   same conflict detection as socialTag
  /// - encounters: union by timestamp, capped at maxEncounterRecords
  /// - seenRegions: merged by regionId using SeenRegion.merge
  /// - coSeenNodes: merged per-edge using CoSeenRelationship.merge
  /// - sigil: prefer this entry's sigil if set, else other's
  NodeDexEntry mergeWith(NodeDexEntry other) {
    assert(
      nodeNum == other.nodeNum,
      'Cannot merge entries for different nodes',
    );

    // --- Scalar metrics: take the best ---
    final mergedFirstSeen = firstSeen.isBefore(other.firstSeen)
        ? firstSeen
        : other.firstSeen;
    final mergedLastSeen = lastSeen.isAfter(other.lastSeen)
        ? lastSeen
        : other.lastSeen;

    // Prefer the name from whichever entry was seen most recently,
    // falling back to either side's name if one is null.
    final String? mergedName;
    if (lastSeen.isAfter(other.lastSeen)) {
      mergedName = lastKnownName ?? other.lastKnownName;
    } else {
      mergedName = other.lastKnownName ?? lastKnownName;
    }

    // Merge device info: prefer the most recently seen value, fall back
    // to whichever side has data.
    final String? mergedHardware = lastSeen.isAfter(other.lastSeen)
        ? (lastKnownHardware ?? other.lastKnownHardware)
        : (other.lastKnownHardware ?? lastKnownHardware);
    final String? mergedRole = lastSeen.isAfter(other.lastSeen)
        ? (lastKnownRole ?? other.lastKnownRole)
        : (other.lastKnownRole ?? lastKnownRole);
    final String? mergedFirmware = lastSeen.isAfter(other.lastSeen)
        ? (lastKnownFirmware ?? other.lastKnownFirmware)
        : (other.lastKnownFirmware ?? lastKnownFirmware);
    final mergedEncounterCount = encounterCount > other.encounterCount
        ? encounterCount
        : other.encounterCount;
    final mergedMessageCount = messageCount > other.messageCount
        ? messageCount
        : other.messageCount;

    double? mergedMaxDistance;
    if (maxDistanceSeen != null && other.maxDistanceSeen != null) {
      mergedMaxDistance = maxDistanceSeen! > other.maxDistanceSeen!
          ? maxDistanceSeen
          : other.maxDistanceSeen;
    } else {
      mergedMaxDistance = maxDistanceSeen ?? other.maxDistanceSeen;
    }

    int? mergedBestSnr;
    if (bestSnr != null && other.bestSnr != null) {
      mergedBestSnr = bestSnr! > other.bestSnr! ? bestSnr : other.bestSnr;
    } else {
      mergedBestSnr = bestSnr ?? other.bestSnr;
    }

    int? mergedBestRssi;
    if (bestRssi != null && other.bestRssi != null) {
      mergedBestRssi = bestRssi! > other.bestRssi! ? bestRssi : other.bestRssi;
    } else {
      mergedBestRssi = bestRssi ?? other.bestRssi;
    }

    // --- User-editable fields: last-write-wins by per-field timestamp ---
    final mergedTagResult = _mergeUserField<NodeSocialTag>(
      localValue: socialTag,
      localTimestamp: socialTagUpdatedAtMs,
      remoteValue: other.socialTag,
      remoteTimestamp: other.socialTagUpdatedAtMs,
    );
    final mergedNoteResult = _mergeUserField<String>(
      localValue: userNote,
      localTimestamp: userNoteUpdatedAtMs,
      remoteValue: other.userNote,
      remoteTimestamp: other.userNoteUpdatedAtMs,
    );
    final mergedNicknameResult = _mergeUserField<String>(
      localValue: localNickname,
      localTimestamp: localNicknameUpdatedAtMs,
      remoteValue: other.localNickname,
      remoteTimestamp: other.localNicknameUpdatedAtMs,
    );

    final mergedSigil = sigil ?? other.sigil;

    // --- Encounters: union by timestamp, keep most recent N ---
    final encounterTimestamps = <int>{};
    final allEncounters = <EncounterRecord>[];
    for (final enc in encounters) {
      final key = enc.timestamp.millisecondsSinceEpoch;
      if (encounterTimestamps.add(key)) {
        allEncounters.add(enc);
      }
    }
    for (final enc in other.encounters) {
      final key = enc.timestamp.millisecondsSinceEpoch;
      if (encounterTimestamps.add(key)) {
        allEncounters.add(enc);
      }
    }
    allEncounters.sort((a, b) => a.timestamp.compareTo(b.timestamp));
    final mergedEncounters = allEncounters.length > maxEncounterRecords
        ? allEncounters.sublist(allEncounters.length - maxEncounterRecords)
        : allEncounters;

    // --- Regions: merge by regionId ---
    final regionMap = <String, SeenRegion>{};
    for (final region in seenRegions) {
      regionMap[region.regionId] = region;
    }
    for (final region in other.seenRegions) {
      final existing = regionMap[region.regionId];
      if (existing != null) {
        regionMap[region.regionId] = existing.merge(region);
      } else {
        regionMap[region.regionId] = region;
      }
    }

    // --- Observed-from regions: merge by regionId ---
    final observedFromMap = <String, SeenRegion>{};
    for (final region in observedFromRegions) {
      observedFromMap[region.regionId] = region;
    }
    for (final region in other.observedFromRegions) {
      final existing = observedFromMap[region.regionId];
      if (existing != null) {
        observedFromMap[region.regionId] = existing.merge(region);
      } else {
        observedFromMap[region.regionId] = region;
      }
    }

    // --- Co-seen relationships: merge per edge ---
    final mergedCoSeen = Map<int, CoSeenRelationship>.from(coSeenNodes);
    for (final entry in other.coSeenNodes.entries) {
      final existing = mergedCoSeen[entry.key];
      if (existing != null) {
        mergedCoSeen[entry.key] = existing.merge(entry.value);
      } else {
        mergedCoSeen[entry.key] = entry.value;
      }
    }

    // --- SIP identity: prefer the more recently seen side, fall back ---
    // SIP fields are protocol-derived, not user-editable. The most recently
    // seen peer data wins, with fallback to whichever side has data.
    final bool? mergedSipCapable = lastSeen.isAfter(other.lastSeen)
        ? (sipCapable ?? other.sipCapable)
        : (other.sipCapable ?? sipCapable);
    final Uint8List? mergedSipPubkey = lastSeen.isAfter(other.lastSeen)
        ? (sipPubkey ?? other.sipPubkey)
        : (other.sipPubkey ?? sipPubkey);
    final Uint8List? mergedSipPersonaId = lastSeen.isAfter(other.lastSeen)
        ? (sipPersonaId ?? other.sipPersonaId)
        : (other.sipPersonaId ?? sipPersonaId);
    final SipIdentityState? mergedSipIdentityState =
        lastSeen.isAfter(other.lastSeen)
        ? (sipIdentityState ?? other.sipIdentityState)
        : (other.sipIdentityState ?? sipIdentityState);
    final String? mergedSipDisplayName = lastSeen.isAfter(other.lastSeen)
        ? (sipDisplayName ?? other.sipDisplayName)
        : (other.sipDisplayName ?? sipDisplayName);
    final String? mergedMrrpServiceIds = lastSeen.isAfter(other.lastSeen)
        ? (mrrpServiceIds ?? other.mrrpServiceIds)
        : (other.mrrpServiceIds ?? mrrpServiceIds);

    // Radio preset: prefer the most recently seen value, fall back to either.
    final int? mergedLastObservedOnPreset = lastSeen.isAfter(other.lastSeen)
        ? (lastObservedOnPreset ?? other.lastObservedOnPreset)
        : (other.lastObservedOnPreset ?? lastObservedOnPreset);

    // Frequency offset: same strategy as radio preset.
    final double? mergedLastObservedFreqOffset =
        lastSeen.isAfter(other.lastSeen)
        ? (lastObservedFrequencyOffset ?? other.lastObservedFrequencyOffset)
        : (other.lastObservedFrequencyOffset ?? lastObservedFrequencyOffset);

    // Observation source + hops-away: same "prefer most recently seen"
    // strategy. Stamped from packet metadata at ingest, not user-editable.
    final ObservationSource? mergedLastObservationSource =
        lastSeen.isAfter(other.lastSeen)
        ? (lastObservationSource ?? other.lastObservationSource)
        : (other.lastObservationSource ?? lastObservationSource);
    final int? mergedLastHopsAway = lastSeen.isAfter(other.lastSeen)
        ? (lastHopsAway ?? other.lastHopsAway)
        : (other.lastHopsAway ?? lastHopsAway);

    // Connection-identity timestamps: keep min(firstUsedAt) and
    // max(lastUsedAt) so import/sync never loses earlier-first or later-last
    // history. Both nullable; either side may be unset.
    final DateTime? mergedFirstUsedAt;
    if (firstUsedAt != null && other.firstUsedAt != null) {
      mergedFirstUsedAt = firstUsedAt!.isBefore(other.firstUsedAt!)
          ? firstUsedAt
          : other.firstUsedAt;
    } else {
      mergedFirstUsedAt = firstUsedAt ?? other.firstUsedAt;
    }
    final DateTime? mergedLastUsedAt;
    if (lastUsedAt != null && other.lastUsedAt != null) {
      mergedLastUsedAt = lastUsedAt!.isAfter(other.lastUsedAt!)
          ? lastUsedAt
          : other.lastUsedAt;
    } else {
      mergedLastUsedAt = lastUsedAt ?? other.lastUsedAt;
    }

    // Identity tracking: prefer the side with the more recent observation,
    // and keep the max reset count + latest reset timestamp so a sync
    // round-trip cannot rewind a rotation that has been recorded locally.
    final Uint8List? mergedIdentityPubkey;
    final DateTime? mergedIdentityObservedAt;
    if (identityObservedAt != null && other.identityObservedAt != null) {
      if (identityObservedAt!.isAfter(other.identityObservedAt!)) {
        mergedIdentityPubkey = identityPubkey ?? other.identityPubkey;
        mergedIdentityObservedAt = identityObservedAt;
      } else {
        mergedIdentityPubkey = other.identityPubkey ?? identityPubkey;
        mergedIdentityObservedAt = other.identityObservedAt;
      }
    } else if (identityObservedAt != null) {
      mergedIdentityPubkey = identityPubkey;
      mergedIdentityObservedAt = identityObservedAt;
    } else if (other.identityObservedAt != null) {
      mergedIdentityPubkey = other.identityPubkey;
      mergedIdentityObservedAt = other.identityObservedAt;
    } else {
      mergedIdentityPubkey = identityPubkey ?? other.identityPubkey;
      mergedIdentityObservedAt = null;
    }
    final mergedIdentityChangeCount =
        identityChangeCount > other.identityChangeCount
        ? identityChangeCount
        : other.identityChangeCount;
    final DateTime? mergedLastIdentityChangeAt;
    if (lastIdentityChangeAt != null && other.lastIdentityChangeAt != null) {
      mergedLastIdentityChangeAt =
          lastIdentityChangeAt!.isAfter(other.lastIdentityChangeAt!)
          ? lastIdentityChangeAt
          : other.lastIdentityChangeAt;
    } else {
      mergedLastIdentityChangeAt =
          lastIdentityChangeAt ?? other.lastIdentityChangeAt;
    }

    return NodeDexEntry(
      nodeNum: nodeNum,
      firstSeen: mergedFirstSeen,
      lastSeen: mergedLastSeen,
      encounterCount: mergedEncounterCount,
      maxDistanceSeen: mergedMaxDistance,
      bestSnr: mergedBestSnr,
      bestRssi: mergedBestRssi,
      messageCount: mergedMessageCount,
      socialTag: mergedTagResult.value,
      socialTagUpdatedAtMs: mergedTagResult.timestamp,
      userNote: mergedNoteResult.value,
      userNoteUpdatedAtMs: mergedNoteResult.timestamp,
      encounters: mergedEncounters,
      seenRegions: regionMap.values.toList(),
      observedFromRegions: observedFromMap.values.toList(),
      coSeenNodes: mergedCoSeen,
      sigil: mergedSigil,
      lastKnownName: mergedName,
      lastKnownHardware: mergedHardware,
      lastKnownRole: mergedRole,
      lastKnownFirmware: mergedFirmware,
      localNickname: mergedNicknameResult.value,
      localNicknameUpdatedAtMs: mergedNicknameResult.timestamp,
      sipCapable: mergedSipCapable,
      sipPubkey: mergedSipPubkey,
      sipPersonaId: mergedSipPersonaId,
      sipIdentityState: mergedSipIdentityState,
      sipDisplayName: mergedSipDisplayName,
      mrrpServiceIds: mergedMrrpServiceIds,
      lastObservedOnPreset: mergedLastObservedOnPreset,
      lastObservedFrequencyOffset: mergedLastObservedFreqOffset,
      lastObservationSource: mergedLastObservationSource,
      lastHopsAway: mergedLastHopsAway,
      firstUsedAt: mergedFirstUsedAt,
      lastUsedAt: mergedLastUsedAt,
      identityPubkey: mergedIdentityPubkey,
      identityObservedAt: mergedIdentityObservedAt,
      identityChangeCount: mergedIdentityChangeCount,
      lastIdentityChangeAt: mergedLastIdentityChangeAt,
    );
  }

  /// Apply only the user-authored fields of a Cloud Sync copy to this entry.
  ///
  /// The social tag, the note and the local nickname are resolved by
  /// last-write-wins on their per-field timestamps, as in [mergeWith]. Every
  /// other field of [remote] is ignored: observations, counts, first and last
  /// seen, positions, co-seen edges, radio metadata, SIP state and identity
  /// keys come only from this device's own radio, so a cloud copy can never
  /// set identity, verification or trust.
  NodeDexEntry withSyncedUserFields(NodeDexEntry remote) {
    assert(
      nodeNum == remote.nodeNum,
      'Cannot merge entries for different nodes',
    );

    final tag = _mergeUserField<NodeSocialTag>(
      localValue: socialTag,
      localTimestamp: socialTagUpdatedAtMs,
      remoteValue: remote.socialTag,
      remoteTimestamp: remote.socialTagUpdatedAtMs,
    );
    final note = _mergeUserField<String>(
      localValue: userNote,
      localTimestamp: userNoteUpdatedAtMs,
      remoteValue: remote.userNote,
      remoteTimestamp: remote.userNoteUpdatedAtMs,
    );
    final nickname = _mergeUserField<String>(
      localValue: localNickname,
      localTimestamp: localNicknameUpdatedAtMs,
      remoteValue: remote.localNickname,
      remoteTimestamp: remote.localNicknameUpdatedAtMs,
    );

    // A field is rewritten only when the merge changed it. copyWith stamps
    // the current time on a cleared field that arrives without a timestamp,
    // and an unchanged field must keep its own.
    final tagChanged =
        tag.value != socialTag || tag.timestamp != socialTagUpdatedAtMs;
    final noteChanged =
        note.value != userNote || note.timestamp != userNoteUpdatedAtMs;
    final nicknameChanged =
        nickname.value != localNickname ||
        nickname.timestamp != localNicknameUpdatedAtMs;

    return copyWith(
      socialTag: tagChanged ? tag.value : null,
      clearSocialTag: tagChanged && tag.value == null,
      socialTagUpdatedAtMs: tagChanged ? tag.timestamp : null,
      userNote: noteChanged ? note.value : null,
      clearUserNote: noteChanged && note.value == null,
      userNoteUpdatedAtMs: noteChanged ? note.timestamp : null,
      localNickname: nicknameChanged ? nickname.value : null,
      clearLocalNickname: nicknameChanged && nickname.value == null,
      localNicknameUpdatedAtMs: nicknameChanged ? nickname.timestamp : null,
    );
  }

  /// Merge a single user-editable field using last-write-wins semantics.
  ///
  /// Rules:
  /// 1. If only one side has a timestamp, that side wins.
  /// 2. If both have timestamps, the later timestamp wins.
  /// 3. If both are null timestamps, prefer non-null value (legacy compat).
  /// 4. If timestamps are within [conflictWindowMs] and values differ,
  ///    the later timestamp still wins but [isConflict] is set true.
  static _MergeResult<T> _mergeUserField<T>({
    required T? localValue,
    required int? localTimestamp,
    required T? remoteValue,
    required int? remoteTimestamp,
  }) {
    // Both timestamps null: legacy fallback - prefer non-null, favor local.
    if (localTimestamp == null && remoteTimestamp == null) {
      return _MergeResult(
        value: localValue ?? remoteValue,
        timestamp: null,
        isConflict: false,
      );
    }

    // Only one side has a timestamp - that side wins.
    if (localTimestamp == null) {
      return _MergeResult(
        value: remoteValue,
        timestamp: remoteTimestamp,
        isConflict: false,
      );
    }
    if (remoteTimestamp == null) {
      return _MergeResult(
        value: localValue,
        timestamp: localTimestamp,
        isConflict: false,
      );
    }

    // Both have timestamps - compare.
    final diff = (localTimestamp - remoteTimestamp).abs();
    final valuesMatch = localValue == remoteValue;
    final isConflict = diff <= conflictWindowMs && !valuesMatch;

    if (localTimestamp >= remoteTimestamp) {
      return _MergeResult(
        value: localValue,
        timestamp: localTimestamp,
        isConflict: isConflict,
        losingValue: isConflict ? remoteValue : null,
      );
    } else {
      return _MergeResult(
        value: remoteValue,
        timestamp: remoteTimestamp,
        isConflict: isConflict,
        losingValue: isConflict ? localValue : null,
      );
    }
  }

  // -------------------------------------------------------------------------
  // Serialization
  // -------------------------------------------------------------------------

  Map<String, dynamic> toJson() {
    return {
      'nn': nodeNum,
      'fs': firstSeen.millisecondsSinceEpoch,
      'ls': lastSeen.millisecondsSinceEpoch,
      'ec': encounterCount,
      if (maxDistanceSeen != null) 'md': maxDistanceSeen,
      if (bestSnr != null) 'bs': bestSnr,
      if (bestRssi != null) 'br': bestRssi,
      'mc': messageCount,
      // User-editable clearable fields are emitted unconditionally (as explicit
      // null when cleared) so that Firestore set(merge: true) actually clears
      // the cloud value instead of resurrecting the prior value on the next
      // pull. The *_ms timestamps stay conditional - they only appear once the
      // user has touched the field.
      'st': socialTag?.index,
      if (socialTagUpdatedAtMs != null) 'st_ms': socialTagUpdatedAtMs,
      'un': userNote,
      if (userNoteUpdatedAtMs != null) 'un_ms': userNoteUpdatedAtMs,
      'enc': encounters.map((e) => e.toJson()).toList(),
      'sr': seenRegions.map((r) => r.toJson()).toList(),
      'ofr': observedFromRegions.map((r) => r.toJson()).toList(),
      // Schema v2: store CoSeenRelationship objects.
      'csn': coSeenNodes.map((k, v) => MapEntry(k.toString(), v.toJson())),
      if (sigil != null) 'sig': sigil!.toJson(),
      if (lastKnownName != null) 'lkn': lastKnownName,
      if (lastKnownHardware != null) 'lkh': lastKnownHardware,
      if (lastKnownRole != null) 'lkr': lastKnownRole,
      if (lastKnownFirmware != null) 'lkf': lastKnownFirmware,
      'ln': localNickname,
      if (localNicknameUpdatedAtMs != null) 'ln_ms': localNicknameUpdatedAtMs,
      if (sipCapable != null) 'sip_cap': sipCapable,
      if (sipPubkey != null) 'sip_pk': base64Encode(sipPubkey!),
      if (sipPersonaId != null) 'sip_pid': base64Encode(sipPersonaId!),
      if (sipIdentityState != null) 'sip_st': sipIdentityState!.name,
      if (sipDisplayName != null) 'sip_dn': sipDisplayName,
      if (mrrpServiceIds != null) 'mrrp_svc': mrrpServiceIds,
      if (lastObservedOnPreset != null) 'lorp': lastObservedOnPreset,
      if (lastObservedFrequencyOffset != null)
        'lofo': lastObservedFrequencyOffset,
      if (lastObservationSource != null)
        'los': lastObservationSource!.storageString,
      if (lastHopsAway != null) 'lha': lastHopsAway,
      if (firstUsedAt != null) 'fua': firstUsedAt!.millisecondsSinceEpoch,
      if (lastUsedAt != null) 'lua': lastUsedAt!.millisecondsSinceEpoch,
      if (identityPubkey != null) 'idpk': base64Encode(identityPubkey!),
      if (identityObservedAt != null)
        'idoa': identityObservedAt!.millisecondsSinceEpoch,
      if (identityChangeCount > 0) 'idrc': identityChangeCount,
      if (lastIdentityChangeAt != null)
        'idra': lastIdentityChangeAt!.millisecondsSinceEpoch,
    };
  }

  /// Sanitised form of a name field arriving over cloud sync.
  ///
  /// The names in this payload originate from a peer radio on another
  /// device, and `jsonDecode` reconstructs lone UTF-16 surrogates verbatim
  /// from `\uD800`-style escapes. Repairing here stops a poisoned name from
  /// re-entering local SQLite through the sync pull.
  static String? _sanitizedJsonName(Object? value) {
    if (value is! String || value.isEmpty) return null;
    final sanitized = sanitizeExternalText(value);
    return sanitized.isEmpty ? null : sanitized;
  }

  /// Deserialize from JSON, supporting both schema v1 and v2.
  ///
  /// v1 `csn` format: `{"nodeNum": count}` (plain int values)
  /// v2 `csn` format: `{"nodeNum": {"c": ..., "fs": ..., "ls": ...}}`
  ///
  /// Legacy v1 entries are transparently migrated to v2 using the
  /// entry's own firstSeen as the fallback timestamp.
  factory NodeDexEntry.fromJson(Map<String, dynamic> json) {
    final entryFirstSeen = DateTime.fromMillisecondsSinceEpoch(
      json['fs'] as int,
    );

    // Parse co-seen nodes with v1/v2 migration.
    final coSeenRaw = json['csn'] as Map<String, dynamic>? ?? {};
    final coSeen = <int, CoSeenRelationship>{};
    for (final entry in coSeenRaw.entries) {
      final nodeNum = int.parse(entry.key);
      coSeen[nodeNum] = CoSeenRelationship.fromJson(
        entry.value,
        fallbackFirstSeen: entryFirstSeen,
      );
    }

    return NodeDexEntry(
      nodeNum: json['nn'] as int,
      firstSeen: entryFirstSeen,
      lastSeen: DateTime.fromMillisecondsSinceEpoch(json['ls'] as int),
      encounterCount: json['ec'] as int? ?? 1,
      maxDistanceSeen: (json['md'] as num?)?.toDouble(),
      bestSnr: json['bs'] as int?,
      bestRssi: json['br'] as int?,
      messageCount: json['mc'] as int? ?? 0,
      socialTag: json['st'] != null
          ? NodeSocialTag.values[json['st'] as int]
          : null,
      socialTagUpdatedAtMs: json['st_ms'] as int?,
      userNote: json['un'] as String?,
      userNoteUpdatedAtMs: json['un_ms'] as int?,
      encounters:
          (json['enc'] as List<dynamic>?)
              ?.map((e) => EncounterRecord.fromJson(e as Map<String, dynamic>))
              .toList() ??
          const [],
      seenRegions:
          (json['sr'] as List<dynamic>?)
              ?.map((r) => SeenRegion.fromJson(r as Map<String, dynamic>))
              .toList() ??
          const [],
      observedFromRegions:
          (json['ofr'] as List<dynamic>?)
              ?.map((r) => SeenRegion.fromJson(r as Map<String, dynamic>))
              .toList() ??
          const [],
      coSeenNodes: coSeen,
      sigil: json['sig'] != null
          ? SigilData.fromJson(json['sig'] as Map<String, dynamic>)
          : null,
      lastKnownName: _sanitizedJsonName(json['lkn']),
      lastKnownHardware: json['lkh'] as String?,
      lastKnownRole: json['lkr'] as String?,
      lastKnownFirmware: json['lkf'] as String?,
      localNickname: _sanitizedJsonName(json['ln']),
      localNicknameUpdatedAtMs: json['ln_ms'] as int?,
      sipCapable: json['sip_cap'] as bool?,
      sipPubkey: json['sip_pk'] != null
          ? base64Decode(json['sip_pk'] as String)
          : null,
      sipPersonaId: json['sip_pid'] != null
          ? base64Decode(json['sip_pid'] as String)
          : null,
      sipIdentityState: json['sip_st'] != null
          ? SipIdentityState.values
                .where((s) => s.name == json['sip_st'] as String)
                .firstOrNull
          : null,
      sipDisplayName: json['sip_dn'] as String?,
      mrrpServiceIds: json['mrrp_svc'] as String?,
      lastObservedOnPreset: json['lorp'] as int?,
      lastObservedFrequencyOffset: (json['lofo'] as num?)?.toDouble(),
      lastObservationSource: ObservationSource.fromStorageString(
        json['los'] as String?,
      ),
      lastHopsAway: json['lha'] as int?,
      firstUsedAt: json['fua'] != null
          ? DateTime.fromMillisecondsSinceEpoch(json['fua'] as int)
          : null,
      lastUsedAt: json['lua'] != null
          ? DateTime.fromMillisecondsSinceEpoch(json['lua'] as int)
          : null,
      identityPubkey: json['idpk'] != null
          ? base64Decode(json['idpk'] as String)
          : null,
      identityObservedAt: json['idoa'] != null
          ? DateTime.fromMillisecondsSinceEpoch(json['idoa'] as int)
          : null,
      identityChangeCount: json['idrc'] as int? ?? 0,
      lastIdentityChangeAt: json['idra'] != null
          ? DateTime.fromMillisecondsSinceEpoch(json['idra'] as int)
          : null,
    );
  }

  /// Encode a list of entries to a JSON string for storage.
  static String encodeList(List<NodeDexEntry> entries) {
    return jsonEncode(entries.map((e) => e.toJson()).toList());
  }

  /// Decode a JSON string to a list of entries.
  static List<NodeDexEntry> decodeList(String jsonString) {
    final list = jsonDecode(jsonString) as List<dynamic>;
    return list
        .map((e) => NodeDexEntry.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is NodeDexEntry &&
          runtimeType == other.runtimeType &&
          nodeNum == other.nodeNum &&
          socialTag == other.socialTag &&
          userNote == other.userNote &&
          localNickname == other.localNickname &&
          encounterCount == other.encounterCount &&
          messageCount == other.messageCount &&
          bestSnr == other.bestSnr &&
          bestRssi == other.bestRssi &&
          maxDistanceSeen == other.maxDistanceSeen &&
          lastSeen == other.lastSeen &&
          encounters.length == other.encounters.length &&
          seenRegions.length == other.seenRegions.length &&
          coSeenNodes.length == other.coSeenNodes.length &&
          sipCapable == other.sipCapable &&
          sipIdentityState == other.sipIdentityState &&
          sipDisplayName == other.sipDisplayName &&
          mrrpServiceIds == other.mrrpServiceIds &&
          lastObservedOnPreset == other.lastObservedOnPreset;

  @override
  int get hashCode => Object.hash(
    nodeNum,
    socialTag,
    userNote,
    localNickname,
    encounterCount,
    messageCount,
    sipCapable,
    sipIdentityState,
    mrrpServiceIds,
    lastObservedOnPreset,
  );

  @override
  String toString() =>
      'NodeDexEntry(node: $nodeNum, '
      'encounters: $encounterCount, ' // lint-allow: hardcoded-string
      'regions: $regionCount, ' // lint-allow: hardcoded-string
      'tag: ${socialTag?.name ?? "none"})'; // lint-allow: hardcoded-string
}

// =============================================================================
// Identity Resolution
// =============================================================================

/// Outcome of resolving a node's Meshtastic identity against the latest
/// observed `User.public_key`.
enum IdentityResolutionOutcome {
  /// The observed pubkey matches the row's recorded identity, or no
  /// pubkey was observed. Stats stand.
  unchanged,

  /// The row had no recorded pubkey; the observed value has been
  /// stamped onto the row without resetting stats.
  backfilled,

  /// The observed pubkey differs from the row's recorded identity.
  /// The row's prior stats have been archived to
  /// `nodedex_identity_history` and the active row's accumulators
  /// reset in place.
  rotated,
}

/// Result of [NodeDexSqliteStore.resolveIdentity]: the entry to use
/// for downstream updates plus what happened during resolution.
class IdentityResolution {
  /// The entry the caller should treat as authoritative going forward.
  /// On [IdentityResolutionOutcome.rotated] this is already persisted;
  /// on [IdentityResolutionOutcome.backfilled] the cache holds the
  /// updated value but disk has not been written yet; on
  /// [IdentityResolutionOutcome.unchanged] this is the input untouched.
  final NodeDexEntry entry;

  /// What happened during resolution.
  final IdentityResolutionOutcome outcome;

  const IdentityResolution({required this.entry, required this.outcome});
}

// =============================================================================
// Identity Change Log
// =============================================================================

/// One logged rotation of a node's Meshtastic User.public_key.
///
/// Recorded each time [NodeDexSqliteStore.resolveIdentity] detects that
/// the observed pubkey differs from the row's stored pubkey. The entry's
/// own stats are preserved across rotation (the physical device is
/// continuous); this record exists only so the activity timeline and
/// the "Identity changes" sheet can surface that the change happened.
class IdentityChangeRecord {
  /// SQLite row id of this change record.
  final int changeId;

  /// node_num the change was observed against.
  final int nodeNum;

  /// Pubkey that was previously bound to this node_num, or null when
  /// this is the first time a pubkey was ever observed (backfill events
  /// do NOT generate change records; this null only appears when an
  /// entry's prior pubkey column itself was NULL at rotation time).
  final Uint8List? previousPubkey;

  /// The newly observed pubkey that replaced [previousPubkey].
  final Uint8List newPubkey;

  /// When the rotation was detected.
  final DateTime timestamp;

  const IdentityChangeRecord({
    required this.changeId,
    required this.nodeNum,
    required this.previousPubkey,
    required this.newPubkey,
    required this.timestamp,
  });

  /// Truncated fingerprint of [previousPubkey] for compact UI display
  /// (first 8 hex chars), or null when no prior pubkey was recorded.
  String? get previousPubkeyFingerprint => _fingerprint(previousPubkey);

  /// Truncated fingerprint of [newPubkey] for compact UI display
  /// (first 8 hex chars).
  String get newPubkeyFingerprint => _fingerprint(newPubkey)!;

  static String? _fingerprint(Uint8List? pk) {
    if (pk == null || pk.isEmpty) return null;
    final buf = StringBuffer();
    final take = pk.length < 4 ? pk.length : 4;
    for (var i = 0; i < take; i++) {
      buf.write(pk[i].toRadixString(16).padLeft(2, '0'));
    }
    return buf.toString();
  }
}

/// Result of merging a single user-editable field.
///
/// Carries the winning value, its timestamp, and whether a conflict
/// was detected (both sides edited within the conflict window).
class _MergeResult<T> {
  final T? value;
  final int? timestamp;
  final bool isConflict;
  final T? losingValue;

  const _MergeResult({
    required this.value,
    required this.timestamp,
    required this.isConflict,
    this.losingValue,
  });
}

/// Aggregate statistics across the entire NodeDex.
///
/// Computed from the full set of NodeDexEntry records to derive
/// explorer titles and summary data for the main screen.
class NodeDexStats {
  /// Total number of unique nodes discovered.
  final int totalNodes;

  /// Total number of distinct regions explored.
  final int totalRegions;

  /// The longest distance ever recorded to any node (meters).
  final double? longestDistance;

  /// Total encounter count across all nodes.
  final int totalEncounters;

  /// The oldest discovery date.
  final DateTime? oldestDiscovery;

  /// The most recent discovery date.
  final DateTime? newestDiscovery;

  /// Number of nodes with each trait.
  final Map<NodeTrait, int> traitDistribution;

  /// Number of nodes with each social tag.
  final Map<NodeSocialTag, int> socialTagDistribution;

  /// Best SNR ever recorded across all nodes.
  final int? bestSnrOverall;

  /// Best RSSI ever recorded across all nodes.
  final int? bestRssiOverall;

  const NodeDexStats({
    this.totalNodes = 0,
    this.totalRegions = 0,
    this.longestDistance,
    this.totalEncounters = 0,
    this.oldestDiscovery,
    this.newestDiscovery,
    this.traitDistribution = const {},
    this.socialTagDistribution = const {},
    this.bestSnrOverall,
    this.bestRssiOverall,
  });

  /// Derive the explorer title from the current stats.
  ExplorerTitle get explorerTitle {
    if (longestDistance != null &&
        longestDistance! > 10000 &&
        totalNodes >= 50) {
      return ExplorerTitle.longRangeRecordHolder;
    }
    if (totalNodes >= 200 && totalRegions >= 5) {
      return ExplorerTitle.meshCartographer;
    }
    if (totalNodes >= 200) {
      return ExplorerTitle.meshVeteran;
    }
    if (totalNodes >= 100) {
      return ExplorerTitle.signalHunter;
    }
    if (totalNodes >= 50) {
      return ExplorerTitle.cartographer;
    }
    if (totalNodes >= 20) {
      return ExplorerTitle.explorer;
    }
    if (totalNodes >= 5) {
      return ExplorerTitle.observer;
    }
    return ExplorerTitle.newcomer;
  }

  /// How many days the user has been exploring.
  int get daysExploring {
    if (oldestDiscovery == null) return 0;
    return DateTime.now().difference(oldestDiscovery!).inDays;
  }
}
