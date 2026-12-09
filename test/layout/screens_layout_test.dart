// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:socialmesh/core/accessibility_theme_adapter.dart';
import 'package:socialmesh/core/theme.dart';
import 'package:socialmesh/features/messaging/messages_container_screen.dart';
import 'package:socialmesh/features/messaging/messaging_screen.dart';
import 'package:socialmesh/features/navigation/main_shell.dart';
import 'package:socialmesh/features/nodes/node_detail_screen.dart';
import 'package:socialmesh/features/nodes/nodes_screen.dart';
import 'package:socialmesh/features/onboarding/onboarding_screen.dart';
import 'package:socialmesh/features/scanner/scanner_screen.dart';
import 'package:socialmesh/features/settings/settings_screen.dart';
import 'package:socialmesh/l10n/app_localizations.dart';
import 'package:socialmesh/models/accessibility_preferences.dart';

import '../support/layout_checks.dart';
import '../support/shell_fixture.dart';
import '../support/viewports.dart';

// Curated screen pass (docs/research/adaptive-ui/README.md, G2 and SH1).
//
// Each scenario opens one screen the way the app does (through the shell
// where it lives there) and records layout errors. Phone windows are gated
// on zero errors; large windows are reported only, as the baseline for the
// adaptive work. Every scenario also asserts the screen was reached, so a
// broken path cannot pass by rendering nothing. A screen touched by an
// adaptive change joins this list.

class _Scenario {
  const _Scenario(this.name, this.open, this.reached);

  final String name;
  final Future<void> Function(WidgetTester tester, _Variant variant) open;
  final Finder Function() reached;
}

// Appearance variants. A variant gates phone windows once today's screens
// are clean in it; until then it is reported only. Report-only variants run
// when LAYOUT_REPORT is set, which keeps the CI run inside its time budget.
class _Variant {
  const _Variant(
    this.name,
    this.brightness,
    this.textScale, {
    required this.gate,
    this.locale = const Locale('en'),
    this.accessibility = AccessibilityPreferences.defaults,
  });

  final String name;
  final Brightness brightness;
  final double textScale;
  final bool gate;
  final Locale locale;
  final AccessibilityPreferences accessibility;
}

const _variants = <_Variant>[
  _Variant('dark 1.0', Brightness.dark, 1.0, gate: true),
  _Variant('light 1.3', Brightness.light, 1.3, gate: true),
  _Variant(
    'dark ru 1.3',
    Brightness.dark,
    1.3,
    gate: true,
    locale: Locale('ru'),
  ),
  _Variant(
    'light de 1.3',
    Brightness.light,
    1.3,
    gate: true,
    locale: Locale('de'),
  ),
  _Variant(
    'dark high contrast 1.3',
    Brightness.dark,
    1.3,
    gate: true,
    accessibility: AccessibilityPreferences(contrastMode: ContrastMode.high),
  ),
  _Variant(
    'light high contrast 1.3',
    Brightness.light,
    1.3,
    gate: true,
    accessibility: AccessibilityPreferences(contrastMode: ContrastMode.high),
  ),
  _Variant(
    'dark compact 1.0',
    Brightness.dark,
    1.0,
    gate: true,
    accessibility: AccessibilityPreferences(densityMode: DensityMode.compact),
  ),
  _Variant(
    'dark large touch 1.3',
    Brightness.dark,
    1.3,
    gate: true,
    accessibility: AccessibilityPreferences(
      densityMode: DensityMode.largeTouch,
    ),
  ),
  _Variant('dark 1.6', Brightness.dark, 1.6, gate: false),
  _Variant('dark 2.0', Brightness.dark, 2.0, gate: false),
];

// Pumps a second of frames in steps, so navigation started from a post-frame
// callback (the drawer pops, then pushes) builds and finishes its transition.
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 5; i++) {
    await tester.pump(const Duration(milliseconds: 200));
  }
}

