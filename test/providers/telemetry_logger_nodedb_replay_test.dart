// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

// A connect/reconnect config dump replays NodeDB NodeInfo frames whose
// deviceMetrics are the radio's cached copy - values from before the
// disconnect. Logging those as fresh samples re-charts the old battery
// level at the current wall clock, drawing a spurious flat step on the
// Battery % chart at every reconnect (issue #285). Only live telemetry
// packets may create device-metrics history rows.

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:socialmesh/core/transport.dart';
import 'package:socialmesh/models/mesh_models.dart';
import 'package:socialmesh/models/telemetry_log.dart';
import 'package:socialmesh/providers/app_providers.dart';
import 'package:socialmesh/providers/telemetry_providers.dart';
import 'package:socialmesh/services/protocol/protocol_service.dart';
import 'package:socialmesh/services/storage/telemetry_database.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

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

  final StreamController<DeviceConnectionState> _stateCtrl =
      StreamController<DeviceConnectionState>.broadcast();

  @override
  Stream<DeviceConnectionState> get stateStream => _stateCtrl.stream;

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
  Future<void> dispose() async {
    await _stateCtrl.close();
  }
}

class _TestProtocolService extends ProtocolService {
  _TestProtocolService() : super(_FakeTransport());

  final StreamController<MeshNode> nodeController =
      StreamController<MeshNode>.broadcast();

  @override
  Stream<MeshNode> get nodeStream => nodeController.stream;

  void emit(MeshNode node) => nodeController.add(node);
}

Future<void> _settle() async {
  await Future<void>.delayed(const Duration(milliseconds: 20));
}

