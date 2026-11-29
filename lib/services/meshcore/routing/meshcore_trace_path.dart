// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

import 'dart:typed_data';

import '../../../models/meshcore_contact.dart';
import '../protocol/meshcore_messages.dart';

/// A `CMD_SEND_TRACE_PATH` request: the path of hop hashes and the flags
/// byte whose low two bits give the hash width as `1 << path_sz`.
class MeshCoreTraceRequest {
  const MeshCoreTraceRequest({required this.path, required this.flags});

  final Uint8List path;
  final int flags;

  /// Bytes per hop hash.
  int get hashSize => 1 << (flags & 0x03);
}

/// The hops a trace to [target] travels out through, nearest first and
/// ending at [target], each [hashSize] bytes wide: the repeaters on the
/// contact's path (or its forced path), as meshcore-open traces it.
///
/// Trace hashes are 1, 2 or 4 bytes wide; a 3-byte route is traced with
/// 4-byte key prefixes, each hop expanded from a known contact. Returns
/// null when a hop cannot be expanded.
({List<Uint8List> hops, int hashSize})? meshCoreContactTraceRoute({
  required MeshCoreContact target,
  required List<MeshCoreContact> contacts,
}) {
  final Uint8List routeBytes;
  final int hopWidth;
  final override = target.pathOverride;
  if (override != null) {
    // A forced path is entered one byte per hop; forced flood or direct
    // carries no hops.
    routeBytes = override > 0
        ? (target.pathOverrideBytes ?? Uint8List(0))
        : Uint8List(0);
    hopWidth = 1;
  } else if (target.pathLength > 0) {
    routeBytes = target.path;
    hopWidth = target.pathHashSize;
  } else {
    routeBytes = Uint8List(0);
    hopWidth = 1;
  }

  final traceWidth = hopWidth <= 1 ? 1 : (hopWidth == 2 ? 2 : 4);

  final outbound = <Uint8List>[];
  for (var i = 0; i + hopWidth <= routeBytes.length; i += hopWidth) {
    final hop = Uint8List.sublistView(routeBytes, i, i + hopWidth);
    final expanded = hopWidth == traceWidth
        ? Uint8List.fromList(hop)
        : _expandHop(hop, traceWidth, contacts);
    if (expanded == null) return null;
    outbound.add(expanded);
  }

  if (target.publicKey.length < traceWidth) return null;
  final targetHash = Uint8List.fromList(
    target.publicKey.sublist(0, traceWidth),
  );
  if (outbound.isEmpty || !_sameBytes(outbound.last, targetHash)) {
    outbound.add(targetHash);
  }
  return (hops: outbound, hashSize: traceWidth);
}

/// Builds a round-trip trace to [target] along its route
/// ([meshCoreContactTraceRoute]): out through each repeater, to the
/// target, and back through the same repeaters in reverse. Every node on
/// the way must retransmit the trace (`allowPacketForward`), so a chat
/// contact answers only when it repeats packets. Returns null when the
/// route cannot be built.
MeshCoreTraceRequest? buildMeshCoreTraceRequest({
  required MeshCoreContact target,
  required List<MeshCoreContact> contacts,
}) {
  final route = meshCoreContactTraceRoute(target: target, contacts: contacts);
  if (route == null) return null;
  final outbound = route.hops;
  final hops = [
    ...outbound,
    ...outbound.sublist(0, outbound.length - 1).reversed,
  ];
  return MeshCoreTraceRequest(
    path: Uint8List.fromList([for (final h in hops) ...h]),
    flags: _flagsForHashSize(route.hashSize),
  );
}

/// Round trips that walk a route one hop further each time, for finding
/// where a trace along all of [hops] stops: out to `hops[0]` and back,
/// then out to `hops[1]` through `hops[0]` and back, and so on, up to the
/// hop before the last. The first of these with no answer names the hop
/// that did not answer; when all answer, it is the last hop. Stops early
/// at a round trip longer than [kMeshCoreTraceMaxPathBytes].
List<MeshCoreTraceRequest> meshCoreTraceProbeRequests({
  required List<Uint8List> hops,
  required int hashSize,
}) {
  final probes = <MeshCoreTraceRequest>[];
  for (var k = 1; k < hops.length; k++) {
    final request = buildMeshCoreRouteTraceRequest(
      hops: hops.sublist(0, k),
      hashSize: hashSize,
      returnSameWay: true,
    );
    if (request == null) break;
    probes.add(request);
  }
  return probes;
}

/// Hop hash widths a trace can carry, `1 << path_sz` for `path_sz` 0..2.
const List<int> kMeshCoreTraceHashSizes = [1, 2, 4];

/// Bytes a hand-built route of [hopCount] hops occupies in the trace
/// request: each hop once, plus the way back without repeating the far
/// end when [returnSameWay] is set.
int meshCoreRouteTraceBytes({
  required int hopCount,
  required int hashSize,
  required bool returnSameWay,
}) {
  if (hopCount <= 0) return 0;
  return (returnSameWay ? 2 * hopCount - 1 : hopCount) * hashSize;
}

/// Most hops a hand-built route can hold at [hashSize] within
/// [kMeshCoreTraceMaxPathBytes]: 16, 8 and 4 returning the same way at 1,
/// 2 and 4 bytes, and 32, 16 and 8 one way.
int meshCoreRouteTraceMaxHops({
  required int hashSize,
  required bool returnSameWay,
}) {
  final slots = kMeshCoreTraceMaxPathBytes ~/ hashSize;
  return returnSameWay ? (slots + 1) ~/ 2 : slots;
}

