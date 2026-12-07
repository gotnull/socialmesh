// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:socialmesh/core/transport.dart';
import 'package:socialmesh/features/settings/position_config_screen.dart';
import 'package:socialmesh/generated/meshtastic/config.pb.dart' as config_pb;
import 'package:socialmesh/generated/meshtastic/config.pbenum.dart'
    as config_pbenum;
import 'package:socialmesh/l10n/app_localizations.dart';
import 'package:socialmesh/models/mesh_models.dart';
import 'package:socialmesh/providers/app_providers.dart';
import 'package:socialmesh/services/protocol/protocol_service.dart';
import 'package:socialmesh/services/storage/storage_service.dart';

// When the phone supplies a GPS-less radio's location, the Broadcast section
// says which limits apply: the radio's own settings (phone-to-radio feed on)
// or the app's 5 minute / 150 m broadcast limits (feed off).

const _myNodeNum = 0x1001;

class _FakeProtocolService extends ProtocolService {
  _FakeProtocolService(this._gpsMode) : super(_FakeTransport());

  final config_pbenum.Config_PositionConfig_GpsMode _gpsMode;
  final StreamController<config_pb.Config_PositionConfig> _ctrl =
      StreamController<config_pb.Config_PositionConfig>.broadcast();

  @override
  config_pb.Config_PositionConfig? get currentPositionConfig =>
      config_pb.Config_PositionConfig()..gpsMode = _gpsMode;

  @override
  Stream<config_pb.Config_PositionConfig> get positionConfigStream =>
      _ctrl.stream;

  // Skip the get-config-from-device branch.
  @override
  bool get isConnected => false;

  Future<void> closeStreams() async {
    await _ctrl.close();
  }
}

class _FakeTransport extends DeviceTransport {
  @override
  TransportType get type => TransportType.ble;

  @override
  bool get requiresFraming => false;

  @override
  bool get requiresWakeSequence => false;

  @override
  TransportReconnectMode get reconnectMode => TransportReconnectMode.scanBased;

  @override
  DeviceConnectionState get state => DeviceConnectionState.disconnected;

  @override
  Stream<DeviceConnectionState> get stateStream => const Stream.empty();

  @override
  Stream<List<int>> get dataStream => const Stream.empty();

  @override
  Stream<DeviceInfo> scan({Duration? timeout, bool scanAll = false}) =>
      const Stream.empty();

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
  Future<void> dispose() async {}
}

class _StaticNodes extends NodesNotifier {
  @override
  Map<int, MeshNode> build() => {
    _myNodeNum: MeshNode(nodeNum: _myNodeNum, longName: 'Local'),
  };
}

class _StaticMyNodeNum extends MyNodeNumNotifier {
  @override
  int? build() => _myNodeNum;
}

Future<void> _pumpScreen(
  WidgetTester tester, {
  required bool providePhoneLocation,
  required bool radioFeed,
  config_pbenum.Config_PositionConfig_GpsMode gpsMode =
      config_pbenum.Config_PositionConfig_GpsMode.NOT_PRESENT,
}) async {
  tester.view.physicalSize = const Size(1080, 6000);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);

  dotenv.loadFromString(
    envString: 'PHONE_POSITION_TO_RADIO_ENABLED=$radioFeed',
  );
  SharedPreferences.setMockInitialValues(<String, Object>{
    'provide_phone_location': providePhoneLocation,
    'provide_phone_location_interval_s': 15,
  });
  final settings = SettingsService();
  await tester.runAsync(settings.init);

  final protocol = _FakeProtocolService(gpsMode);
  addTearDown(protocol.closeStreams);

  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        protocolServiceProvider.overrideWithValue(protocol),
        settingsServiceProvider.overrideWith((ref) async => settings),
        nodesProvider.overrideWith(_StaticNodes.new),
        myNodeNumProvider.overrideWith(_StaticMyNodeNum.new),
      ],
      child: MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        theme: ThemeData.dark(),
        home: const PositionConfigScreen(),
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
  await tester.pump(const Duration(milliseconds: 50));
}

void main() {
  tearDown(
    () => dotenv.loadFromString(
      envString: 'PHONE_POSITION_TO_RADIO_ENABLED=false',
    ),
  );

  testWidgets('feed on: says the radio settings decide, with the interval', (
    tester,
  ) async {
    await _pumpScreen(tester, providePhoneLocation: true, radioFeed: true);

    expect(
      find.textContaining(
        "Your phone supplies this radio's location every 15 seconds.",
      ),
      findsOneWidget,
    );
    expect(find.textContaining('at most every 5 minutes'), findsNothing);
  });

  testWidgets('feed off: names the app broadcast limits', (tester) async {
    await _pumpScreen(tester, providePhoneLocation: true, radioFeed: false);

    expect(
      find.textContaining('SocialMesh broadcasts it at most every 5 minutes'),
      findsOneWidget,
    );
  });

  testWidgets('no note when the phone does not supply location', (
    tester,
  ) async {
    await _pumpScreen(tester, providePhoneLocation: false, radioFeed: true);

    expect(
      find.textContaining("Your phone supplies this radio's location"),
      findsNothing,
    );
  });

  testWidgets('no note when the radio has its own GPS enabled', (tester) async {
    await _pumpScreen(
      tester,
      providePhoneLocation: true,
      radioFeed: true,
      gpsMode: config_pbenum.Config_PositionConfig_GpsMode.ENABLED,
    );

    expect(
      find.textContaining("Your phone supplies this radio's location"),
      findsNothing,
    );
  });
}
