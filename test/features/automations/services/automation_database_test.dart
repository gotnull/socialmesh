// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:socialmesh/features/automations/services/automation_database.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  late Directory tmpDir;
  late String dbPath;

  setUp(() async {
    tmpDir = await Directory.systemTemp.createTemp('automation_db_test');
    dbPath = '${tmpDir.path}/automations.db';
  });

  tearDown(() async {
    await Process.run('chmod', ['644', dbPath]);
    if (await tmpDir.exists()) await tmpDir.delete(recursive: true);
  });

  Future<void> seedOneAutomation() async {
    final db = AutomationDatabase(dbPathOverride: dbPath);
    await (await db.open()).insert(AutomationTables.automations, {
      AutomationTables.colId: 'a1',
      AutomationTables.colDataJson: '{}',
      AutomationTables.colUpdatedAtMs: 1,
    });
    await db.close();
  }

  List<String> asideFiles() => tmpDir
      .listSync()
      .map((e) => e.path.split('/').last)
      .where((name) => name.contains('.unreadable-'))
      .toList();

  test('a file that cannot be opened is left as it is', () async {
    await seedOneAutomation();
    // Stand-in for a file the platform withholds until first unlock.
    await Process.run('chmod', ['000', dbPath]);

    await expectLater(
      AutomationDatabase(dbPathOverride: dbPath).open(),
      throwsA(anything),
    );

    await Process.run('chmod', ['644', dbPath]);
    final db = AutomationDatabase(dbPathOverride: dbPath);
    final rows = await (await db.open()).query(AutomationTables.automations);
    await db.close();
    expect(rows, hasLength(1));
    expect(asideFiles(), isEmpty);
  });

  test('a damaged file is kept aside and an empty store opens', () async {
    final damaged = List<int>.generate(8192, (i) => (i * 31 + 17) % 256);
    await File(dbPath).writeAsBytes(damaged);

    final db = AutomationDatabase(dbPathOverride: dbPath);
    final rows = await (await db.open()).query(AutomationTables.automations);
    await db.close();

    expect(rows, isEmpty);
    final aside = asideFiles();
    expect(aside, hasLength(1));
    expect(await File('${tmpDir.path}/${aside.single}').readAsBytes(), damaged);
  });
}
