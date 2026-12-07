// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

// Handshake notifications respect the per-person mute (message, request,
// connection and game turn), and a message notification names the sender
// without showing what they wrote.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:socialmesh/services/notifications/notification_service.dart';

void main() {
  final service = NotificationService();
  tearDown(() {
    service.isHandshakePeerMuted = null;
    service.handshakePeerForSession = null;
  });

  test('nothing is muted until the mute check is wired', () {
    expect(service.isHandshakeNotificationMuted(peerNodeId: 7), isFalse);
    expect(service.isHandshakeNotificationMuted(sessionTag: 42), isFalse);
  });

  test('a muted person is muted by node id and by conversation', () {
    service.isHandshakePeerMuted = (id) => id == 7;
    service.handshakePeerForSession = (tag) => tag == 42 ? 7 : null;
    expect(service.isHandshakeNotificationMuted(peerNodeId: 7), isTrue);
    expect(service.isHandshakeNotificationMuted(peerNodeId: 8), isFalse);
    expect(service.isHandshakeNotificationMuted(sessionTag: 42), isTrue);
    expect(
      service.isHandshakeNotificationMuted(sessionTag: 43),
      isFalse,
      reason: 'an unknown conversation is not muted',
    );
  });

  group('source', () {
    final src = File('lib/services/notifications/notification_service.dart')
        .readAsStringSync();

    String body(String method) {
      final start = src.indexOf('Future<void> $method(');
      expect(start, greaterThan(0), reason: method);
      final end = src.indexOf('\n  }\n', start);
      return src.substring(start, end);
    }

    test('every Handshake notification checks the mute first', () {
      for (final method in [
        'showSipDmNotification',
        'showSipHandshakeRequestNotification',
        'showSipHandshakeCompleteNotification',
        'showSipHandshakeDeclinedNotification',
        'showSipPlayTurnNotification',
      ]) {
        final text = body(method);
        final check = text.indexOf('isHandshakeNotificationMuted(');
        final show = text.indexOf('_notifications.show(');
        expect(check, greaterThan(0), reason: method);
        expect(check, lessThan(show), reason: method);
      }
    });

    test('a message notification never carries the message', () {
      final text = body('showSipDmNotification');
      expect(
        text.contains('body: _l10n.notificationHandshakeMessageBody'),
        isTrue,
      );
      // The parameter is accepted for callers in the protocol layer but
      // nothing in the method body reads it.
      final methodBody = text
          .substring(text.indexOf('async {'))
          .replaceAll(RegExp(r"'[^']*'"), "''");
      expect(RegExp(r'\bmessage\b').hasMatch(methodBody), isFalse);
    });
  });
}
