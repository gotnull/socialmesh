// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:socialmesh/core/meshcore_constants.dart';
import 'package:socialmesh/services/meshcore/meshcore_frequency_scan_service.dart';
import 'package:socialmesh/services/meshcore/protocol/meshcore_frame.dart';
import 'package:socialmesh/services/meshcore/protocol/meshcore_session.dart';
import 'package:socialmesh/services/meshcore/storage/meshcore_radio_params_store.dart';

const _nodeKey = 'abcd1234';

const _original = MeshCoreScanRestorePoint(
  freqKhz: 915800,
  bandwidthHz: 250000,
  spreadingFactor: 10,
  codingRate: 5,
  repeat: true,
);

const _busy = MeshCoreRegionPreset(
  id: 'busy',
  label: 'Busy',
  frequencyMHz: 869.618,
  bandwidthKhz: 62.5,
  spreadingFactor: 8,
  codingRate: 8,
  txPowerDbm: 14,
);

// The same setting as [_busy] under another name and transmit power.
const _busyElsewhere = MeshCoreRegionPreset(
  id: 'busy_elsewhere',
  label: 'Busy elsewhere',
  frequencyMHz: 869.618,
  bandwidthKhz: 62.5,
  spreadingFactor: 8,
  codingRate: 8,
  txPowerDbm: 20,
);

const _quiet = MeshCoreRegionPreset(
  id: 'quiet',
  label: 'Quiet',
  frequencyMHz: 433.65,
  bandwidthKhz: 250,
  spreadingFactor: 11,
  codingRate: 5,
  txPowerDbm: 14,
);

// A companion radio that acknowledges retunes, answers the AGC reset
// interval CLI lines and counts packets. Each packet-count reading first
// adds the rate set for the frequency the radio is tuned to, so traffic
// depends only on how many readings a scan takes.
class _ScanRadio implements MeshCoreTransport {
  final StreamController<Uint8List> _rx =
      StreamController<Uint8List>.broadcast();

  /// Retunes and AGC interval writes in the order the radio received them:
  /// `tune <kHz> repeat <0|1>` and `agc <secs>`.
  final List<String> log = [];
  final Map<int, int> packetsPerReading = {};
  bool answersRetune = true;
  bool answersStats = true;

  /// How long the radio takes to answer a radio stats request, the one the
  /// radio stats card polls every second.
  Duration radioStatsDelay = const Duration(milliseconds: 500);
  int received = 100;
  int agcResetSecs = 60;
  int _freqKhz = 915800;

  @override
  Stream<Uint8List> get rawRxStream => _rx.stream;

  @override
  bool get isConnected => true;

  @override
  Future<void> sendRaw(Uint8List data) async {
    if (data.isEmpty) return;
    if (data[0] == MeshCoreCommands.setRadioParams) {
      final freqKhz = ByteData.sublistView(
        data,
        1,
        5,
      ).getUint32(0, Endian.little);
      log.add('tune $freqKhz repeat ${data[11]}');
      if (!answersRetune) return;
      _freqKhz = freqKhz;
      scheduleMicrotask(() => receive(MeshCoreResponses.ok, const []));
    } else if (data[0] == MeshCoreCommands.getStats &&
        data.length > 1 &&
        data[1] == MeshCoreStatsType.packets) {
      if (!answersStats) return;
      received += packetsPerReading[_freqKhz] ?? 0;
      final body = ByteData(29)
        ..setUint8(0, MeshCoreStatsType.packets)
        ..setUint32(1, received, Endian.little);
      scheduleMicrotask(
        () => receive(MeshCoreResponses.stats, body.buffer.asUint8List()),
      );
    } else if (data[0] == MeshCoreCommands.getStats &&
        data.length > 1 &&
        data[1] == MeshCoreStatsType.radio) {
      final body = Uint8List(13)..[0] = MeshCoreStatsType.radio;
      Timer(radioStatsDelay, () => receive(MeshCoreResponses.stats, body));
    } else if (data[0] == MeshCoreCommands.runCliCommand) {
      final line = utf8.decode(data.sublist(1));
      const set = 'set agc.reset.interval ';
      var reply = '> $agcResetSecs';
      if (line.startsWith(set)) {
        agcResetSecs = int.parse(line.substring(set.length));
        log.add('agc $agcResetSecs');
        reply = 'OK - interval rounded to $agcResetSecs';
      }
      scheduleMicrotask(
        () => receive(MeshCoreResponses.cliReply, utf8.encode(reply)),
      );
    }
  }

  void receive(int command, List<int> payload) {
    if (_rx.isClosed) return;
    _rx.add(
      MeshCoreFrame(
        command: command,
        payload: Uint8List.fromList(payload),
      ).toBytes(),
    );
  }

  Future<void> dispose() => _rx.close();
}

List<int> _padded(String value, int width) {
  final bytes = utf8.encode(value);
  return [...bytes, ...List<int>.filled(width - bytes.length, 0)];
}

