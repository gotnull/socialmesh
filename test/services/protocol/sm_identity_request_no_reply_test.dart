// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:socialmesh/core/transport.dart';
import 'package:socialmesh/generated/meshtastic/mesh.pb.dart' as pb;
import 'package:socialmesh/services/mesh_packet_dedupe_store.dart';
import 'package:socialmesh/services/protocol/protocol_service.dart';
import 'package:socialmesh/services/protocol/socialmesh/sm_codec.dart';
import 'package:socialmesh/services/protocol/socialmesh/sm_constants.dart';
import 'package:socialmesh/services/protocol/socialmesh/sm_identity.dart';

class _RecordingTransport extends DeviceTransport {
  final StreamController<List<int>> _dataController =
      StreamController<List<int>>.broadcast();
  final List<List<int>> sent = [];

  @override
  TransportType get type => TransportType.ble;

  @override
  bool get requiresFraming => false;

  @override
  bool get requiresWakeSequence => false;

  @override
  TransportReconnectMode get reconnectMode => TransportReconnectMode.scanBased;

  @override
  DeviceConnectionState get state => DeviceConnectionState.connected;

  @override
  Stream<DeviceConnectionState> get stateStream =>
      const Stream<DeviceConnectionState>.empty();

  @override
  Stream<List<int>> get dataStream => _dataController.stream;

  @override
  Stream<DeviceInfo> scan({Duration? timeout, bool scanAll = false}) =>
      const Stream<DeviceInfo>.empty();

  @override
  Future<void> connect(DeviceInfo device) async {}

  @override
  Future<void> disconnect() async {}

  @override
  Future<void> enableNotifications() async {}

  @override
  Future<void> pollOnce() async {}

  @override
  Future<void> send(List<int> data) async {
    sent.add(List<int>.of(data));
  }

  @override
  Future<int?> readRssi() async => null;

  @override
  Future<void> dispose() async {
    await _dataController.close();
  }
}

const int _localNode = 0x0A0B0C0D;
const int _requester = 0x00000010;

pb.Data _dataWithRawPortnum(int portnum, List<int> payload) {
  final data = pb.Data()..payload = payload;
  // Field 1 (portnum), wire type 0 (varint).
  final bytes = <int>[0x08];
  var v = portnum;
  while (v > 0x7F) {
    bytes.add((v & 0x7F) | 0x80);
    v >>= 7;
  }
  bytes.add(v & 0x7F);
  data.mergeFromBuffer(bytes);
  return data;
}

List<int> _identityPacket({required int from, required SmIdentity identity}) {
  final encoded = SmCodec.encodeIdentity(identity)!;
  final packet = pb.MeshPacket()
    ..from = from
    ..to = 0xFFFFFFFF
    ..id = 0x5151
    ..decoded = _dataWithRawPortnum(SmPortnum.identity, encoded);
  return (pb.FromRadio()..packet = packet).writeToBuffer();
}

/// Packets the app handed to the radio that are addressed to [node].
Iterable<pb.MeshPacket> _sentTo(_RecordingTransport t, int node) => t.sent
    .map(pb.ToRadio.fromBuffer)
    .where((r) => r.hasPacket() && r.packet.to == node)
    .map((r) => r.packet);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  Future<void> withProtocol(
    Future<void> Function(ProtocolService protocol, _RecordingTransport t) body,
  ) async {
    final dir = await Directory.systemTemp.createTemp('sm_identity_no_reply');
    final dedupeStore = MeshPacketDedupeStore(
      dbPathOverride: p.join(dir.path, 'dedupe.db'),
    );
    await dedupeStore.init();
    final transport = _RecordingTransport();
    final protocol = ProtocolService(transport, dedupeStore: dedupeStore);
    try {
      await protocol.handleIncomingPacket(
        (pb.FromRadio()..myInfo = (pb.MyNodeInfo()..myNodeNum = _localNode))
            .writeToBuffer(),
      );
      transport.sent.clear();
      await body(protocol, transport);
    } finally {
      protocol.stop();
      await dedupeStore.dispose();
      await dir.delete(recursive: true);
    }
  }

  test('an inbound SM_IDENTITY request produces no transmission', () async {
    await withProtocol((protocol, transport) async {
      await protocol.handleIncomingPacket(
        _identityPacket(
          from: _requester,
          identity: SmIdentity(
            sigilHash: SmIdentity.computeSigilHash(_requester),
            isRequest: true,
          ),
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 50));

      expect(_sentTo(transport, _requester), isEmpty);
    });
  });

  test(
    'requests from many claimed node numbers produce no transmission',
    () async {
      await withProtocol((protocol, transport) async {
        for (var node = 0x100; node < 0x110; node++) {
          await protocol.handleIncomingPacket(
            _identityPacket(
              from: node,
              identity: SmIdentity(
                sigilHash: SmIdentity.computeSigilHash(node),
                isRequest: true,
              ),
            ),
          );
        }
        await Future<void>.delayed(const Duration(milliseconds: 50));

        final replies = transport.sent
            .map(pb.ToRadio.fromBuffer)
            .where((r) => r.hasPacket() && r.packet.to >= 0x100)
            .where((r) => r.packet.to < 0x110);
        expect(replies, isEmpty);
      });
    },
  );

  test(
    'an inbound SM_IDENTITY response still reaches the update callback',
    () async {
      await withProtocol((protocol, transport) async {
        final updates = <int>[];
        protocol.onSmIdentityUpdate =
            ({required nodeNum, required identity, required hashValid}) {
              updates.add(nodeNum);
              expect(hashValid, isTrue);
            };

        await protocol.handleIncomingPacket(
          _identityPacket(
            from: _requester,
            identity: SmIdentity(
              sigilHash: SmIdentity.computeSigilHash(_requester),
              isResponse: true,
            ),
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 50));

        expect(updates, equals([_requester]));
        expect(_sentTo(transport, _requester), isEmpty);
      });
    },
  );
}