final _scenarios = <_Scenario>[
  _Scenario(
    'messages',
    (tester, v) => pumpMainShell(
      tester,
      nodes: fixtureNodes(),
      landingTab: MainShellTab.messages,
      brightness: v.brightness,
      locale: v.locale,
      accessibility: v.accessibility,
    ),
    () => find.byType(MessagesContainerScreen),
  ),
  _Scenario('node detail', (tester, v) async {
    await pumpMainShell(
      tester,
      nodes: fixtureNodes(),
      brightness: v.brightness,
      locale: v.locale,
      accessibility: v.accessibility,
    );
    await tester.tap(find.text('Fixture Node 11'));
    await _settle(tester);
  }, () => find.byType(NodeDetailScreen)),
  _Scenario('node detail, full data', (tester, v) async {
    await pumpMainShell(
      tester,
      nodes: fixtureNodes(detailed: true),
      brightness: v.brightness,
      locale: v.locale,
      accessibility: v.accessibility,
    );
    // Detailed rows are tall; the long-named node is the first one shown.
    await tester.tap(find.text('Fixture Node With A Very Long Name 0000'));
    await _settle(tester);
  }, () => find.byType(NodeDetailScreen)),
  _Scenario(
    'nodes, full data',
    (tester, v) => pumpMainShell(
      tester,
      nodes: fixtureNodes(detailed: true),
      brightness: v.brightness,
      locale: v.locale,
      accessibility: v.accessibility,
    ),
    () => find.byType(NodesScreen),
  ),
  _Scenario(
    'nodes, empty and disconnected',
    (tester, v) => pumpMainShell(
      tester,
      connected: false,
      brightness: v.brightness,
      locale: v.locale,
      accessibility: v.accessibility,
    ),
    () => find.byType(NodesScreen),
  ),
  _Scenario('device sheet', (tester, v) async {
    await pumpMainShell(
      tester,
      nodes: fixtureNodes(),
      brightness: v.brightness,
      locale: v.locale,
      accessibility: v.accessibility,
    );
    await tester.tap(find.byType(DeviceStatusButton).first);
    await _settle(tester);
  }, () => find.byType(BottomSheet)),
  _Scenario('settings', (tester, v) async {
    await pumpMainShell(
      tester,
      nodes: fixtureNodes(),
      brightness: v.brightness,
      locale: v.locale,
      accessibility: v.accessibility,
    );
    final l10n = lookupAppLocalizations(v.locale);
    await tester.tap(find.byTooltip(l10n.navigationMenuTooltip));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(
      find.descendant(
        of: find.byType(Drawer),
        matching: find.byIcon(Icons.settings_outlined),
      ),
    );
    await _settle(tester);
  }, () => find.byType(SettingsScreen)),
  _Scenario(
    'channel chat',
    (tester, v) => pumpStandaloneScreen(
      tester,
      const ChatScreen(
        type: ConversationType.channel,
        channelIndex: 0,
        title: 'Fixture Channel',
      ),
      brightness: v.brightness,
      locale: v.locale,
      accessibility: v.accessibility,
    ),
    () => find.byType(ChatScreen),
  ),
  _Scenario(
    'onboarding',
    (tester, v) => pumpStandaloneScreen(
      tester,
      const OnboardingScreen(),
      brightness: v.brightness,
      locale: v.locale,
      accessibility: v.accessibility,
    ),
    () => find.byType(OnboardingScreen),
  ),
  _Scenario(
    'scanner',
    (tester, v) => pumpStandaloneScreen(
      tester,
      const ScannerScreen(),
      brightness: v.brightness,
      locale: v.locale,
      accessibility: v.accessibility,
    ),
    () => find.byType(ScannerScreen),
  ),
];

void main() {
  final report = <String, Object>{};
  tearDownAll(() => writeLayoutReport('screens_baseline', report));

  final reporting = Platform.environment.containsKey('LAYOUT_REPORT');
  for (final variant in _variants) {
    if (!variant.gate && !reporting) continue;
    for (final scenario in _scenarios) {
      group('${variant.name} ${scenario.name}', () {
        // Large windows are report-only, so outside a report run only the
        // first variant visits them (it carries the SH1 sheet-width gate).
        final viewports = reporting || identical(variant, _variants.first)
            ? allViewports
            : phoneViewports;
        for (final viewport in viewports) {
          testWidgets(viewport.name, (tester) async {
            viewport.applyTo(tester);
            tester.platformDispatcher.textScaleFactorTestValue =
                variant.textScale;
            addTearDown(
              tester.platformDispatcher.clearTextScaleFactorTestValue,
            );
            final errors = await captureLayoutErrors(
              () => scenario.open(tester, variant),
            );
            expect(scenario.reached(), findsWidgets, reason: '$viewport');
            final scaler = MediaQuery.textScalerOf(
              tester.element(scenario.reached().first),
            );
            expect(
              scaler.scale(10),
              closeTo(10 * variant.textScale, 0.01),
              reason: 'text scale must apply',
            );
            final theme = Theme.of(tester.element(scenario.reached().first));
            final expected = AccessibilityThemeAdapter.applyPreferences(
              baseTheme: variant.brightness == Brightness.dark
                  ? AppTheme.darkTheme(AccentColors.green)
                  : AppTheme.lightTheme(AccentColors.green),
              preferences: variant.accessibility,
            );
            expect(
              theme.visualDensity,
              expected.visualDensity,
              reason: 'density must apply',
            );
            expect(
              theme.colorScheme,
              expected.colorScheme,
              reason: 'contrast must apply',
            );

            if (scenario.name == 'device sheet') {
              // SH1: Material 3 caps modal sheets at 640 wide. BottomSheet
              // itself spans the window and centres the capped sheet, so
              // the sheet's Material is what gets measured.
              final sheet = find.descendant(
                of: find.byType(BottomSheet).first,
                matching: find.byType(Material),
              );
              expect(
                tester.getSize(sheet.first).width,
                lessThanOrEqualTo(640),
                reason: '$viewport',
              );
            }

            final summary = summariseErrors(errors);
            if (viewport.compact && variant.gate) {
              expect(summary, isEmpty, reason: '$viewport');
            } else {
              report['${variant.name} / ${scenario.name} / $viewport'] =
                  summary;
            }
            await unmountShell(tester);
          });
        }
      });
    }
  }
}
