// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

// Pins the phone-to-radio position feed: sendPhonePositionToRadio addresses
// the connected radio itself (never broadcast), so the firmware adopts the
// fix as its own position and its Position config decides what goes over
// the air. sendPosition keeps broadcasting.

import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:socialmesh/core/transport.dart';
import 'package:socialmesh/generated/meshtastic/mesh.pb.dart' as pb;
import 'package:socialmesh/generated/meshtastic/portnums.pbenum.dart' as pn;
import 'package:socialmesh/services/mesh_packet_dedupe_store.dart';
import 'package:socialmesh/services/protocol/protocol_service.dart';

const int _myNodeNum = 0xa6960864;

class _RecordingTransport extends DeviceTransport {
  final StreamController<List<int>> _dataController =
      StreamController<List<int>>.broadcast();
  final StreamController<DeviceConnectionState> _stateController =
      StreamController<DeviceConnectionState>.broadcast();
  final List<List<int>> sentBytes = [];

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
  Stream<DeviceConnectionState> get stateStream => _stateController.stream;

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
    sentBytes.add(List<int>.from(data));
  }

  @override
  Future<int?> readRssi() async => null;

  @override
  Future<void> dispose() async {
    await _dataController.close();
    await _stateController.close();
  }
}

Future<void> _withTempDirectory(Future<void> Function(String path) body) async {
  final tempDir = await Directory.systemTemp.createTemp('phone_position_feed');
  try {
    await body(tempDir.path);
  } finally {
    await tempDir.delete(recursive: true);
  }
}

Future<({ProtocolService protocol, _RecordingTransport transport})> _setup(
  String dir, {
  bool withLocalNode = true,
}) async {
  final dedupeStore = MeshPacketDedupeStore(
    dbPathOverride: p.join(dir, 'dedupe.db'),
  );
  await dedupeStore.init();
  final transport = _RecordingTransport();
  final protocol = ProtocolService(transport, dedupeStore: dedupeStore);

  if (withLocalNode) {
    final frame = pb.FromRadio()
      ..myInfo = (pb.MyNodeInfo()..myNodeNum = _myNodeNum);
    await protocol.handleIncomingPacket(frame.writeToBuffer());
    protocol.debugForceReadinessForTesting(OperationalReadiness.ready);
    // Wait out the boot-time admin chatter so sentBytes only carries the
    // frames under test.
    await Future<void>.delayed(const Duration(milliseconds: 350));
  }
  transport.sentBytes.clear();

  return (protocol: protocol, transport: transport);
}

List<pb.MeshPacket> _positionPackets(List<List<int>> sent) => [
  for (final bytes in sent)
    if (pb.ToRadio.fromBuffer(bytes).hasPacket() &&
        pb.ToRadio.fromBuffer(bytes).packet.decoded.portnum ==
            pn.PortNum.POSITION_APP)
      pb.ToRadio.fromBuffer(bytes).packet,
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  test('feed is addressed to the local radio with fix details', () async {
    await _withTempDirectory((dir) async {
      final setup = await _setup(dir);
      final fixTime = DateTime.utc(2026, 12, 7, 8, 30);
      final before = DateTime.now().millisecondsSinceEpoch ~/ 1000;

      await setup.protocol.sendPhonePositionToRadio(
        latitude: -37.8136,
        longitude: 144.9631,
        altitude: 31,
        fixTime: fixTime,
        groundSpeedKmh: 72,
        groundTrack: 9000000,
      );

      final packets = _positionPackets(setup.transport.sentBytes);
      expect(packets, hasLength(1));
      final packet = packets.single;
      expect(packet.to, _myNodeNum);
      expect(packet.from, _myNodeNum);
      expect(packet.wantAck, isFalse);

      final position = pb.Position.fromBuffer(packet.decoded.payload);
      expect(position.latitudeI, (-37.8136 * 1e7).toInt());
      expect(position.longitudeI, (144.9631 * 1e7).toInt());
      expect(position.altitude, 31);
      expect(position.locationSource, pb.Position_LocSource.LOC_EXTERNAL);
      expect(position.time, greaterThanOrEqualTo(before));
      expect(position.timestamp, fixTime.millisecondsSinceEpoch ~/ 1000);
      expect(position.groundSpeed, 72);
      expect(position.groundTrack, 9000000);

      setup.protocol.stop();
    });
  });

  test('missing speed and track stay unset on the wire', () async {
    await _withTempDirectory((dir) async {
      final setup = await _setup(dir);

      await setup.protocol.sendPhonePositionToRadio(
        latitude: 1.0,
        longitude: 2.0,
      );

      final position = pb.Position.fromBuffer(
        _positionPackets(setup.transport.sentBytes).single.decoded.payload,
      );
      expect(position.hasGroundSpeed(), isFalse);
      expect(position.hasGroundTrack(), isFalse);
      expect(position.hasTimestamp(), isFalse);

      setup.protocol.stop();
    });
  });

  test('a second feed within 5 s is dropped', () async {
    await _withTempDirectory((dir) async {
      final setup = await _setup(dir);

      await setup.protocol.sendPhonePositionToRadio(
        latitude: 1.0,
        longitude: 2.0,
      );
      await setup.protocol.sendPhonePositionToRadio(
        latitude: 1.1,
        longitude: 2.0,
      );

      expect(_positionPackets(setup.transport.sentBytes), hasLength(1));

      setup.protocol.stop();
    });
  });

  test('no feed is sent before the local node is known', () async {
    await _withTempDirectory((dir) async {
      final setup = await _setup(dir, withLocalNode: false);

      await setup.protocol.sendPhonePositionToRadio(
        latitude: 1.0,
        longitude: 2.0,
      );

      expect(_positionPackets(setup.transport.sentBytes), isEmpty);

      setup.protocol.stop();
    });
  });

  test('sendPosition still broadcasts to the mesh', () async {
    await _withTempDirectory((dir) async {
      final setup = await _setup(dir);

      await setup.protocol.sendPosition(
        latitude: 1.0,
        longitude: 2.0,
        altitude: 5,
      );

      final packet = _positionPackets(setup.transport.sentBytes).single;
      expect(packet.to, 0xFFFFFFFF);
      final position = pb.Position.fromBuffer(packet.decoded.payload);
      expect(position.altitude, 5);
      expect(position.hasLocationSource(), isFalse);

      setup.protocol.stop();
    });
  });
}
