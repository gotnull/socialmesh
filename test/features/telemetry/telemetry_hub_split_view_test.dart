// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)
import 'package:flutter/material.dart' hide Viewport;
import 'package:flutter_test/flutter_test.dart';
import 'package:socialmesh/core/layout/adaptive_layout.dart';
import 'package:socialmesh/core/widgets/menu_split_view.dart';
import 'package:socialmesh/features/telemetry/device_metrics_log_screen.dart';
import 'package:socialmesh/features/telemetry/telemetry_hub_screen.dart';
import 'package:socialmesh/l10n/app_localizations.dart';

import '../../support/shell_fixture.dart';
import '../../support/viewports.dart';

// Telemetry on two-pane windows: the menu beside the open log
// (docs/research/adaptive-ui/README.md, K-C36). Phones keep one page.

Viewport _viewport(String name) =>
    allViewports.firstWhere((v) => v.name == name);

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 5; i++) {
    await tester.pump(const Duration(milliseconds: 200));
  }
}

void main() {
  testWidgets('a large window opens a log beside the menu', (tester) async {
    _viewport('iPad Air 11 landscape').applyTo(tester);
    await pumpStandaloneScreen(
      tester,
      const TelemetryHubScreen(),
      adaptiveLayout: true,
    );
    expect(find.byType(MenuSplitView), findsOneWidget);
    expect(find.text('No log selected'), findsOneWidget);

    final l10n = lookupAppLocalizations(const Locale('en'));
    await tester.tap(find.text(l10n.settingsTileDeviceMetricsTitle));
    await _settle(tester);
    expect(
      tester.getRect(find.byType(DeviceMetricsLogScreen)).left,
      greaterThan(AdaptiveLayout.listPreferredWidth),
    );
    await unmountShell(tester);
  });

  testWidgets('a phone keeps one page', (tester) async {
    _viewport('iPhone SE portrait').applyTo(tester);
    await pumpStandaloneScreen(
      tester,
      const TelemetryHubScreen(),
      adaptiveLayout: true,
    );
    expect(find.byType(MenuSplitView), findsNothing);
    await unmountShell(tester);
  });
}
