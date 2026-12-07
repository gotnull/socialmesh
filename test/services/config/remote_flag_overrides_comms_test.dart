// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)
//
// No remote document may switch radio or mesh communications on or off in
// fielded apps. These tests pin the flags that change how the app finds,
// connects to or exchanges traffic with a radio or mesh peers out of the
// remote allowlist, and prove a previously cached override for one of them
// is ignored at the next launch.

import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:socialmesh/services/config/remote_flag_overrides_service.dart';

const Set<String> _communicationsFlags = <String>{
  'MESHCORE_ENABLED',
  'MESHCORE_REPLIES_ENABLED',
  'VOICE_MESSAGES_ENABLED',
  'MESSAGE_TIMELINE_ENABLED',
  'FILE_TRANSFER_ENABLED',
  'NODE_EMISSION_COALESCING_ENABLED',
  'MQTT_PROXY_LIVENESS_WATCHDOG_ENABLED',
  'TAK_MESH_BRIDGE_ENABLED',
  'HANDSHAKE_ENABLED',
  'SIP_ENABLED',
  'MRRP_ENABLED',
  'MRRP_HARNESS_ENABLED',
  'MESH_INCIDENTS_ENABLED',
  'MESH_SERVICES_ENABLED',
  'MESH_FEED_ENABLED',
  'MESH_FEED_RF_ENABLED',
  'OPPORTUNISTIC_SYNC_ENABLED',
  'RETICULUM_TUNNEL_ENABLED',
  'BLE_RX_STALL_RECOVERY_RECONNECT',
  'PHONE_POSITION_TO_RADIO_ENABLED',
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('no communications flag is remotely overridable', () {
    expect(
      RemoteFlagOverridesService.allowedKeys.intersection(_communicationsFlags),
      isEmpty,
    );
  });

  test('a cached remote override of MESHCORE_ENABLED is ignored', () async {
    dotenv.loadFromString(envString: 'MESHCORE_ENABLED=true');
    SharedPreferences.setMockInitialValues(<String, Object>{
      'remote_flag_overrides_cache_v1':
          '{"MESHCORE_ENABLED": false, "SIP_ENABLED": true}',
    });

    await RemoteFlagOverridesService.instance.initialise();

    expect(dotenv.env['MESHCORE_ENABLED'], 'true');
    expect(dotenv.env['SIP_ENABLED'], isNull);
    expect(RemoteFlagOverridesService.instance.currentOverrides, isEmpty);
  });
}
