// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

// The first SELF_INFO load of a connection puts back the settings of a
// frequency scan that never finished.

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:socialmesh/core/meshcore_constants.dart';
import 'package:socialmesh/models/mesh_device.dart';
import 'package:socialmesh/providers/meshcore_providers.dart';
import 'package:socialmesh/services/meshcore/protocol/meshcore_frame.dart';
import 'package:socialmesh/services/meshcore/protocol/meshcore_session.dart';

const _device = MeshDeviceInfo(
  protocolType: MeshProtocolType.meshcore,
  displayName: 'TerryDev',
  nodeId: '79426D8D',
);

const _restoreKey = 'meshcore_scan_restore_79426d8d';

// Answers the connection handshake and acknowledges retunes.
class _Radio implements MeshCoreTransport {
  final StreamController<Uint8List> _rx =
      StreamController<Uint8List>.broadcast();
  final List<Uint8List> retunes = [];

  @override
  Stream<Uint8List> get rawRxStream => _rx.stream;

  @override
  bool get isConnected => true;

  @override
  Future<void> sendRaw(Uint8List data) async {
    if (data.isEmpty) return;
    if (data[0] == MeshCoreCommands.appStart) {
      scheduleMicrotask(() {
        _receive(MeshCoreResponses.selfInfo, [
          1,
          20,
          22,
          ...List<int>.filled(32, 0xAB),
        ]);
      });
    } else if (data[0] == MeshCoreCommands.setRadioParams) {
      retunes.add(Uint8List.fromList(data));
      scheduleMicrotask(() => _receive(MeshCoreResponses.ok, const []));
    }
  }

  void _receive(int command, List<int> payload) {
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

Future<void> _settle(bool Function() done) async {
  for (var i = 0; i < 200 && !done(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  ProviderContainer containerFor(_Radio radio) {
    final c = ProviderContainer(
      overrides: [
        meshDeviceInfoProvider.overrideWithValue(_device),
        meshCoreSessionProvider.overrideWithValue(MeshCoreSession(radio)),
      ],
    );
    addTearDown(c.dispose);
    addTearDown(radio.dispose);
    return c;
  }

  test('restores the saved settings and clears the restore point', () async {
    SharedPreferences.setMockInitialValues({
      _restoreKey: jsonEncode({
        'freqKhz': 915800,
        'bandwidthHz': 250000,
        'spreadingFactor': 10,
        'codingRate': 5,
        'repeat': null,
      }),
    });
    final prefs = await SharedPreferences.getInstance();
    final radio = _Radio();
    final c = containerFor(radio);

    c.listen(meshCoreSelfInfoProvider, (_, _) {});
    await _settle(() => !prefs.containsKey(_restoreKey));

    expect(radio.retunes, hasLength(1));
    final wire = ByteData.sublistView(radio.retunes.single);
    expect(wire.getUint32(1, Endian.little), 915800);
    expect(wire.getUint32(5, Endian.little), 250000);
    expect(prefs.containsKey(_restoreKey), isFalse);
    expect(c.read(meshCoreSelfInfoProvider).selfInfo, isNotNull);
  });

  test('sends no retune when no scan was interrupted', () async {
    SharedPreferences.setMockInitialValues({});
    final radio = _Radio();
    final c = containerFor(radio);

    c.listen(meshCoreSelfInfoProvider, (_, _) {});
    await _settle(() => c.read(meshCoreSelfInfoProvider).selfInfo != null);
    await Future<void>.delayed(const Duration(milliseconds: 50));

    expect(c.read(meshCoreSelfInfoProvider).selfInfo, isNotNull);
    expect(radio.retunes, isEmpty);
  });
}
