// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

// Notification permission as the Handshake introduction sees it. The
// introduction asks for notifications only; Bluetooth and Location belong
// to connecting a radio and are never requested here.

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../utils/permissions.dart';

/// Reads and requests the system notification permission.
class HandshakeNotificationPermission {
  const HandshakeNotificationPermission();

  /// Whether notifications are already allowed.
  Future<bool> isGranted() => PermissionHelper().hasNotificationPermission();

  /// Shows the system prompt. Returns whether notifications are allowed.
  Future<bool> request() => PermissionHelper().requestNotificationPermission();
}

/// The permission seam the introduction uses; tests replace it.
final handshakeNotificationPermissionProvider =
    Provider<HandshakeNotificationPermission>(
      (ref) => const HandshakeNotificationPermission(),
    );
