// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

import 'dart:ui';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:socialmesh/core/platform/window_guard_channel.dart';
import 'package:socialmesh/l10n/app_localizations.dart';
import 'package:socialmesh/l10n/l10n_utils.dart';

void main() {
  tearDown(() => setPreferredLocaleOverride(null));

  test('the note is in the language the app is shown in', () async {
    for (final code in ['en', 'de', 'ru']) {
      final locale = Locale(code);
      setPreferredLocaleOverride(locale);
      final note = await WindowGuardChannel.handle(
        const MethodCall('noteText'),
      );
      expect(
        note,
        lookupAppLocalizations(locale).windowGuardOpenElsewhere,
        reason: code,
      );
    }
  });

  test('an unknown call is reported as not implemented', () {
    expect(
      WindowGuardChannel.handle(const MethodCall('other')),
      throwsA(isA<MissingPluginException>()),
    );
  });
}
