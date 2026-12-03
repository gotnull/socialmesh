// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../../../core/secure_storage_options.dart';

/// Keeps a copy of a radio's DM private key in this phone's keychain or
/// keystore, one entry per node number.
///
/// The copy never syncs to other devices and never migrates to another
/// phone. An entry found in the synced keychain is moved into the
/// device-only keychain when read, and the synced entry is removed.
class PrivateKeyBackupStore {
  PrivateKeyBackupStore({
    FlutterSecureStorage? deviceStorage,
    FlutterSecureStorage? syncedStorage,
  }) : _device =
           deviceStorage ??
           const FlutterSecureStorage(
             iOptions: deviceOnlyOptions,
             aOptions: kSecureStorageAndroidOptions,
           ),
       _synced =
           syncedStorage ??
           const FlutterSecureStorage(
             iOptions: IOSOptions(
               accessibility: KeychainAccessibility.first_unlock,
               synchronizable: true,
             ),
             aOptions: kSecureStorageAndroidOptions,
           );

  /// Readable after first unlock, never synced, never migrated.
  static const IOSOptions deviceOnlyOptions = IOSOptions(
    accessibility: KeychainAccessibility.first_unlock_this_device,
  );

  final FlutterSecureStorage _device;
  final FlutterSecureStorage _synced;

  static String keyFor(int nodeNum) =>
      'PrivateKeyNode$nodeNum'; // lint-allow: hardcoded-string

  /// Stores [privateKey] for [nodeNum] on this device only. On iOS the
  /// write also removes any synced entry under the same name.
  Future<void> save(int nodeNum, String privateKey) {
    return _device.write(key: keyFor(nodeNum), value: privateKey);
  }

  /// The stored key for [nodeNum], or null when there is none. A synced
  /// entry found here is moved into the device-only keychain first.
  Future<String?> read(int nodeNum) async {
    final key = keyFor(nodeNum);
    final local = await _device.read(key: key);
    if (local != null) return local;

    final synced = await _synced.read(key: key);
    if (synced == null) return null;
    await _device.write(key: key, value: synced);
    await _synced.delete(key: key);
    return synced;
  }

  /// Removes the stored key for [nodeNum], synced or not.
  Future<void> delete(int nodeNum) async {
    final key = keyFor(nodeNum);
    await _device.delete(key: key);
    await _synced.delete(key: key);
  }
}

final privateKeyBackupStoreProvider = Provider<PrivateKeyBackupStore>(
  (ref) => PrivateKeyBackupStore(),
);