// Waits until [nodeNum] has at least [count] device-metric rows, for steps
// that must write one. A fixed short wait can end before the write lands on
// a loaded machine; the deadline still fails a write that never happens.
Future<List<DeviceMetricsLog>> _rowsOnceWritten(
  TelemetryDatabase storage,
  int nodeNum,
  int count,
) async {
  final deadline = DateTime.now().add(const Duration(seconds: 5));
  while (true) {
    final rows = await storage.getDeviceMetrics(nodeNum);
    if (rows.length >= count || DateTime.now().isAfter(deadline)) return rows;
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  test('NodeDB-replayed battery is not logged; live telemetry is', () async {
    SharedPreferences.setMockInitialValues({});

    final storage = TelemetryDatabase(testDbPath: inMemoryDatabasePath);
    await storage.init();

    final protocol = _TestProtocolService();
    final container = ProviderContainer(
      overrides: [
        telemetryStorageProvider.overrideWith((ref) async => storage),
        protocolServiceProvider.overrideWithValue(protocol),
      ],
    );
    addTearDown(container.dispose);
    addTearDown(protocol.nodeController.close);

    // Keep the logger alive and let its build observe the resolved
    // storage future before emitting nodes.
    final subscription = container.listen(telemetryLoggerProvider, (_, _) {});
    addTearDown(subscription.close);
    await container.read(telemetryStorageProvider.future);
    await _settle();
    expect(container.read(telemetryLoggerProvider), isTrue);

    // Reconnect config dump: NodeDB NodeInfo carries the cached
    // pre-disconnect battery. Must not create a history row.
    protocol.emit(
      MeshNode(nodeNum: 42, batteryLevel: 80, deviceMetricsFromNodeDb: true),
    );
    await _settle();
    expect(await storage.getDeviceMetrics(42), isEmpty);

    // Metric values with no sample time did not come from a decoded
    // telemetry packet (a record merged from storage, for instance) and
    // must not create a history row either.
    protocol.emit(
      MeshNode(nodeNum: 42, batteryLevel: 64, voltage: 3.84, uptimeSeconds: 9),
    );
    await _settle();
    expect(await storage.getDeviceMetrics(42), isEmpty);

    // A live device-telemetry packet logs normally, even with the same
    // battery value the replay carried.
    final liveAt = DateTime.now();
    protocol.emit(
      MeshNode(
        nodeNum: 42,
        batteryLevel: 80,
        voltage: 4.1,
        uptimeSeconds: 60,
        metricsTimestamp: liveAt,
      ),
    );
    var rows = await _rowsOnceWritten(storage, 42, 1);
    expect(rows, hasLength(1));
    expect(rows.single.batteryLevel, 80);

    // Unchanged live values stay fingerprint-deduped.
    protocol.emit(
      MeshNode(
        nodeNum: 42,
        batteryLevel: 80,
        voltage: 4.1,
        uptimeSeconds: 60,
        metricsTimestamp: liveAt,
      ),
    );
    await _settle();
    expect(await storage.getDeviceMetrics(42), hasLength(1));

    // A later reconnect replay never writes, even though its field set
    // differs from the last logged fingerprint (NodeInfo carries only
    // battery, so voltage/uptime read as null).
    protocol.emit(
      MeshNode(nodeNum: 42, batteryLevel: 80, deviceMetricsFromNodeDb: true),
    );
    await _settle();
    rows = await storage.getDeviceMetrics(42);
    expect(rows, hasLength(1));
  });

  test('replayed live packets are filed at their rxTime, once', () async {
    SharedPreferences.setMockInitialValues({});

    final storage = TelemetryDatabase(testDbPath: inMemoryDatabasePath);
    await storage.init();
    addTearDown(storage.close);

    final protocol = _TestProtocolService();
    final container = ProviderContainer(
      overrides: [
        telemetryStorageProvider.overrideWith((ref) async => storage),
        protocolServiceProvider.overrideWithValue(protocol),
      ],
    );
    addTearDown(container.dispose);
    addTearDown(protocol.nodeController.close);

    final subscription = container.listen(telemetryLoggerProvider, (_, _) {});
    addTearDown(subscription.close);
    await container.read(telemetryStorageProvider.future);
    await _settle();
    expect(container.read(telemetryLoggerProvider), isTrue);

    // The radio hands over a packet it heard the day before, which the
    // protocol layer has stamped from the packet's rxTime. The history row
    // must carry that time, not the moment the phone connected.
    // Whole seconds, like a packet rxTime; the row stores milliseconds.
    final heardAt = DateTime.fromMillisecondsSinceEpoch(
      DateTime.now()
              .subtract(const Duration(days: 1, hours: 16))
              .millisecondsSinceEpoch ~/
          1000 *
          1000,
    );
    final replayed = MeshNode(
      nodeNum: 43,
      batteryLevel: 64,
      voltage: 3.84,
      uptimeSeconds: 6199200,
      metricsTimestamp: heardAt,
    );
    protocol.emit(replayed);
    var rows = await _rowsOnceWritten(storage, 43, 1);
    expect(rows, hasLength(1));
    expect(rows.single.timestamp, heardAt);
    expect(rows.single.voltage, closeTo(3.84, 0.0001));

    // A live sample after it logs normally at its own time.
    final liveAt = DateTime.now();
    protocol.emit(
      MeshNode(
        nodeNum: 43,
        batteryLevel: 91,
        voltage: 4.07,
        uptimeSeconds: 6343200,
        metricsTimestamp: liveAt,
      ),
    );
    rows = await _rowsOnceWritten(storage, 43, 2);
    expect(rows, hasLength(2));

    // The same buffered packet delivered again on a later connect differs
    // from the last logged fingerprint but is the same sample: no new row.
    protocol.emit(replayed);
    await _settle();
    rows = await storage.getDeviceMetrics(43);
    expect(rows, hasLength(2));
  });

  test('a sample whose uptime runs backwards is a replay', () async {
    SharedPreferences.setMockInitialValues({});

    final storage = TelemetryDatabase(testDbPath: inMemoryDatabasePath);
    await storage.init();
    addTearDown(storage.close);

    final protocol = _TestProtocolService();
    final container = ProviderContainer(
      overrides: [
        telemetryStorageProvider.overrideWith((ref) async => storage),
        protocolServiceProvider.overrideWithValue(protocol),
      ],
    );
    addTearDown(container.dispose);
    addTearDown(protocol.nodeController.close);

    final subscription = container.listen(telemetryLoggerProvider, (_, _) {});
    addTearDown(subscription.close);
    await container.read(telemetryStorageProvider.future);
    await _settle();

    final now = DateTime.fromMillisecondsSinceEpoch(
      DateTime.now().millisecondsSinceEpoch ~/ 1000 * 1000,
    );
    const day = Duration(days: 1);

    // Live sample: the radio has been up 76 days.
    protocol.emit(
      MeshNode(
        nodeNum: 44,
        batteryLevel: 95,
        voltage: 4.13,
        uptimeSeconds: 76 * day.inSeconds,
        metricsTimestamp: now,
      ),
    );
    await _settle();
    expect(await storage.getDeviceMetrics(44), hasLength(1));

    // The radio hands over a copy of a packet from five days into the
    // past, stamped with the current receive time. The uptime it carries
    // is 71 days, which implies a boot five days after the one the live
    // sample implied yet before that live sample was taken: a node cannot
    // boot while it is already up, so it is a replay and not a reading.
    protocol.emit(
      MeshNode(
        nodeNum: 44,
        batteryLevel: 64,
        voltage: 3.84,
        uptimeSeconds: 71 * day.inSeconds,
        metricsTimestamp: now.add(const Duration(minutes: 4)),
      ),
    );
    await _settle();
    expect(await storage.getDeviceMetrics(44), hasLength(1));

    // A real reboot: the uptime collapses to seconds, which implies a
    // later boot. That is a new reference and the sample is logged.
    protocol.emit(
      MeshNode(
        nodeNum: 44,
        batteryLevel: 96,
        voltage: 4.14,
        uptimeSeconds: 90,
        metricsTimestamp: now.add(const Duration(minutes: 6)),
      ),
    );
    await _settle();
    expect(await storage.getDeviceMetrics(44), hasLength(2));

    // A replay of the pre-reboot sample after the reboot is still caught
    // against the new reference.
    protocol.emit(
      MeshNode(
        nodeNum: 44,
        batteryLevel: 64,
        voltage: 3.84,
        uptimeSeconds: 71 * day.inSeconds,
        metricsTimestamp: now.add(const Duration(minutes: 8)),
      ),
    );
    await _settle();
    expect(await storage.getDeviceMetrics(44), hasLength(2));
  });

  test('the boot reference is seeded from stored history', () async {
    SharedPreferences.setMockInitialValues({});

    final storage = TelemetryDatabase(testDbPath: inMemoryDatabasePath);
    await storage.init();
    addTearDown(storage.close);

    final now = DateTime.fromMillisecondsSinceEpoch(
      DateTime.now().millisecondsSinceEpoch ~/ 1000 * 1000,
    );
    const day = Duration(days: 1);
    // History from a previous app run: a live sample at 76 days uptime.
    await storage.addDeviceMetrics(
      DeviceMetricsLog(
        nodeNum: 45,
        timestamp: now.subtract(const Duration(minutes: 30)),
        batteryLevel: 95,
        voltage: 4.13,
        uptimeSeconds: 76 * day.inSeconds,
      ),
    );

    final protocol = _TestProtocolService();
    final container = ProviderContainer(
      overrides: [
        telemetryStorageProvider.overrideWith((ref) async => storage),
        protocolServiceProvider.overrideWithValue(protocol),
      ],
    );
    addTearDown(container.dispose);
    addTearDown(protocol.nodeController.close);

    final subscription = container.listen(telemetryLoggerProvider, (_, _) {});
    addTearDown(subscription.close);
    await container.read(telemetryStorageProvider.future);
    await _settle();

    // First sample this run is the replay: the cold cache must not let
    // it through.
    protocol.emit(
      MeshNode(
        nodeNum: 45,
        batteryLevel: 64,
        voltage: 3.84,
        uptimeSeconds: 71 * day.inSeconds,
        metricsTimestamp: now,
      ),
    );
    await _settle();
    final rows = await storage.getDeviceMetrics(45);
    expect(rows, hasLength(1));
    expect(rows.single.batteryLevel, 95);
  });

  test('a radiation-only sensor logs environment history', () async {
    SharedPreferences.setMockInitialValues({});
    final storage = TelemetryDatabase(testDbPath: inMemoryDatabasePath);
    await storage.init();
    final protocol = _TestProtocolService();
    final container = ProviderContainer(
      overrides: [
        telemetryStorageProvider.overrideWith((ref) async => storage),
        protocolServiceProvider.overrideWithValue(protocol),
      ],
    );
    addTearDown(container.dispose);
    addTearDown(protocol.nodeController.close);
    final subscription = container.listen(telemetryLoggerProvider, (_, _) {});
    addTearDown(subscription.close);
    await container.read(telemetryStorageProvider.future);
    await _settle();

    final heardAt = DateTime.now();
    protocol.emit(
      MeshNode(nodeNum: 46, radiation: 11.5, metricsTimestamp: heardAt),
    );
    await _settle();
    var rows = await storage.getEnvironmentMetrics(46);
    expect(rows, hasLength(1));
    expect(rows.single.radiation, 11.5);

    // A changed reading is a new sample; an unchanged one stays deduped.
    protocol.emit(
      MeshNode(
        nodeNum: 46,
        radiation: 12.0,
        metricsTimestamp: heardAt.add(const Duration(minutes: 5)),
      ),
    );
    protocol.emit(
      MeshNode(
        nodeNum: 46,
        radiation: 12.0,
        metricsTimestamp: heardAt.add(const Duration(minutes: 10)),
      ),
    );
    await _settle();
    rows = await storage.getEnvironmentMetrics(46);
    expect(rows, hasLength(2));
  });
}
