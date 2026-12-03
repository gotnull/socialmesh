// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:socialmesh/features/settings/services/private_key_backup_store.dart';

class _MapStorage extends Fake implements FlutterSecureStorage {
  final Map<String, String> values = <String, String>{};

  @override
  Future<String?> read({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async => values[key];

  @override
  Future<void> write({
    required String key,
    required String? value,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    if (value == null) {
      values.remove(key);
    } else {
      values[key] = value;
    }
  }

  @override
  Future<void> delete({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    values.remove(key);
  }
}

void main() {
  late _MapStorage device;
  late _MapStorage synced;
  late PrivateKeyBackupStore store;

  setUp(() {
    device = _MapStorage();
    synced = _MapStorage();
    store = PrivateKeyBackupStore(deviceStorage: device, syncedStorage: synced);
  });

  test('save writes to device-only storage', () async {
    await store.save(42, 'key-a');

    expect(device.values['PrivateKeyNode42'], 'key-a');
    expect(synced.values, isEmpty);
  });

  test('read prefers the device-only entry', () async {
    device.values['PrivateKeyNode42'] = 'local';
    synced.values['PrivateKeyNode42'] = 'synced';

    expect(await store.read(42), 'local');
  });

  test('read moves a synced entry onto the device', () async {
    synced.values['PrivateKeyNode42'] = 'synced';

    expect(await store.read(42), 'synced');
    expect(device.values['PrivateKeyNode42'], 'synced');
    expect(synced.values.containsKey('PrivateKeyNode42'), isFalse);
  });

  test('read returns null when nothing is stored', () async {
    expect(await store.read(42), isNull);
    expect(device.values, isEmpty);
  });

  test('delete removes both entries', () async {
    device.values['PrivateKeyNode42'] = 'local';
    synced.values['PrivateKeyNode42'] = 'synced';

    await store.delete(42);

    expect(device.values, isEmpty);
    expect(synced.values, isEmpty);
  });

  test('device storage never syncs and stays on this device', () {
    final options = PrivateKeyBackupStore.deviceOnlyOptions.toMap();
    expect(options['synchronizable'], 'false');
    expect(options['accessibility'], 'first_unlock_this_device');
  });
}
