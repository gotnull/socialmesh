// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:socialmesh/core/meshcore_constants.dart';
import 'package:socialmesh/features/meshcore/parsers/meshcore_message_frame_parser.dart';
import 'package:socialmesh/models/meshcore_channel.dart';
import 'package:socialmesh/providers/meshcore_message_providers.dart';
import 'package:socialmesh/providers/meshcore_providers.dart';
import 'package:socialmesh/services/meshcore/protocol/meshcore_frame.dart';
import 'package:socialmesh/services/meshcore/protocol/meshcore_session.dart';

import '../support/meshcore_group_text_packet.dart';

class _Transport implements MeshCoreTransport {
  final _rx = StreamController<Uint8List>.broadcast();

  @override
  Stream<Uint8List> get rawRxStream => _rx.stream;

  @override
  Future<void> sendRaw(Uint8List data) async {}

  @override
  bool get isConnected => true;

  void receive(MeshCoreFrame frame) => _rx.add(frame.toBytes());

  Future<void> close() => _rx.close();
}

final _psk = Uint8List.fromList(List.generate(16, (i) => 0x30 + i));

class _Channels extends MeshCoreChannelsNotifier {
  @override
  MeshCoreChannelsState build() => MeshCoreChannelsState(
    channels: [MeshCoreChannel(index: 3, name: '#test', psk: _psk)],
    lastRefresh: DateTime(2026),
  );
}

const _ts = 1797578000;
const _text = 'BGruenauBot: Pong!';

MeshCoreFrame _logRx(List<int> path) => MeshCoreFrame(
  command: MeshCorePushCodes.logRxData,
  payload: meshCoreLogRxPayload(
    meshCoreGroupTextPacket(
      psk: _psk,
      timestampS: _ts,
      text: _text,
      path: path,
    ),
  ),
);

// The channel message the radio queues: legacy layout
// `[channel][path_len][txt_type][ts u32][text]`.
MeshCoreChannelMessageFrame _channelMessage(int pathLen) {
  final frame = MeshCoreFrame(
    command: MeshCoreResponses.channelMsgRecv,
    payload: Uint8List.fromList([
      3,
      pathLen,
      0,
      ...(Uint8List(4)..buffer.asByteData().setUint32(0, _ts, Endian.little)),
      ...utf8.encode(_text),
    ]),
  );
  return MeshCoreMessageFrameParser.parseChannelMessage(frame).value!;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _Transport transport;
  late ProviderContainer container;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    transport = _Transport();
    container = ProviderContainer(
      overrides: [
        meshCoreSessionProvider.overrideWithValue(MeshCoreSession(transport)),
        meshCoreChannelsProvider.overrideWith(_Channels.new),
      ],
    );
    container.read(meshCoreConversationsProvider);
  });

  tearDown(() async {
    container.dispose();
    await transport.close();
  });

  Future<void> settle() =>
      Future<void>.delayed(const Duration(milliseconds: 5));

  MeshCoreConversationsNotifier notifier() =>
      container.read(meshCoreConversationsProvider.notifier);

  test(
    'a channel message takes the path of the copy the radio received',
    () async {
      transport.receive(_logRx([0x9d, 0xe2, 0x93]));
      await settle();

      final path = notifier().channelPacketPath(_channelMessage(3));
      expect(path, isNotNull);
      expect(path!.bytes, [0x9d, 0xe2, 0x93]);
      expect(path.hashSize, 1);
    },
  );

  test('of several copies, the one with the reported hop count', () async {
    transport.receive(_logRx([0x9d, 0xe2]));
    transport.receive(_logRx([0x11, 0x22, 0x33, 0x44, 0x55]));
    await settle();

    expect(notifier().channelPacketPath(_channelMessage(5))!.bytes, [
      0x11,
      0x22,
      0x33,
      0x44,
      0x55,
    ]);
    expect(notifier().channelPacketPath(_channelMessage(2))!.bytes, [
      0x9d,
      0xe2,
    ]);
  });

  test('no path when no copy was received', () async {
    await settle();
    expect(notifier().channelPacketPath(_channelMessage(3)), isNull);
  });
}
