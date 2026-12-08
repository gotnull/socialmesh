// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

import 'package:flutter/material.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:socialmesh/features/settings/widgets/cloud_sync_paywall.dart';
import 'package:socialmesh/l10n/app_localizations.dart';
import 'package:socialmesh/l10n/app_localizations_en.dart';

final _l10n = AppLocalizationsEn();

Widget _paywall() {
  return ProviderScope(
    child: MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      theme: ThemeData.dark(),
      home: const Material(
        child: SingleChildScrollView(child: CloudSyncPaywall()),
      ),
    ),
  );
}

void main() {
  testWidgets('does not list NodeDex while NodeDex uploads are off', (
    tester,
  ) async {
    dotenv.loadFromString(envString: 'TEST_MODE=true');

    await tester.pumpWidget(_paywall());
    await tester.pump();

    expect(find.text(_l10n.cloudSyncTitle), findsOneWidget);
    expect(find.text(_l10n.cloudSyncAutomations), findsOneWidget);
    expect(find.text(_l10n.cloudSyncNodeDex), findsNothing);
  });

  testWidgets('lists NodeDex when NodeDex uploads are on', (tester) async {
    dotenv.loadFromString(
      envString: 'TEST_MODE=true\nNODEDEX_CLOUD_UPLOAD_ENABLED=true',
    );

    await tester.pumpWidget(_paywall());
    await tester.pump();

    expect(find.text(_l10n.cloudSyncNodeDex), findsOneWidget);
  });
}
