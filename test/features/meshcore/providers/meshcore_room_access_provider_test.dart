// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:socialmesh/core/meshcore_constants.dart';
import 'package:socialmesh/features/meshcore/providers/meshcore_room_access_provider.dart';
import 'package:socialmesh/models/meshcore_contact.dart';
import 'package:socialmesh/providers/meshcore_providers.dart';
import 'package:socialmesh/services/meshcore/protocol/meshcore_frame.dart';
import 'package:socialmesh/services/meshcore/protocol/meshcore_session.dart';
import 'package:socialmesh/services/storage/storage_service.dart';

class _RecordingTransport implements MeshCoreTransport {
  final StreamController<Uint8List> _rx =
      StreamController<Uint8List>.broadcast();
  final List<Uint8List> sent = [];
  bool _connected = true;

  @override
  Stream<Uint8List> get rawRxStream => _rx.stream;

  @override
  Future<void> sendRaw(Uint8List data) async {
    sent.add(Uint8List.fromList(data));
  }

  @override
  bool get isConnected => _connected;

  void inject(Uint8List bytes) => _rx.add(bytes);

  Future<void> dispose() async {
    _connected = false;
    await _rx.close();
  }
}

final _roomKey = Uint8List.fromList(List<int>.generate(32, (i) => 0x40 + i));

final _room = MeshCoreContact(
  publicKey: _roomKey,
  name: 'Room',
  type: MeshCoreAdvType.room,
  pathLength: 0,
  path: Uint8List(0),
  lastSeen: DateTime(2026, 12, 17),
);

Uint8List _loginSuccess({required int permissions, int flag = 0}) {
  final payload = Uint8List(13);
  payload[0] = flag;
  payload.setRange(1, 7, _roomKey);
  payload[11] = permissions;
  return MeshCoreFrame(
    command: MeshCorePushCodes.loginSuccess,
    payload: payload,
  ).toBytes();
}

Uint8List _loginFail() {
  final payload = Uint8List(7);
  payload.setRange(1, 7, _roomKey);
  return MeshCoreFrame(
    command: MeshCorePushCodes.loginFail,
    payload: payload,
  ).toBytes();
}

String _sentPassword(Uint8List frame) {
  final payload = MeshCoreFrame.fromBytes(frame).payload;
  return utf8.decode(payload.sublist(32, payload.length - 1));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _RecordingTransport tx;
  late MeshCoreSession session;
  late ProviderContainer container;
  final storage = SecureStorageService();

  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    tx = _RecordingTransport();
    session = MeshCoreSession(tx);
    container = ProviderContainer(
      overrides: [meshCoreSessionProvider.overrideWithValue(session)],
    );
    container.read(meshCoreRoomAccessProvider);
  });

  tearDown(() async {
    container.dispose();
    session.dispose();
    await tx.dispose();
  });

  MeshCoreRoomAccessNotifier notifier() =>
      container.read(meshCoreRoomAccessProvider.notifier);

  MeshCoreRoomAccess? access() =>
      container.read(meshCoreRoomAccessProvider)[_room.publicKeyHex];

  Future<void> answer(Uint8List reply) async {
    await Future<void>.delayed(Duration.zero);
    tx.inject(reply);
  }

  test('no radio: login returns null and sends nothing', () async {
    final c = ProviderContainer(
      overrides: [meshCoreSessionProvider.overrideWithValue(null)],
    );
    addTearDown(c.dispose);
    final result = await c
        .read(meshCoreRoomAccessProvider.notifier)
        .login(_room, 'pw', remember: true);
    expect(result, isNull);
    expect(c.read(meshCoreRoomAccessProvider), isEmpty);
  });

  test('read/write login records access and remembers the password', () async {
    final fut = notifier().login(_room, 'pw', remember: true);
    expect(access(), MeshCoreRoomAccess.joining);
    await answer(_loginSuccess(permissions: 2));
    final result = await fut;

    expect(result!.canPost, isTrue);
    expect(access(), MeshCoreRoomAccess.readWrite);
    expect(await storage.getMeshCoreRoomPassword(_room.publicKeyHex), 'pw');
  });

  test('guest login records read-only access', () async {
    final fut = notifier().login(_room, 'wrong', remember: false);
    await answer(_loginSuccess(permissions: 0, flag: 2));
    await fut;
    expect(access(), MeshCoreRoomAccess.readOnly);
  });

  test('refused login restores the previous state and keeps storage', () async {
    await storage.storeMeshCoreRoomPassword(_room.publicKeyHex, 'old');
    final fut = notifier().login(_room, 'new', remember: true);
    await answer(_loginFail());
    final result = await fut;

    expect(result!.delivered, isFalse);
    expect(access(), isNull);
    expect(await storage.getMeshCoreRoomPassword(_room.publicKeyHex), 'old');
  });

  test('remember false forgets a stored password', () async {
    await storage.storeMeshCoreRoomPassword(_room.publicKeyHex, 'old');
    final fut = notifier().login(_room, 'pw', remember: false);
    await answer(_loginSuccess(permissions: 2));
    await fut;
    expect(await storage.getMeshCoreRoomPassword(_room.publicKeyHex), isNull);
  });

  test('empty password is sent and can be remembered', () async {
    final fut = notifier().login(_room, '', remember: true);
    await answer(_loginSuccess(permissions: 2));
    await fut;
    expect(_sentPassword(tx.sent.single), '');
    expect(await storage.getMeshCoreRoomPassword(_room.publicKeyHex), '');
  });

  test('remembered password: nothing is sent when none is stored', () async {
    await notifier().joinWithRememberedPassword(_room);
    expect(tx.sent, isEmpty);
    expect(access(), isNull);
  });

  test('remembered password logs in once per radio session', () async {
    await storage.storeMeshCoreRoomPassword(_room.publicKeyHex, 'saved');
    final fut = notifier().joinWithRememberedPassword(_room);
    // The keychain read completes before the login frame goes out.
    while (tx.sent.isEmpty) {
      await Future<void>.delayed(Duration.zero);
    }
    tx.inject(_loginSuccess(permissions: 2));
    await fut;

    expect(_sentPassword(tx.sent.single), 'saved');
    expect(access(), MeshCoreRoomAccess.readWrite);

    await notifier().joinWithRememberedPassword(_room);
    expect(tx.sent, hasLength(1));
  });
}
