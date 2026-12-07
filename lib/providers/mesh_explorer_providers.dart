// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

// Riverpod providers for services shared nearby and the unseen-people
// badge. The Handshake screen's Shared nearby section reads
// [meshExplorerServicesProvider]; the drawer badge reads
// [newMeshPeerCountProvider].

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/constants.dart';
import '../features/mesh_services/models/mesh_service_template.dart';
import '../services/protocol/sip/mrrp_types.dart';
import 'mrrp_providers.dart';

/// Whether services shared nearby are listed: the mesh services feature
/// flag, the one flag that governs sharing services.
final sharedNearbyEnabledProvider = Provider<bool>((ref) {
  return AppFeatureFlags.isMeshServicesEnabled;
});

/// A single service entry shared by someone nearby.
///
/// Each entry represents one distinct service instance from one peer.
/// For user-created services (all sharing [kMeshServicesInstanceServiceId]),
/// each active instance with unique metadata appears as a separate entry.
class MeshExplorerServiceInfo {
  /// Number of peers advertising this exact service instance.
  final int peerCount;

  /// User-provided display title decoded from SERVICE_ADVERT.
  /// Null when no metadata is present (built-in services typically have none).
  final String? metadata;

  /// Canonical capability for user-created mesh services, if available.
  final MeshServiceType? canonicalType;

  /// Optional preset flavor for user-created mesh services.
  final MeshServicePresetId? presetId;

  /// The MRRP service ID.
  final int serviceId;

  /// Node ID of the first peer advertising this service (for tap routing).
  final int nodeId;

  /// When this service was last advertised (for freshness display).
  final DateTime cachedAt;

  const MeshExplorerServiceInfo({
    required this.peerCount,
    required this.serviceId,
    required this.nodeId,
    required this.cachedAt,
    this.metadata,
    this.canonicalType,
    this.presetId,
  });
}

/// Service instances across all nearby peers.
///
/// Returns a list of service entries. User-created services (which share
/// a single MRRP service ID) are expanded into separate entries per
/// instance based on their metadata (title).
final meshExplorerServicesProvider = Provider<List<MeshExplorerServiceInfo>>((
  ref,
) {
  final enabled = ref.watch(sharedNearbyEnabledProvider);
  if (!enabled) return const [];

  ref.watch(mrrpAdvertEpochProvider);
  final cachedServices = ref.watch(mrrpCachedServicesProvider);

  final entries = <MeshExplorerServiceInfo>[];

  for (final entry in cachedServices.entries) {
    final nodeId = entry.key;
    for (final service in entry.value) {
      if (!_isPublicService(
        service.descriptor.serviceId,
        service.descriptor.serviceFlags,
      )) {
        continue;
      }

      String? metadata;
      MeshServiceType? canonicalType;
      MeshServicePresetId? presetId;
      if (service.descriptor.metadata.isNotEmpty) {
        final decoded = MeshServiceAdvertMetadata.decode(
          service.descriptor.metadata,
        );
        metadata = decoded.title.isEmpty ? null : decoded.title;
        canonicalType = decoded.canonicalType;
        presetId = decoded.presetId;
      }

      entries.add(
        MeshExplorerServiceInfo(
          peerCount: 1,
          serviceId: service.descriptor.serviceId,
          nodeId: nodeId,
          cachedAt: service.cachedAt,
          metadata: metadata,
          canonicalType: canonicalType,
          presetId: presetId,
        ),
      );
    }
  }

  // Sort by freshness (most recent first).
  entries.sort((a, b) => b.cachedAt.compareTo(a.cachedAt));

  return entries;
});

// ---------------------------------------------------------------------------
// Internal helpers
// ---------------------------------------------------------------------------

/// Check if a service should appear in public UI.
///
/// Only services with the [MrrpServiceFlags.userVisible] flag AND without
/// the [MrrpServiceFlags.testOnly] flag are shown. Built-in protocol
/// services (meetup, profile, board, incident) are infrastructure and
/// should NOT be marked userVisible.
bool _isPublicService(int serviceId, int serviceFlags) {
  if (serviceFlags & MrrpServiceFlags.testOnly != 0) return false;
  if (serviceFlags & MrrpServiceFlags.userVisible == 0) return false;
  return true;
}

// ---------------------------------------------------------------------------
// New-peer badge counter
// ---------------------------------------------------------------------------

/// Tracks the count of newly discovered people the user has not yet seen
/// in Handshake. Drives the hamburger badge and the Handshake drawer item
/// badge; cleared when Handshake opens.
class NewMeshPeerCountNotifier extends Notifier<int> {
  @override
  int build() => 0;

  void bump() => state = state + 1;
  void clear() => state = 0;
}

final newMeshPeerCountProvider =
    NotifierProvider<NewMeshPeerCountNotifier, int>(
      NewMeshPeerCountNotifier.new,
    );
