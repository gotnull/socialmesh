// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:socialmesh/providers/app_providers.dart';
import 'package:socialmesh/providers/cloud_settings_restore_provider.dart';
import 'package:socialmesh/services/storage/storage_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // The app-wide settings provider caches one instance; each test gets its
  // own so the mocked preferences do not leak between tests.
  ProviderContainer freshContainer() => ProviderContainer(
    overrides: [
      settingsServiceProvider.overrideWith((ref) async {
        final settings = SettingsService();
        await settings.init();
        return settings;
      }),
    ],
  );

  test('restoring is not paused until Clear app data pauses it', () async {
    SharedPreferences.setMockInitialValues({});
    final container = freshContainer();
    addTearDown(container.dispose);

    expect(await container.read(cloudSettingsRestoreProvider.future), isFalse);
  });

  test('pause is stored and resume ends it', () async {
    SharedPreferences.setMockInitialValues({});
    final container = freshContainer();
    addTearDown(container.dispose);
    await container.read(cloudSettingsRestoreProvider.future);
    final notifier = container.read(cloudSettingsRestoreProvider.notifier);

    await notifier.pause();
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool('cloud_settings_restore_paused'), isTrue);
    expect(container.read(cloudSettingsRestoreProvider).value, isTrue);

    await notifier.resume();
    expect(prefs.getBool('cloud_settings_restore_paused'), isFalse);
    expect(container.read(cloudSettingsRestoreProvider).value, isFalse);
  });

  test('the pause survives a new session', () async {
    SharedPreferences.setMockInitialValues({
      'cloud_settings_restore_paused': true,
    });
    final container = freshContainer();
    addTearDown(container.dispose);

    expect(await container.read(cloudSettingsRestoreProvider.future), isTrue);
  });
}
