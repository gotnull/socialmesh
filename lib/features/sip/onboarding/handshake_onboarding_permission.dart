// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

// Notification permission as the Handshake introduction sees it. The
// introduction asks for notifications only; Bluetooth and Location belong
// to connecting a radio and are never requested here.
//
// The state is read through the local notifications plugin, the same one
// that posts Handshake notifications, on iOS and Android alike.

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../services/notifications/notification_service.dart';

/// Reads and requests the system notification permission.
class HandshakeNotificationPermission {
  const HandshakeNotificationPermission();

  /// Whether notifications are already allowed.
  Future<bool> isGranted() => NotificationService().areNotificationsAllowed();

  /// Shows the system prompt. Returns whether notifications are allowed.
  Future<bool> request() => NotificationService().requestNotificationsAllowed();
}

/// The permission seam the introduction uses; tests replace it.
final handshakeNotificationPermissionProvider =
    Provider<HandshakeNotificationPermission>(
      (ref) => const HandshakeNotificationPermission(),
    );
