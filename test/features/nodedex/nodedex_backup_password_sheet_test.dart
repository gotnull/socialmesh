// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:socialmesh/features/nodedex/services/nodedex_backup.dart';
import 'package:socialmesh/features/nodedex/widgets/nodedex_backup_password_sheet.dart';
import 'package:socialmesh/l10n/app_localizations.dart';
import 'package:socialmesh/l10n/app_localizations_en.dart';

void main() {
  final l10n = AppLocalizationsEn();

  Future<Future<String?>> open(WidgetTester tester, bool forExport) async {
    late Future<String?> result;
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        theme: ThemeData.dark(),
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => result = NodeDexBackupPasswordSheet.show(
              context,
              forExport: forExport,
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    return result;
  }

  testWidgets('an export password must be long enough and typed twice', (
    tester,
  ) async {
    final result = await open(tester, true);
    final fields = find.byType(TextField);
    expect(fields, findsNWidgets(2));
    expect(find.text(l10n.nodedexBackupPasswordWarning), findsOneWidget);

    await tester.enterText(fields.at(0), 'short');
    await tester.tap(find.text(l10n.nodedexBackupExportButton));
    await tester.pump();
    expect(
      find.text(
        l10n.nodedexBackupPasswordTooShort(
          NodeDexBackupCodec.minPasswordLength,
        ),
      ),
      findsOneWidget,
    );

    await tester.enterText(fields.at(0), 'long enough');
    await tester.enterText(fields.at(1), 'different one');
    await tester.tap(find.text(l10n.nodedexBackupExportButton));
    await tester.pump();
    expect(find.text(l10n.nodedexBackupPasswordMismatch), findsOneWidget);

    await tester.enterText(fields.at(1), 'long enough');
    await tester.tap(find.text(l10n.nodedexBackupExportButton));
    await tester.pumpAndSettle();
    expect(await result, 'long enough');
  });

  testWidgets('import asks once and returns what was typed', (tester) async {
    final result = await open(tester, false);
    expect(find.byType(TextField), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'anything');
    await tester.tap(find.text(l10n.nodedexBackupOpenButton));
    await tester.pumpAndSettle();
    expect(await result, 'anything');
  });
}
