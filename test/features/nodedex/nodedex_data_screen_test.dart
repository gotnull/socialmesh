// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:socialmesh/core/widgets/animations.dart';
import 'package:socialmesh/features/nodedex/providers/nodedex_record_positions_provider.dart';
import 'package:socialmesh/features/nodedex/screens/nodedex_data_screen.dart';
import 'package:socialmesh/l10n/app_localizations.dart';
import 'package:socialmesh/l10n/app_localizations_en.dart';

void main() {
  final l10n = AppLocalizationsEn();

  Widget app() => ProviderScope(
    child: MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      theme: ThemeData.dark(),
      home: const NodeDexDataScreen(),
    ),
  );

  group('record node positions preference', () {
    test('is off until the user turns it on', () async {
      SharedPreferences.setMockInitialValues({});
      final container = ProviderContainer();
      addTearDown(container.dispose);

      expect(
        await container.read(nodeDexRecordPositionsProvider.future),
        isFalse,
      );
    });

    test('persists the choice', () async {
      SharedPreferences.setMockInitialValues({});
      final container = ProviderContainer();
      addTearDown(container.dispose);
      await container.read(nodeDexRecordPositionsProvider.future);

      await container.read(nodeDexRecordPositionsProvider.notifier).set(true);

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool(NodeDexRecordPositionsNotifier.prefsKey), isTrue);
      expect(container.read(nodeDexRecordPositionsProvider).value, isTrue);
    });
  });

  testWidgets('shows the switch off by default and the history limits row', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1290, 4200);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();

    expect(find.text(l10n.nodedexRecordPositionsTitle), findsOneWidget);
    expect(find.text(l10n.nodedexHistoryLimitsMenu), findsOneWidget);
    expect(find.text(l10n.nodedexClearLocationTitle), findsOneWidget);
    expect(find.text(l10n.nodedexClearTitle), findsOneWidget);
    expect(find.text(l10n.nodedexExportTitle), findsOneWidget);
    expect(find.text(l10n.nodedexImportTitle), findsOneWidget);
    final toggle = tester.widget<ThemedSwitch>(find.byType(ThemedSwitch));
    expect(toggle.value, isFalse);
  });

  testWidgets('turning the switch on saves the choice', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();

    await tester.tap(find.byType(ThemedSwitch));
    await tester.pumpAndSettle();

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool(NodeDexRecordPositionsNotifier.prefsKey), isTrue);
    expect(find.text(l10n.nodedexRecordPositionsOn), findsOneWidget);
  });
}
