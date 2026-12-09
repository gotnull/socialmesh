// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:socialmesh/features/nodedex/map/widgets/nodedex_map_empty_state.dart';
import 'package:socialmesh/features/nodedex/providers/nodedex_record_positions_provider.dart';
import 'package:socialmesh/l10n/app_localizations.dart';
import 'package:socialmesh/l10n/app_localizations_en.dart';

void main() {
  final l10n = AppLocalizationsEn();

  Future<void> pump(WidgetTester tester) async {
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          theme: ThemeData.dark(),
          home: const Scaffold(body: NodeDexMapEmptyState()),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));
  }

  testWidgets('while recording is off it offers the NodeDex data screen', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    await pump(tester);

    expect(find.text(l10n.nodedexMapOpenData), findsOneWidget);
  });

  testWidgets('while recording is on it has no action', (tester) async {
    SharedPreferences.setMockInitialValues({
      NodeDexRecordPositionsNotifier.prefsKey: true,
    });
    await pump(tester);

    expect(find.text(l10n.nodedexMapOpenData), findsNothing);
  });
}
