// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

// Notification permission is read and requested through the local
// notifications plugin on iOS and on Android, so the answer matches the
// system setting that decides whether a notification is shown. The
// Handshake introduction reads it through the same calls.

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:socialmesh/features/sip/onboarding/handshake_onboarding_permission.dart';
import 'package:socialmesh/services/notifications/notification_service.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();

  const pluginChannel = MethodChannel(
    'dexterous.com/flutter/local_notifications',
  );

  final calls = <String>[];

  void answer(Map<String, Object?> replies) {
    binding.defaultBinaryMessenger.setMockMethodCallHandler(pluginChannel, (
      call,
    ) async {
      calls.add(call.method);
      if (!replies.containsKey(call.method)) {
        throw PlatformException(code: 'unexpected', message: call.method);
      }
      return replies[call.method];
    });
  }

  setUp(calls.clear);

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      pluginChannel,
      null,
    );
  });

  group('iOS', () {
    setUp(() {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      FlutterLocalNotificationsPlatform.instance =
          IOSFlutterLocalNotificationsPlugin();
    });

    test('allowed when the system says notifications are enabled', () async {
      answer({
        'checkPermissions': {'isEnabled': true},
      });
      expect(await NotificationService().areNotificationsAllowed(), isTrue);
      expect(await const HandshakeNotificationPermission().isGranted(), isTrue);
      expect(calls, ['checkPermissions', 'checkPermissions']);
    });

    test('not allowed when the system says they are off', () async {
      answer({
        'checkPermissions': {'isEnabled': false},
      });
      expect(await NotificationService().areNotificationsAllowed(), isFalse);
      expect(
        await const HandshakeNotificationPermission().isGranted(),
        isFalse,
      );
    });

    test('a failed read counts as not allowed', () async {
      answer({});
      expect(await NotificationService().areNotificationsAllowed(), isFalse);
    });

    test('the request asks the system and returns its answer', () async {
      answer({'requestPermissions': true});
      expect(await const HandshakeNotificationPermission().request(), isTrue);
      expect(calls, ['requestPermissions']);

      answer({'requestPermissions': false});
      expect(
        await NotificationService().requestNotificationsAllowed(),
        isFalse,
      );
    });
  });

  group('Android', () {
    setUp(() {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      FlutterLocalNotificationsPlatform.instance =
          AndroidFlutterLocalNotificationsPlugin();
    });

    test('allowed when the system says notifications are enabled', () async {
      answer({'areNotificationsEnabled': true});
      expect(await NotificationService().areNotificationsAllowed(), isTrue);
      expect(await const HandshakeNotificationPermission().isGranted(), isTrue);
      expect(calls, ['areNotificationsEnabled', 'areNotificationsEnabled']);
    });

    test('not allowed when the system says they are off', () async {
      answer({'areNotificationsEnabled': false});
      expect(
        await const HandshakeNotificationPermission().isGranted(),
        isFalse,
      );
    });

    test('the request asks the system and returns its answer', () async {
      answer({'requestNotificationsPermission': true});
      expect(await const HandshakeNotificationPermission().request(), isTrue);
      expect(calls, ['requestNotificationsPermission']);

      answer({'requestNotificationsPermission': false});
      expect(
        await NotificationService().requestNotificationsAllowed(),
        isFalse,
      );
    });
  });
}
