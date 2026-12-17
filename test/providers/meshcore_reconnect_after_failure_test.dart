// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

// When a MeshCore reconnect attempt fails with the app open (the radio is
// off or out of range), the lifecycle provider registers the OS-level
// pending reconnect, so the app reconnects as soon as the radio returns
// instead of staying disconnected until it is restarted.

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:socialmesh/providers/app_providers.dart';
import 'package:socialmesh/providers/meshcore_lifecycle_provider.dart';
import 'package:socialmesh/services/meshcore/meshcore_os_reconnect_armer.dart';
import 'package:socialmesh/services/storage/storage_service.dart';

const _radioId = '29D43645-71CA-62A9-2004-54C3A621768E';

class _RecordingArmer extends MeshCoreOsReconnectArmer {
  final List<String> armed = [];

  @override
  bool get isArmed => false;

  @override
  Future<void> arm({
    required String deviceId,
    required Future<void> Function(String deviceId) onLinkReestablished,
  }) async {
    armed.add(deviceId);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _RecordingArmer armer;
  late ProviderContainer container;

  Future<void> start({String protocol = 'meshcore'}) async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'last_device_id': _radioId,
      'last_device_type': 'ble',
      'last_device_protocol': protocol,
    });
    armer = _RecordingArmer();
    container = ProviderContainer(
      overrides: [
        settingsServiceProvider.overrideWith((ref) async {
          final settings = SettingsService();
          await settings.init();
          return settings;
        }),
        meshCoreOsReconnectArmerProvider.overrideWithValue(armer),
      ],
    );
    container.listen(meshCoreLifecycleProvider, (_, _) {});
    await container.read(settingsServiceProvider.future);
  }

  Future<void> failAttempt() async {
    container
        .read(autoReconnectStateProvider.notifier)
        .setState(AutoReconnectState.failed);
    for (var i = 0; i < 5; i++) {
      await Future<void>.delayed(Duration.zero);
    }
  }

  setUp(() => debugDefaultTargetPlatformOverride = TargetPlatform.iOS);

  tearDown(() {
    container.dispose();
    debugDefaultTargetPlatformOverride = null;
  });

  test('a failed reconnect with the app open waits for the radio to '
      'return', () async {
    await start();
    await failAttempt();
    expect(armer.armed, [_radioId]);
  });

  test('a radio the user disconnected from is left alone', () async {
    await start();
    container.read(userDisconnectedProvider.notifier).setUserDisconnected(true);
    await failAttempt();
    expect(armer.armed, isEmpty);
  });

  test('a failed Meshtastic reconnect does not touch MeshCore', () async {
    await start(protocol: 'meshtastic');
    await failAttempt();
    expect(armer.armed, isEmpty);
  });
}
