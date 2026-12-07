// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

/// Cross-feature composition providers that project existing mesh-services
/// and MRRP advert state into views the SIP Hub needs.
///
/// Lives in `lib/providers/` rather than `lib/features/sip/providers/`
/// because it bridges two features (`sip/` and `mesh_services/`). Direct
/// feature→feature imports are banned; this file is the sanctioned
/// composition layer, analogous to [`mesh_explorer_providers.dart`].
///
/// No new subscriptions. No new transport. No protocol change. These
/// providers are pure projections of:
///
/// - [`meshServiceActiveInstancesProvider`] (local services owned by user)
/// - [`mrrpCachedServicesProvider`] (remote peers' advertised services)
///
/// Watched by the SIP Hub "Your Services" section and the peer detail
/// sheet's services section.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../features/mesh_services/models/mesh_service_instance.dart';
import '../features/mesh_services/providers/mesh_service_providers.dart';
import '../services/protocol/sip/mrrp_advert_engine.dart';
import '../services/protocol/sip/mrrp_messages_advert.dart';
import '../services/protocol/sip/mrrp_types.dart';
import 'mrrp_providers.dart';

// ---------------------------------------------------------------------------
// Local services (the user's own published instances)
// ---------------------------------------------------------------------------

/// Summary of the local user's active services. Watched by the SIP Hub
/// "Your Services" section header.
///
/// Emits `AsyncValue<List<MeshServiceInstance>>` - the UI layer handles
/// loading/error gracefully and renders an empty section when the
/// feature is disabled or the list is empty.
final localServicesSummaryProvider = FutureProvider<List<MeshServiceInstance>>((
  ref,
) async {
  // Reuses the authoritative mesh-services provider. No duplicate
  // subscription - this is just a re-surfacing for the SIP Hub UI.
  return ref.watch(meshServiceActiveInstancesProvider.future);
});

/// Count of active local services. Small, cheap scalar for the section
/// header badge. Derived from [localServicesSummaryProvider].
final localServicesCountProvider = Provider<AsyncValue<int>>((ref) {
  return ref
      .watch(localServicesSummaryProvider)
      .whenData((list) => list.length);
});

// ---------------------------------------------------------------------------
// Remote peer services (what this peer advertises to us)
// ---------------------------------------------------------------------------

/// Deduplicated, non-expired, public-only services advertised by a peer,
/// shown on the Handshake peer profile. Empty when the peer advertises
/// nothing or is not in the advert cache yet.
final peerServicesFullProvider = Provider.family<List<MrrpCachedService>, int>((
  ref,
  peerNodeId,
) {
  return _filterPeerServices(ref.watch(mrrpCachedServicesProvider)[peerNodeId]);
});

// ---------------------------------------------------------------------------
// Filtering rules
// ---------------------------------------------------------------------------

/// Apply uniform dedup + expiry + public-only filtering to a peer's
/// raw advert cache. Kept as a pure function so tests can verify the
/// rules independently of the Riverpod graph.
///
/// Insertion order from the advert cache is preserved.
List<MrrpCachedService> _filterPeerServices(List<MrrpCachedService>? raw) {
  if (raw == null || raw.isEmpty) return const <MrrpCachedService>[];
  final seen = <_ServiceKey>{};
  final out = <MrrpCachedService>[];
  for (final entry in raw) {
    if (entry.isExpired) continue;
    if (!_isPublicService(entry.descriptor)) continue;
    final key = _ServiceKey(
      serviceId: entry.descriptor.serviceId,
      versionMajor: entry.descriptor.versionMajor,
      versionMinor: entry.descriptor.versionMinor,
    );
    if (!seen.add(key)) continue;
    out.add(entry);
  }
  return List<MrrpCachedService>.unmodifiable(out);
}

/// A service is "public" (shown in the peer-services view) when its
/// descriptor does NOT mark it invisible / internal-only. Matches the
/// same semantics used by [`mesh_explorer_providers.dart`] so the two
/// surfaces stay consistent.
bool _isPublicService(MrrpAdvertDescriptor d) {
  // Hide ephemeral-only without user-visible flag. Those are plumbing
  // services (echo harness etc.) that users should not see.
  final userVisible =
      (d.serviceFlags & MrrpServiceFlags.userVisible) ==
      MrrpServiceFlags.userVisible;
  return userVisible;
}

class _ServiceKey {
  final int serviceId;
  final int versionMajor;
  final int versionMinor;

  const _ServiceKey({
    required this.serviceId,
    required this.versionMajor,
    required this.versionMinor,
  });

  @override
  bool operator ==(Object other) =>
      other is _ServiceKey &&
      other.serviceId == serviceId &&
      other.versionMajor == versionMajor &&
      other.versionMinor == versionMinor;

  @override
  int get hashCode => Object.hash(serviceId, versionMajor, versionMinor);
}