/// Builds a trace along a route the user put together by hand: out
/// through [hops] in order and, when [returnSameWay] is set, back through
/// the same repeaters in reverse so the answer retraces the route.
/// Without the return leg the trace ends at the last hop, which the
/// sending radio must then hear directly.
///
/// Every hop must be [hashSize] bytes wide. Returns null for an empty
/// route, an unsupported width, a hop of the wrong width, or a route
/// longer than [kMeshCoreTraceMaxPathBytes].
MeshCoreTraceRequest? buildMeshCoreRouteTraceRequest({
  required List<Uint8List> hops,
  required int hashSize,
  required bool returnSameWay,
}) {
  if (hops.isEmpty || !kMeshCoreTraceHashSizes.contains(hashSize)) {
    return null;
  }
  if (hops.any((h) => h.length != hashSize)) return null;
  final bytes = meshCoreRouteTraceBytes(
    hopCount: hops.length,
    hashSize: hashSize,
    returnSameWay: returnSameWay,
  );
  if (bytes > kMeshCoreTraceMaxPathBytes) return null;
  final sequence = [
    ...hops,
    if (returnSameWay) ...hops.sublist(0, hops.length - 1).reversed,
  ];
  return MeshCoreTraceRequest(
    path: Uint8List.fromList([for (final h in sequence) ...h]),
    flags: _flagsForHashSize(hashSize),
  );
}

/// Known repeaters and room servers whose public key starts with [hash],
/// newest heard first. More than one means the hash is ambiguous at this
/// width.
List<MeshCoreContact> meshCoreTraceHopCandidates(
  List<int> hash,
  List<MeshCoreContact> contacts,
) {
  if (hash.isEmpty) return const [];
  final matches = [
    for (final c in contacts)
      if ((c.isRepeater || c.isRoom) &&
          c.publicKey.length >= hash.length &&
          _sameBytes(Uint8List.sublistView(c.publicKey, 0, hash.length), hash))
        c,
  ]..sort((a, b) => b.lastSeen.compareTo(a.lastSeen));
  return matches;
}

int _flagsForHashSize(int hashSize) =>
    hashSize == 1 ? 0 : (hashSize == 2 ? 1 : 2);

// The full prefix of the newest heard contact whose key starts with [hop].
Uint8List? _expandHop(
  Uint8List hop,
  int width,
  List<MeshCoreContact> contacts,
) {
  MeshCoreContact? best;
  for (final c in contacts) {
    if (c.publicKey.length < width) continue;
    if (!_sameBytes(Uint8List.sublistView(c.publicKey, 0, hop.length), hop)) {
      continue;
    }
    if (best == null || c.lastSeen.isAfter(best.lastSeen)) best = c;
  }
  return best == null
      ? null
      : Uint8List.fromList(best.publicKey.sublist(0, width));
}

bool _sameBytes(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

/// One radio link a trace crossed. [from] and [to] are hop hashes; null is
/// the radio that sent the trace. [snrDb] is how well [to] heard [from].
/// On a trace that came back the same way, each link appears once and
/// [returnSnrDb] is how well [from] heard [to] on the way back.
class MeshCoreTraceLink {
  const MeshCoreTraceLink({
    required this.from,
    required this.to,
    required this.snrDb,
    this.returnSnrDb,
    this.paired = false,
  });

  final Uint8List? from;
  final Uint8List? to;
  final double? snrDb;
  final double? returnSnrDb;

  /// Whether the link was crossed both ways ([returnSnrDb] is the way
  /// back, null only when the firmware left out the final reading).
  final bool paired;
}

/// The links a trace result crossed, with each SNR on the link it was
/// measured on. Repeater `i` records the SNR it heard hop `i` at, so
/// `hops[i].snrDb` belongs to the link from hop `i - 1` (the sending radio
/// for `i == 0`), and `finalSnrDb` to the last hop back into the sending
/// radio.
///
/// A path that reads the same backwards (A, B, C, B, A, as a contact trace
/// or a route that returns the same way sends) is folded so each link
/// shows both directions. Any other path is listed in the order travelled,
/// ending with the leg back to the sending radio.
List<MeshCoreTraceLink> meshCoreTraceLinks(MeshCoreTraceResult result) {
  final hops = result.hops;
  if (hops.isEmpty) return const [];
  final n = hops.length;
  var mirrored = n.isOdd;
  for (var i = 0; mirrored && i < n ~/ 2; i++) {
    mirrored = _sameBytes(hops[i].hash, hops[n - 1 - i].hash);
  }
  if (mirrored) {
    return [
      for (var i = 0; i <= n ~/ 2; i++)
        MeshCoreTraceLink(
          from: i == 0 ? null : hops[i - 1].hash,
          to: hops[i].hash,
          snrDb: hops[i].snrDb,
          // Hop i - 1 hears hop i on the way back at position n - i.
          returnSnrDb: i == 0 ? result.finalSnrDb : hops[n - i].snrDb,
          paired: true,
        ),
    ];
  }
  return [
    for (var i = 0; i < n; i++)
      MeshCoreTraceLink(
        from: i == 0 ? null : hops[i - 1].hash,
        to: hops[i].hash,
        snrDb: hops[i].snrDb,
      ),
    if (result.finalSnrDb != null)
      MeshCoreTraceLink(
        from: hops.last.hash,
        to: null,
        snrDb: result.finalSnrDb,
      ),
  ];
}
