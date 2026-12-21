// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

// The link-state providers follow whichever radio is actually connected.
// Switching from a MeshCore radio to a Meshtastic radio, or back, in one
// app session must update every one of them without a restart. The saved
// protocol in SharedPreferences changes during the switch but notifies
// nobody, so it cannot be what these providers branch on.

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:socialmesh/core/transport.dart';
import 'package:socialmesh/models/mesh_device.dart';
import 'package:socialmesh/providers/app_providers.dart';
import 'package:socialmesh/providers/meshcore_providers.dart';
import 'package:socialmesh/services/meshcore/connection_coordinator.dart';
import 'package:socialmesh/services/protocol/protocol_service.dart';
import 'package:socialmesh/services/storage/storage_service.dart';

class _SwitchableTransport extends DeviceTransport {
  final _stateController = StreamController<DeviceConnectionState>.broadcast();
  final _dataController = StreamController<List<int>>.broadcast();
  DeviceConnectionState _state = DeviceConnectionState.disconnected;

  void announce(DeviceConnectionState next) {
    _state = next;
    _stateController.add(next);
  }

  @override
  TransportType get type => TransportType.ble;

  @override
  bool get isConnected => _state == DeviceConnectionState.connected;

  @override
  DeviceConnectionState get state => _state;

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
  Future<void> send(List<int> data) async {}

  @override
  Future<void> enableNotifications() async {}

  @override
  Future<void> pollOnce() async {}

  @override
  Future<int?> readRssi() async => null;

  @override
  bool get requiresFraming => false;

  @override
  bool get requiresWakeSequence => false;

  @override
  String? get bleModelNumber => null;

  @override
  String? get bleManufacturerName => null;

  @override
  Future<void> dispose() async {
    await _stateController.close();
    await _dataController.close();
  }
}

class _SwitchableCoordinator implements ConnectionCoordinator {
  final _states = StreamController<MeshConnectionState>.broadcast();
  MeshConnectionState _state = MeshConnectionState.disconnected;

  void announce(MeshConnectionState next) {
    _state = next;
    _states.add(next);
  }

  Future<void> close() => _states.close();

  @override
  bool get isConnected => _state == MeshConnectionState.connected;

  @override
  bool get isConnecting => _state == MeshConnectionState.connecting;

  @override
  MeshDeviceInfo? get deviceInfo => isConnected
      ? MeshDeviceInfo(
          protocolType: MeshProtocolType.meshcore,
          displayName: 'WisMeshCore',
          nodeId: '96458BE0',
        )
      : null;

