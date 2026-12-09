// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

// Account deletion removes every local database: radio-scoped ones with
// their radio folders, the rest by name in LocalDataWipeService. A database
// file name that appears in lib/ and is in neither list would survive
// account deletion.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('every database is either radio-scoped or wiped by name', () {
    final names = <String>{};
    final literal = RegExp(r"'([a-z_]+\.db)'");
    for (final entity in Directory('lib').listSync(recursive: true)) {
      if (entity is! File || !entity.path.endsWith('.dart')) continue;
      if (entity.path.startsWith('lib/l10n/')) continue;
      for (final m in literal.allMatches(entity.readAsStringSync())) {
        names.add(m.group(1)!);
      }
    }

    // Comment lines are skipped, so a commented-out entry does not count.
    final wipeSource = File('lib/services/local_data_wipe_service.dart')
        .readAsLinesSync()
        .where((line) => !line.trimLeft().startsWith('//'))
        .join('\n');
    final wiped = literal
        .allMatches(wipeSource)
        .map((m) => m.group(1)!)
        .toSet();
    final scoped = RegExp(r"ScopedDatabaseFile\('([a-z_]+\.db)'")
        .allMatches(File('lib/core/radio_scope.dart').readAsStringSync())
        .map((m) => m.group(1)!)
        .toSet();
    // Declared in AppConstants but never opened.
    const neverOpened = {'socialmesh.db'};

    final uncovered = names.difference(wiped).difference(scoped)
      ..removeAll(neverOpened);
    expect(uncovered, isEmpty, reason: 'not removed by account deletion');
  });
}
