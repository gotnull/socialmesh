// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

// Channel messages and room posts that queued on the radio while the app
// was disconnected are announced once per conversation when the connect
// drain ends; direct messages, and anything arriving live, notify one by
// one. Drives the real drain against a fake transport and captures what
// reaches the notification plugin.

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:socialmesh/models/meshcore_channel.dart';
import 'package:socialmesh/models/meshcore_contact.dart';
import 'package:socialmesh/providers/meshcore_message_providers.dart';
import 'package:socialmesh/providers/meshcore_providers.dart';
import 'package:socialmesh/services/meshcore/protocol/meshcore_frame.dart';
import 'package:socialmesh/services/meshcore/protocol/meshcore_session.dart';
import 'package:socialmesh/services/notifications/notification_service.dart';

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

MeshCoreContact _contact(String name, int first, int type) => MeshCoreContact(
  publicKey: Uint8List.fromList(List.generate(32, (i) => (first + i) & 0xFF)),
  name: name,
  type: type,
  pathLength: 0,
  path: Uint8List(0),
  lastSeen: DateTime(2026, 11, 29),
);

final _alice = _contact('Alice', 0xA0, MeshCoreAdvType.chat);
final _room = _contact('Hilltop Room', 0xB0, MeshCoreAdvType.room);

class _Roster extends MeshCoreContactsNotifier {
  @override
  MeshCoreContactsState build() => MeshCoreContactsState(
    contacts: [_alice, _room],
    lastRefresh: DateTime(2026),
  );
}

// A channel list still being fetched from the radio when the connect
// drain ends.
class _LoadingChannels extends MeshCoreChannelsNotifier {
  @override
  MeshCoreChannelsState build() => const MeshCoreChannelsState.loading();

  void loaded() => state = MeshCoreChannelsState(
    channels: [MeshCoreChannel(index: 0, name: 'Public', psk: Uint8List(16))],
    lastRefresh: DateTime(2026),
  );
}

var _clock = 1795900000;

Uint8List _u32(int v) =>
    Uint8List(4)..buffer.asByteData().setUint32(0, v, Endian.little);

MeshCoreFrame _channelMessage(int index, String text) => MeshCoreFrame(
  command: 0x08,
  payload: Uint8List.fromList([
    index,
    0xFF,
    0,
    ..._u32(_clock++),
    ...utf8.encode(text),
  ]),
);

MeshCoreFrame _contactMessage(MeshCoreContact from, String text) =>
    MeshCoreFrame(
      command: 0x07,
      payload: Uint8List.fromList([
        ...from.publicKey.sublist(0, 6),
        0xFF,
        0,
        ..._u32(_clock++),
        ...utf8.encode(text),
      ]),
    );

final _noMore = MeshCoreFrame(command: 0x0A, payload: Uint8List(0));
final _msgWaiting = MeshCoreFrame(command: 0x83, payload: Uint8List(0));

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const plugin = MethodChannel('dexterous.com/flutter/local_notifications');
  const badge = MethodChannel('socialmesh/badge');
  final shown = <Map<Object?, Object?>>[];

  setUpAll(() async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    FlutterLocalNotificationsPlatform.instance =
        IOSFlutterLocalNotificationsPlugin();
    binding.defaultBinaryMessenger.setMockMethodCallHandler(plugin, (
      call,
    ) async {
      if (call.method == 'show') {
        shown.add(call.arguments as Map<Object?, Object?>);
      }
      if (call.method == 'initialize' || call.method == 'requestPermissions') {
        return true;
      }
      return null;
    });
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      badge,
      (call) async => null,
    );
    await NotificationService().initialize();
  });

  tearDownAll(() {
    debugDefaultTargetPlatformOverride = null;
    binding.defaultBinaryMessenger.setMockMethodCallHandler(plugin, null);
    binding.defaultBinaryMessenger.setMockMethodCallHandler(badge, null);
  });

  late _Transport transport;
  late ProviderContainer container;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await NotificationService().clearBadge();
    shown.clear();
    transport = _Transport();
    container = ProviderContainer(
      overrides: [
        meshCoreSessionProvider.overrideWithValue(MeshCoreSession(transport)),
        meshCoreContactsProvider.overrideWith(_Roster.new),
      ],
    );
  });

  tearDown(() async {
    container.dispose();
    await transport.close();
  });

  Future<void> settle() =>
      Future<void>.delayed(const Duration(milliseconds: 5));

  // Answers each sync command of a running drain with the next frame,
  // then NO_MORE.
  Future<void> answerDrain(List<MeshCoreFrame> frames) async {
    for (final frame in frames) {
      await settle();
      transport.receive(frame);
    }
    await settle();
    transport.receive(_noMore);
    await settle();
  }

  List<(String?, String?)> titlesAndBodies() => [
    for (final s in shown) (s['title'] as String?, s['body'] as String?),
  ];

  test('the connect drain announces channel and room backlog once each, '
      'and every direct message on its own', () async {
    container.read(meshCoreConversationsProvider);
    await answerDrain([
      _channelMessage(0, 'Bob: one'),
      _contactMessage(_alice, 'first DM'),
      _channelMessage(0, 'Bob: two'),
      _contactMessage(_room, 'post one'),
      _channelMessage(1, 'Carol: alone'),
      _contactMessage(_alice, 'second DM'),
      _contactMessage(_room, 'post two'),
      _channelMessage(0, 'Bob: three'),
    ]);

    final calls = titlesAndBodies();
    // The two direct messages, as they arrived.
    expect(calls.where((c) => c.$2 == 'first DM'), hasLength(1));
    expect(calls.where((c) => c.$2 == 'second DM'), hasLength(1));
    // One per conversation for the rest.
    expect(
      calls,
      containsAll([
        ('Channel', '3 messages received while disconnected'),
        ('Hilltop Room', '2 messages received while disconnected'),
        ('Carol in Channel', 'alone'),
      ]),
    );
    expect(calls, hasLength(5));
  });

  test('live channel messages still notify one by one', () async {
    container.read(meshCoreConversationsProvider);
    await answerDrain(const []);
    expect(shown, isEmpty);

    transport.receive(_msgWaiting);
    await answerDrain([
      _channelMessage(0, 'Bob: live one'),
      _channelMessage(0, 'Bob: live two'),
    ]);

    expect(titlesAndBodies(), [
      ('Bob in Channel', 'live one'),
      ('Bob in Channel', 'live two'),
    ]);
  });

  test('the summary waits for the channel list to name the channel', () async {
    final loading = ProviderContainer(
      overrides: [
        meshCoreSessionProvider.overrideWithValue(MeshCoreSession(transport)),
        meshCoreContactsProvider.overrideWith(_Roster.new),
        meshCoreChannelsProvider.overrideWith(_LoadingChannels.new),
      ],
    );
    addTearDown(loading.dispose);
    final channels =
        loading.read(meshCoreChannelsProvider.notifier) as _LoadingChannels;
    loading.read(meshCoreConversationsProvider);
    await answerDrain([
      _channelMessage(0, 'Bob: one'),
      _channelMessage(0, 'Bob: two'),
    ]);
    expect(shown, isEmpty);

    channels.loaded();
    await settle();
    expect(titlesAndBodies(), [
      ('Public', '2 messages received while disconnected'),
    ]);
  });
}
