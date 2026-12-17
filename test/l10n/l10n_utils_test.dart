// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:socialmesh/l10n/l10n_utils.dart';

void main() {
  tearDown(() => setPreferredLocaleOverride(null));

  test('an unsupported language falls back to English without throwing', () {
    setPreferredLocaleOverride(const Locale('pl', 'PL'));
    expect(safeL10n().localeName, isNot('pl'));
  });

  test('a supported language with an unshipped region uses the language', () {
    setPreferredLocaleOverride(const Locale('de', 'AT'));
    expect(safeL10n().localeName, 'de');
  });
}
