// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

// Shared fakes for Handshake introduction tests.

import 'package:shared_preferences/shared_preferences.dart';
import 'package:socialmesh/features/sip/onboarding/handshake_onboarding_permission.dart';
import 'package:socialmesh/services/storage/storage_service.dart';

/// Answers the permission check without the platform plugin.
class FakeNotificationPermission extends HandshakeNotificationPermission {
  FakeNotificationPermission({required this.granted});

  final bool granted;
  int requests = 0;

  @override
  Future<bool> isGranted() async => granted;

  @override
  Future<bool> request() async {
    requests++;
    return true;
  }
}

Future<SettingsService> freshSettings() async {
  SharedPreferences.setMockInitialValues({});
  final settings = SettingsService();
  await settings.init();
  return settings;
}
