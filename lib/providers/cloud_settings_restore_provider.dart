// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

// Whether restoring the settings saved to the account is paused. Clear app
// data pauses it, so cleared settings do not come back at the next launch;
// the Account screen offers to restore them, and the app shell applies them
// when the pause ends.

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/logging.dart';
import 'app_providers.dart';

class CloudSettingsRestoreNotifier extends AsyncNotifier<bool> {
  @override
  Future<bool> build() async {
    final settings = await ref.watch(settingsServiceProvider.future);
    return settings.cloudSettingsRestorePaused;
  }

  /// Stop settings saved to the account from being restored automatically.
  Future<void> pause() async {
    final settings = await ref.read(settingsServiceProvider.future);
    await settings.setCloudSettingsRestorePaused(true);
    state = const AsyncData(true);
    AppLogging.sync('Cloud settings restore paused');
  }

  /// End the pause; the app shell then restores the saved settings.
  Future<void> resume() async {
    final settings = await ref.read(settingsServiceProvider.future);
    await settings.setCloudSettingsRestorePaused(false);
    state = const AsyncData(false);
    AppLogging.sync('Cloud settings restore resumed');
  }
}

final cloudSettingsRestoreProvider =
    AsyncNotifierProvider<CloudSettingsRestoreNotifier, bool>(
      CloudSettingsRestoreNotifier.new,
    );
