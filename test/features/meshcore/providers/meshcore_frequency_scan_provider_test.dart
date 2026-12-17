// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

// The screen stays on while a scan has the radio off its own settings, and
// is let go when the radio is back.

import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:socialmesh/core/meshcore_constants.dart';
import 'package:socialmesh/features/meshcore/providers/meshcore_frequency_scan_provider.dart';
import 'package:socialmesh/models/mesh_device.dart';
import 'package:socialmesh/providers/meshcore_providers.dart';
import 'package:socialmesh/services/meshcore/meshcore_frequency_scan_service.dart';
import 'package:socialmesh/services/meshcore/protocol/meshcore_frame.dart';
import 'package:socialmesh/services/meshcore/protocol/meshcore_messages.dart';
import 'package:socialmesh/services/meshcore/protocol/meshcore_session.dart';

const _wakelockChannel =
    'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle';

// A companion radio that acknowledges retunes, AGC interval lines and
// packet-count requests.
class _Radio implements MeshCoreTransport {
  final StreamController<Uint8List> _rx =
      StreamController<Uint8List>.broadcast();

  @override
  Stream<Uint8List> get rawRxStream => _rx.stream;

  @override
  bool get isConnected => true;

  @override
  Future<void> sendRaw(Uint8List data) async {
    if (data.isEmpty) return;
    final command = data[0];
    if (command == MeshCoreCommands.setRadioParams) {
      scheduleMicrotask(() => receive(MeshCoreResponses.ok, const []));
    } else if (command == MeshCoreCommands.getStats) {
      final body = ByteData(29)..setUint8(0, MeshCoreStatsType.packets);
      scheduleMicrotask(
        () => receive(MeshCoreResponses.stats, body.buffer.asUint8List()),
      );
    } else if (command == MeshCoreCommands.runCliCommand) {
      final line = utf8.decode(data.sublist(1));
      final reply = line.startsWith('set ') ? 'OK' : '> 0';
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

class _SelfInfo extends MeshCoreSelfInfoNotifier {
  @override
  MeshCoreSelfInfoState build() => MeshCoreSelfInfoState.loaded(
    MeshCoreSelfInfo(
      advType: 1,
      txPowerDbm: 20,
      maxLoraTxPower: 22,
      pubKey: Uint8List(32),
      freqKhz: 918000,
      bandwidthHz: 250000,
      spreadingFactor: 10,
      codingRate: 5,
      nodeName: 'Bench',
      rawPayload: Uint8List(0),
    ),
  );
}

Future<void> _until(bool Function() done) async {
  for (var i = 0; i < 300 && !done(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 50));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('keeps the screen on from the first retune until the restore', () async {
    SharedPreferences.setMockInitialValues({});
    // The last byte of a toggle message is the encoded bool: 1 for true,
    // 2 for false.
    final toggles = <bool>[];
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMessageHandler(_wakelockChannel, (message) async {
      toggles.add(message!.getUint8(message.lengthInBytes - 1) == 1);
      return const StandardMessageCodec().encodeMessage(<Object?>[null]);
    });
    addTearDown(() => messenger.setMockMessageHandler(_wakelockChannel, null));

    final radio = _Radio();
    addTearDown(radio.dispose);
    final session = MeshCoreSession(radio);
    final identified = session.getSelfInfo(timeout: const Duration(seconds: 2));
    await Future<void>.delayed(const Duration(milliseconds: 5));
    radio.receive(MeshCoreResponses.deviceInfo, [
      14,
      175,
      40,
      0x40,
      0xE2,
      0x01,
      0x00,
      ..._padded('3 Dec 2026', 12),
      ..._padded('RAK4631', 40),
      ..._padded('v1.18.0', 20),
      0,
      0,
    ]);
    radio.receive(MeshCoreResponses.selfInfo, [
      1,
      20,
      22,
      ...List<int>.filled(32, 0xAB),
    ]);
    await identified;

    final container = ProviderContainer(
      overrides: [
        meshCoreSessionProvider.overrideWithValue(session),
        meshDeviceInfoProvider.overrideWithValue(
          const MeshDeviceInfo(
            protocolType: MeshProtocolType.meshcore,
            displayName: 'Bench',
            nodeId: '96458BE0',
          ),
        ),
        meshCoreSelfInfoProvider.overrideWith(_SelfInfo.new),
      ],
    );
    addTearDown(container.dispose);
    container.listen(meshCoreFrequencyScanProvider, (_, _) {});
    final scan = container.read(meshCoreFrequencyScanProvider.notifier);

    expect(
      scan.start(
        presets: [kMeshCoreRegionPresets.first],
        listenTime: const Duration(seconds: 1),
      ),
      isTrue,
    );
    await _until(() => toggles.isNotEmpty);
    expect(toggles, [true]);

    scan.stop();
    await _until(
      () =>
          container.read(meshCoreFrequencyScanProvider).phase ==
          MeshCoreScanPhase.stopped,
    );
    await _until(() => toggles.length == 2);
    expect(toggles, [true, false]);
  });
}