// DEVICE_INFO payload with client repeat on. Version code 14 is the first
// with CLI commands.
List<int> _deviceInfo(int verCode) => [
  verCode,
  175,
  40,
  0x40,
  0xE2,
  0x01,
  0x00,
  ..._padded('3 Dec 2026', 12),
  ..._padded('Heltec Tracker V2', 40),
  ..._padded('v1.19.0', 20),
  1,
  0,
];

MeshCoreSession _connect(
  FakeAsync async,
  _ScanRadio radio, {
  int verCode = 14,
}) {
  final session = MeshCoreSession(radio);
  unawaited(session.getSelfInfo(timeout: const Duration(seconds: 2)));
  async.elapse(const Duration(milliseconds: 5));
  radio.receive(MeshCoreResponses.deviceInfo, _deviceInfo(verCode));
  radio.receive(MeshCoreResponses.selfInfo, [
    1,
    20,
    22,
    ...List<int>.filled(32, 0xAB),
  ]);
  async.flushMicrotasks();
  radio.log.clear();
  return session;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late SharedPreferences prefs;
  late MeshCoreRadioParamsStore store;
  late _ScanRadio radio;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    store = MeshCoreRadioParamsStore(preferences: prefs);
    radio = _ScanRadio();
    addTearDown(radio.dispose);
  });

  MeshCoreScanRestorePoint? savedPoint(FakeAsync async) {
    MeshCoreScanRestorePoint? point;
    store.loadScanRestorePoint(_nodeKey).then((value) => point = value);
    async.flushMicrotasks();
    return point;
  }

  // Each preset takes 15 s here: 5 s for the receiver to restart, then 10 s
  // of listening.
  MeshCoreFrequencyScanService start(
    FakeAsync async, {
    List<MeshCoreRegionPreset> presets = const [_busy, _quiet],
    int verCode = 14,
  }) {
    final service = MeshCoreFrequencyScanService(
      session: _connect(async, radio, verCode: verCode),
      store: store,
      nodeKey: _nodeKey,
    );
    unawaited(
      service.run(
        presets: presets,
        listenTime: const Duration(seconds: 10),
        original: _original,
      ),
    );
    async.flushMicrotasks();
    return service;
  }

  test('counts packets on each preset and restores the radio', () {
    fakeAsync((async) {
      radio.packetsPerReading[869618] = 3;
      final service = start(async);

      async.elapse(const Duration(seconds: 60));

      expect(service.state.phase, MeshCoreScanPhase.completed);
      expect(service.state.steps.map((s) => s.packets), [6, 0]);
      expect(
        service.state.steps.map((s) => s.status),
        everyElement(MeshCoreScanStepStatus.done),
      );
      expect(service.state.stepDuration, const Duration(seconds: 15));

      // The receiver reset goes on before the first retune and stays on
      // until the radio is back on its own settings. Scan retunes carry
      // repeat off; the restore carries the radio's own repeat value.
      expect(radio.log, [
        'agc 4',
        'tune 869618 repeat 0',
        'tune 433650 repeat 0',
        'agc 4',
        'tune 915800 repeat 1',
        'agc 60',
      ]);
      expect(savedPoint(async), isNull);
    });
  });

  test('the first reading waits for the receiver to restart', () {
    fakeAsync((async) {
      // Packets that arrive before the receiver is back are not this
      // preset's traffic: only readings after the wait count.
      radio.packetsPerReading[869618] = 5;
      final service = start(async, presets: const [_busy]);

      async.elapse(const Duration(seconds: 4));
      // Retuned, but no reading has been taken on the preset yet.
      expect(radio.log, ['agc 4', 'tune 869618 repeat 0']);
      expect(radio.received, 100);

      async.elapse(const Duration(seconds: 30));
      // Three readings on the preset: the first is the starting count and
      // the next two are the traffic.
      expect(radio.received, 115);
      expect(service.state.steps.single.packets, 10);
    });
  });

  test('the count updates while another screen polls stats', () {
    fakeAsync((async) {
      radio.packetsPerReading[869618] = 3;
      final session = _connect(async, radio);
      final service = MeshCoreFrequencyScanService(
        session: session,
        store: store,
        nodeKey: _nodeKey,
      );
      unawaited(
        service.run(
          presets: const [_busy],
          listenTime: const Duration(seconds: 20),
          original: _original,
        ),
      );
      async.flushMicrotasks();
      // The radio stats card beneath the scan screen polls on a whole-second
      // timer. Its timer was started first, so whenever both are due its
      // request is already waiting for the radio when the scan asks.
      final card = Timer.periodic(
        const Duration(seconds: 1),
        (_) => session.getRadioStats(),
      );
      addTearDown(card.cancel);

      // The first poll on the preset, five seconds into listening, still
      // reaches the radio: the count moves before the preset is done.
      async.elapse(const Duration(seconds: 11));
      expect(
        service.state.steps.single.status,
        MeshCoreScanStepStatus.listening,
      );
      expect(service.state.steps.single.packets, 3);

      async.elapse(const Duration(seconds: 30));
      card.cancel();
      expect(service.state.phase, MeshCoreScanPhase.completed);
      expect(service.state.steps.single.packets, 12);
    });
  });

  test('presets that share a setting are listened to once', () {
    fakeAsync((async) {
      radio.packetsPerReading[869618] = 3;
      final service = start(
        async,
        presets: const [_busy, _quiet, _busyElsewhere],
      );

      async.elapse(const Duration(seconds: 60));

      expect(service.state.phase, MeshCoreScanPhase.completed);
      expect(
        service.state.steps.map((s) => s.presets.map((p) => p.id).toList()),
        [
          ['busy', 'busy_elsewhere'],
          ['quiet'],
        ],
      );
      expect(service.state.steps.map((s) => s.packets), [6, 0]);
      expect(radio.log.where((line) => line.startsWith('tune')), [
        'tune 869618 repeat 0',
        'tune 433650 repeat 0',
        'tune 915800 repeat 1',
      ]);
    });
  });

  test('keeps the restore point while the radio is retuned', () {
    fakeAsync((async) {
      start(async);
      async.elapse(const Duration(seconds: 3));

      final point = savedPoint(async);
      expect(point?.freqKhz, 915800);
      expect(point?.repeat, isTrue);
      expect(point?.agcResetIntervalSecs, 60);

      async.elapse(const Duration(seconds: 60));
    });
  });

  test('stop ends the scan early and restores the radio', () {
    fakeAsync((async) {
      radio.packetsPerReading[869618] = 2;
      final service = start(async);

      // The first preset has finished and the second is being listened to.
      async.elapse(const Duration(seconds: 22));
      expect(service.state.steps[1].status, MeshCoreScanStepStatus.listening);
      service.stop();
      async.elapse(const Duration(seconds: 10));

      expect(service.state.phase, MeshCoreScanPhase.stopped);
      expect(service.state.steps[0].packets, 4);
      expect(service.state.steps[1].status, MeshCoreScanStepStatus.pending);
      expect(radio.log.sublist(radio.log.length - 3), [
        'agc 4',
        'tune 915800 repeat 1',
        'agc 60',
      ]);
      expect(savedPoint(async), isNull);
    });
  });

  test('a radio without packet counts is never retuned', () {
    fakeAsync((async) {
      radio.answersStats = false;
      final service = start(async);

      async.elapse(const Duration(seconds: 60));

      expect(service.state.phase, MeshCoreScanPhase.failed);
      expect(radio.log, isEmpty);
      expect(savedPoint(async), isNull);
    });
  });

  test('a radio without CLI commands is never retuned', () {
    fakeAsync((async) {
      final service = start(async, verCode: 13);

      async.elapse(const Duration(seconds: 60));

      expect(service.state.phase, MeshCoreScanPhase.failed);
      expect(radio.log, isEmpty);
      expect(savedPoint(async), isNull);
    });
  });

  test('a restore the radio does not acknowledge keeps the restore point', () {
    fakeAsync((async) {
      final service = start(async, presets: const [_busy]);

      async.elapse(const Duration(seconds: 3));
      radio.answersRetune = false;
      async.elapse(const Duration(seconds: 120));

      expect(service.state.phase, MeshCoreScanPhase.restoreFailed);
      expect(savedPoint(async)?.freqKhz, 915800);

      radio.answersRetune = true;
      unawaited(service.retryRestore());
      async.elapse(const Duration(seconds: 10));

      expect(service.state.phase, MeshCoreScanPhase.stopped);
      expect(radio.log.last, 'agc 60');
      expect(savedPoint(async), isNull);
    });
  });

  test('restorePending undoes a scan that never finished', () {
    fakeAsync((async) {
      final session = _connect(async, radio);
      radio.agcResetSecs = 4;
      store.saveScanRestorePoint(_nodeKey, _original.withAgcResetInterval(60));
      async.flushMicrotasks();

      bool? restored;
      MeshCoreFrequencyScanService.restorePending(
        session: session,
        store: store,
        nodeKey: _nodeKey,
      ).then((value) => restored = value);
      async.elapse(const Duration(seconds: 10));

      expect(restored, isTrue);
      expect(radio.log, ['agc 4', 'tune 915800 repeat 1', 'agc 60']);
      expect(savedPoint(async), isNull);
    });
  });

  test('restorePending sends nothing without a restore point', () {
    fakeAsync((async) {
      final session = _connect(async, radio);

      bool? restored;
      MeshCoreFrequencyScanService.restorePending(
        session: session,
        store: store,
        nodeKey: _nodeKey,
      ).then((value) => restored = value);
      async.elapse(const Duration(seconds: 1));

      expect(restored, isFalse);
      expect(radio.log, isEmpty);
    });
  });

  test('dispose during a scan still restores the radio', () {
    fakeAsync((async) {
      final service = start(async);
      async.elapse(const Duration(seconds: 3));

      unawaited(service.dispose());
      async.elapse(const Duration(seconds: 10));

      expect(radio.log.sublist(radio.log.length - 3), [
        'agc 4',
        'tune 915800 repeat 1',
        'agc 60',
      ]);
      expect(savedPoint(async), isNull);
    });
  });
}
