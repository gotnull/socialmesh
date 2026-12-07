// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:socialmesh/core/transport.dart';
import 'package:socialmesh/generated/meshtastic/mesh.pb.dart' as pb;
import 'package:socialmesh/services/mesh_packet_dedupe_store.dart';
import 'package:socialmesh/services/protocol/protocol_service.dart';
import 'package:socialmesh/services/protocol/socialmesh/sm_codec.dart';
import 'package:socialmesh/services/protocol/socialmesh/sm_constants.dart';
import 'package:socialmesh/services/protocol/socialmesh/sm_file_transfer.dart';

class _FakeTransport extends DeviceTransport {
  final StreamController<List<int>> _dataController =
      StreamController<List<int>>.broadcast();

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
  Future<void> send(List<int> data) async {}

  @override
  Future<int?> readRssi() async => null;

  @override
  Future<void> dispose() async {
    await _dataController.close();
  }
}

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

List<int> _offerPacket() {
  final offer = SmFileOffer(
    fileId: generateFileId(),
    filename: 'note.txt',
    mimeType: 'text/plain',
    totalBytes: 400,
    chunkSize: 200,
    chunkCount: 2,
    sha256Hash: Uint8List.fromList(List.generate(32, (i) => i)),
    createdAt: 1700000000,
    expiresAt: 1700086400,
  );
  final packet = pb.MeshPacket()
    ..from = 0x00000042
    ..to = 0xFFFFFFFF
    ..id = 0x7777
    ..decoded = _dataWithRawPortnum(
      SmPortnum.fileTransfer,
      SmCodec.encodeFileOffer(offer)!,
    );
  return (pb.FromRadio()..packet = packet).writeToBuffer();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  tearDown(dotenv.clean);

  Future<List<SmFileTransferEvent>> eventsForOffer() async {
    final dir = await Directory.systemTemp.createTemp('ft_flag_ingress');
    final dedupeStore = MeshPacketDedupeStore(
      dbPathOverride: p.join(dir.path, 'dedupe.db'),
    );
    await dedupeStore.init();
    final protocol = ProtocolService(
      _FakeTransport(),
      dedupeStore: dedupeStore,
    );
    final events = <SmFileTransferEvent>[];
    final sub = protocol.fileTransferStream.listen(events.add);
    try {
      await protocol.handleIncomingPacket(_offerPacket());
      await Future<void>.delayed(const Duration(milliseconds: 50));
      return events;
    } finally {
      await sub.cancel();
      protocol.stop();
      await dedupeStore.dispose();
      await dir.delete(recursive: true);
    }
  }

  test(
    'with file transfer disabled, inbound offers reach no consumer',
    () async {
      dotenv.loadFromString(envString: 'FILE_TRANSFER_ENABLED=false');
      expect(await eventsForOffer(), isEmpty);
    },
  );

  test('with file transfer unset, inbound offers reach no consumer', () async {
    dotenv.loadFromString(envString: 'OTHER_KEY=1');
    expect(await eventsForOffer(), isEmpty);
  });

  test('with file transfer enabled, inbound offers reach the stream', () async {
    dotenv.loadFromString(envString: 'FILE_TRANSFER_ENABLED=true');
    final events = await eventsForOffer();
    expect(events, hasLength(1));
    expect(events.single.type, SmPacketType.fileOffer);
    expect(events.single.senderNodeNum, 0x00000042);
  });
}
