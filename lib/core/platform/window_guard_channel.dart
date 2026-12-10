// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

// The app has one Flutter engine, and one engine drives one window. The iOS
// scene delegate turns away any further app window; where the system keeps
// that window anyway, it shows a short note instead of the app. The iOS side
// has no string resources, so it asks here for the note in the current
// language each time it shows one.

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../../l10n/l10n_utils.dart';

class WindowGuardChannel {
  const WindowGuardChannel._();

  static const _channel = MethodChannel('socialmesh/window_guard');

  static void register() => _channel.setMethodCallHandler(handle);

  @visibleForTesting
  static Future<Object?> handle(MethodCall call) async {
    switch (call.method) {
      case 'noteText':
        return safeL10n().windowGuardOpenElsewhere;
      default:
        throw MissingPluginException();
    }
  }
}
