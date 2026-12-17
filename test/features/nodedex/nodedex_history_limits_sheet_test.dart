// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:socialmesh/features/nodedex/widgets/nodedex_history_limits_sheet.dart';
import 'package:socialmesh/l10n/app_localizations.dart';
import 'package:socialmesh/l10n/app_localizations_en.dart';

void main() {
  final l10n = AppLocalizationsEn();

  Widget wrap(Widget child) => MaterialApp(
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    theme: ThemeData.dark(),
    home: Scaffold(body: SingleChildScrollView(child: child)),
  );

  testWidgets('shows the four limits and two equal choices', (tester) async {
    await tester.pumpWidget(
      wrap(const NodeDexHistoryLimitsSheet(applied: false)),
    );

    expect(find.text(l10n.nodedexHistoryLimitsTitle), findsOneWidget);
    for (final label in [
      l10n.nodedexHistoryPresenceLabel,
      l10n.nodedexHistoryLatestLabel,
      l10n.nodedexHistoryOlderLabel,
      l10n.nodedexHistoryAreasLabel,
    ]) {
      expect(find.textContaining(label), findsOneWidget, reason: label);
    }
    expect(find.text(l10n.nodedexHistoryExistingNote), findsOneWidget);
    expect(
      find.widgetWithText(OutlinedButton, l10n.nodedexHistoryLimitsKeep),
      findsOneWidget,
    );
    expect(
      find.widgetWithText(OutlinedButton, l10n.nodedexHistoryApplyExisting),
      findsOneWidget,
    );
    expect(find.byType(FilledButton), findsNothing);
  });

  testWidgets('once applied it is a read-only summary', (tester) async {
    await tester.pumpWidget(
      wrap(const NodeDexHistoryLimitsSheet(applied: true)),
    );

    expect(find.text(l10n.nodedexHistoryAppliedNote), findsOneWidget);
    expect(find.byType(OutlinedButton), findsNothing);
  });
}