  @override
  Stream<MeshConnectionState> get stateStream => _states.stream;

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _StubProtocol implements ProtocolService {
  final _readinessController = StreamController<OperationalReadiness>.broadcast(
    sync: true,
  );

  @override
  Stream<OperationalReadiness> get readinessStream =>
      _readinessController.stream;

  void announce(OperationalReadiness state) => _readinessController.add(state);

  @override
  Future<void> dispose() async {
    await _readinessController.close();
  }

  @override
  noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Session {
  _Session(this.container, this.settings, this.transport, this.coordinator);

  final ProviderContainer container;
  final SettingsService settings;
  final _SwitchableTransport transport;
  final _SwitchableCoordinator coordinator;

  bool get linkConnected => container.read(isLinkConnectedProvider);
  bool get linkConnecting => container.read(isLinkConnectingProvider);
  MeshtasticBannerState get banner =>
      container.read(meshtasticBannerStateProvider);
  DeviceConnectionState get unified =>
      container.read(unifiedConnectionStateProvider);
}

// Stream events reach StreamProviders, and through them the derived
// providers, a few event-loop turns after they are added.
Future<void> _settle() async {
  for (var i = 0; i < 5; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

Future<_Session> _boot({
  required String savedProtocol,
  required String savedDeviceId,
  required _StubProtocol protocol,
}) async {
  SharedPreferences.setMockInitialValues({
    'last_device_id': savedDeviceId,
    'last_device_type': 'ble',
    'last_device_protocol': savedProtocol,
  });
  final settings = SettingsService();
  await settings.init();
  final transport = _SwitchableTransport();
  final coordinator = _SwitchableCoordinator();
  addTearDown(transport.dispose);
  addTearDown(coordinator.close);
  addTearDown(protocol.dispose);

  final container = ProviderContainer(
    overrides: [
      settingsServiceProvider.overrideWithValue(AsyncValue.data(settings)),
      connectionCoordinatorProvider.overrideWithValue(coordinator),
      transportProvider.overrideWithValue(transport),
      protocolServiceProvider.overrideWithValue(protocol),
    ],
  );
  addTearDown(container.dispose);

  // The app keeps these mounted for its whole life (resume logic, MQTT
  // proxy, status banner, mesh health).
  container.listen(isLinkConnectedProvider, (_, _) {});
  container.listen(isLinkConnectingProvider, (_, _) {});
  container.listen(meshtasticBannerStateProvider, (_, _) {});
  container.listen(unifiedConnectionStateProvider, (_, _) {});
  await _settle();

  return _Session(container, settings, transport, coordinator);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('switching from MeshCore to Meshtastic updates the link state '
      'without a restart', () async {
    final protocol = _StubProtocol();
    final s = await _boot(
      savedProtocol: 'meshcore',
      savedDeviceId: 'wismeshcore',
      protocol: protocol,
    );

    s.coordinator.announce(MeshConnectionState.connected);
    await _settle();
    expect(s.linkConnected, isTrue);
    expect(s.linkConnecting, isFalse);
    expect(s.unified, DeviceConnectionState.connected);
    expect(s.banner, MeshtasticBannerState.passthrough);

    s.coordinator.announce(MeshConnectionState.disconnected);
    await _settle();
    expect(s.linkConnected, isFalse);
    expect(s.unified, DeviceConnectionState.disconnected);
    expect(s.banner, MeshtasticBannerState.passthrough);

    await s.settings.setLastDevice(
      'b702',
      'ble',
      deviceName: 'Meshtastic b702',
      protocol: 'meshtastic',
    );
    s.transport.announce(DeviceConnectionState.connecting);
    await _settle();
    expect(s.linkConnecting, isTrue);
    expect(s.linkConnected, isFalse);
    expect(s.unified, DeviceConnectionState.connecting);

    s.transport.announce(DeviceConnectionState.connected);
    protocol.announce(OperationalReadiness.handshakePhase1);
    await _settle();
    expect(s.linkConnected, isTrue);
    expect(s.linkConnecting, isFalse);
    expect(s.unified, DeviceConnectionState.connected);
    expect(s.banner, MeshtasticBannerState.configuring);

    protocol.announce(OperationalReadiness.ready);
    await _settle();
    expect(s.banner, MeshtasticBannerState.passthrough);
  });

  test('switching from Meshtastic to MeshCore updates the link state '
      'without a restart', () async {
    final protocol = _StubProtocol();
    final s = await _boot(
      savedProtocol: 'meshtastic',
      savedDeviceId: 'b702',
      protocol: protocol,
    );

    s.transport.announce(DeviceConnectionState.connected);
    protocol.announce(OperationalReadiness.degraded);
    await _settle();
    expect(s.linkConnected, isTrue);
    expect(s.unified, DeviceConnectionState.connected);
    expect(s.banner, MeshtasticBannerState.recovering);

    s.transport.announce(DeviceConnectionState.disconnected);
    await _settle();
    expect(s.linkConnected, isFalse);
    expect(s.unified, DeviceConnectionState.disconnected);

    await s.settings.setLastDevice(
      'wismeshcore',
      'ble',
      deviceName: 'WisMeshCore',
      protocol: 'meshcore',
    );
    s.coordinator.announce(MeshConnectionState.connecting);
    await _settle();
    expect(s.linkConnecting, isTrue);
    expect(s.linkConnected, isFalse);
    expect(s.unified, DeviceConnectionState.connecting);

    // The Meshtastic protocol service still holds its last readiness;
    // it must not drive the banner while MeshCore is the active radio.
    s.coordinator.announce(MeshConnectionState.connected);
    await _settle();
    expect(s.linkConnected, isTrue);
    expect(s.linkConnecting, isFalse);
    expect(s.unified, DeviceConnectionState.connected);
    expect(s.banner, MeshtasticBannerState.passthrough);
  });
}
