// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

// MeshCore delivery status is recorded per message by the conversation's
// history, not by the chat screen: a send confirmation (0x82) marks only
// the message whose RESP_CODE_SENT carried its ack hash, the result is
// saved with no screen open, and statuses never move backwards.

import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:socialmesh/core/meshcore_constants.dart';
import 'package:socialmesh/providers/meshcore_message_providers.dart';
import 'package:socialmesh/providers/meshcore_providers.dart';
import 'package:socialmesh/services/meshcore/protocol/meshcore_frame.dart';
import 'package:socialmesh/services/meshcore/routing/meshcore_send_confirmation_router.dart';
import 'package:socialmesh/services/meshcore/storage/meshcore_message_store.dart';

const String _contactHex =
    'aaaaaaaa00112233445566778899aabbccddeeff00112233445566778899aabb';
const _key = MeshCoreChatContactKey(_contactHex);

const _ackOlder = 0x11223344;
const _ackNewer = 0x55667788;

// RESP_CODE_SENT payload: [is_flood][ack u32 LE][est_timeout_ms u32 LE].
Uint8List _sentReply(int ackHash, {int timeoutMs = 5000}) {
  final payload = Uint8List(9);
  final bd = payload.buffer.asByteData();
  bd.setUint8(0, 0);
  bd.setUint32(1, ackHash, Endian.little);
  bd.setUint32(5, timeoutMs, Endian.little);
  return payload;
}

MeshCoreFrame _confirmed(int ackHash) {
  final payload = Uint8List(8);
  payload.buffer.asByteData()
    ..setUint32(0, ackHash, Endian.little)
    ..setUint32(4, 1200, Endian.little);
  return MeshCoreFrame(
    command: MeshCorePushCodes.sendConfirmed,
    payload: payload,
  );
}

MeshCoreStoredMessage _stored(String id, int minute) => MeshCoreStoredMessage(
  id: id,
  senderKey: Uint8List(32),
  text: id,
  timestamp: DateTime.utc(2026, 12, 11, 9, minute),
  isOutgoing: true,
  status: MeshCoreMessageStatus.sent,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late StreamController<MeshCoreFrame> frames;
  late MeshCoreSendConfirmationRouter router;
  late ProviderContainer container;
  late MeshCoreMessageStore store;

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    store = MeshCoreMessageStore();
    await store.init();
    await store.addContactMessage(_contactHex, _stored('older', 1));
    await store.addContactMessage(_contactHex, _stored('newer', 2));

    frames = StreamController<MeshCoreFrame>.broadcast();
    router = MeshCoreSendConfirmationRouter(frameStream: frames.stream);
    container = ProviderContainer(
      overrides: [
        meshCoreSendConfirmationRouterProvider.overrideWithValue(router),
      ],
    );
    await container
        .read(meshCoreChatHistoryProvider(_key).notifier)
        .loadInitial();
  });

  tearDown(() async {
    container.dispose();
    await router.dispose();
    await frames.close();
  });

  MeshCoreMessageDeliveryStatus windowStatus(String id) => container
      .read(meshCoreChatHistoryProvider(_key))
      .messages
      .firstWhere((m) => m.id == id)
      .status;

  Future<MeshCoreMessageStatus> storedStatus(String id) async =>
      (await store.loadContactMessages(_contactHex))
          .firstWhere((m) => m.id == id)
          .status;

  test('a confirmation marks only the message it belongs to, even when a '
      'newer message is still waiting', () async {
    final history = container.read(meshCoreChatHistoryProvider(_key).notifier);
    final olderDone = history.trackDelivery(
      id: 'older',
      sentReply: _sentReply(_ackOlder),
    );
    unawaited(
      history.trackDelivery(id: 'newer', sentReply: _sentReply(_ackNewer)),
    );

    frames.add(_confirmed(_ackOlder));
    await olderDone;

    expect(windowStatus('older'), MeshCoreMessageDeliveryStatus.delivered);
    expect(windowStatus('newer'), MeshCoreMessageDeliveryStatus.sent);
    expect(await storedStatus('older'), MeshCoreMessageStatus.delivered);
    expect(await storedStatus('newer'), MeshCoreMessageStatus.sent);
  });

  test('a confirmation for an unknown ack hash marks nothing', () async {
    final history = container.read(meshCoreChatHistoryProvider(_key).notifier);
    final done = history.trackDelivery(
      id: 'newer',
      sentReply: _sentReply(_ackNewer, timeoutMs: 50),
    );
    frames.add(_confirmed(0xdeadbeef));
    await done;
    expect(windowStatus('newer'), MeshCoreMessageDeliveryStatus.sent);
    expect(await storedStatus('newer'), MeshCoreMessageStatus.sent);
  });

  test('the delivered status is saved with no chat screen open', () async {
    final history = container.read(meshCoreChatHistoryProvider(_key).notifier);
    final done = history.trackDelivery(
      id: 'newer',
      sentReply: _sentReply(_ackNewer),
    );
    frames.add(_confirmed(_ackNewer));
    await done;
    expect(await storedStatus('newer'), MeshCoreMessageStatus.delivered);
  });

  test('a late failure never undoes a delivered message, on screen or on '
      'disk', () async {
    final history = container.read(meshCoreChatHistoryProvider(_key).notifier);
    await history.moveOutgoingStatus(
      'older',
      MeshCoreMessageDeliveryStatus.delivered,
    );
    await history.moveOutgoingStatus(
      'older',
      MeshCoreMessageDeliveryStatus.failed,
    );
    expect(windowStatus('older'), MeshCoreMessageDeliveryStatus.delivered);
    expect(await storedStatus('older'), MeshCoreMessageStatus.delivered);
  });

  test('the sent reply is read at its documented offsets', () {
    final ack = meshCoreSentAck(_sentReply(_ackOlder, timeoutMs: 7300));
    expect(ack?.ackHash, _ackOlder);
    expect(ack?.estimatedTimeout, const Duration(milliseconds: 7300));
    expect(meshCoreSentAck(Uint8List(8)), isNull);
  });
}
