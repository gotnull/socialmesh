// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:socialmesh/features/messaging/messages_container_screen.dart';
import 'package:socialmesh/features/messaging/messaging_screen.dart';
import 'package:socialmesh/features/navigation/main_shell.dart';
import 'package:socialmesh/features/nodes/node_detail_screen.dart';
import 'package:socialmesh/features/onboarding/onboarding_screen.dart';
import 'package:socialmesh/features/scanner/scanner_screen.dart';
import 'package:socialmesh/features/settings/settings_screen.dart';
import 'package:socialmesh/l10n/app_localizations.dart';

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
  final Future<void> Function(WidgetTester tester) open;
  final Finder Function() reached;
}

final _l10n = lookupAppLocalizations(const Locale('en'));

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
    (tester) => pumpMainShell(
      tester,
      nodes: fixtureNodes(),
      landingTab: MainShellTab.messages,
    ),
    () => find.byType(MessagesContainerScreen),
  ),
  _Scenario('node detail', (tester) async {
    await pumpMainShell(tester, nodes: fixtureNodes());
    await tester.tap(find.text('Fixture Node 11'));
    await _settle(tester);
  }, () => find.byType(NodeDetailScreen)),
  _Scenario('device sheet', (tester) async {
    await pumpMainShell(tester, nodes: fixtureNodes());
    await tester.tap(find.byType(DeviceStatusButton).first);
    await _settle(tester);
  }, () => find.byType(BottomSheet)),
  _Scenario('settings', (tester) async {
    await pumpMainShell(tester, nodes: fixtureNodes());
    await tester.tap(find.byTooltip(_l10n.navigationMenuTooltip));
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
    (tester) => pumpStandaloneScreen(
      tester,
      const ChatScreen(
        type: ConversationType.channel,
        channelIndex: 0,
        title: 'Fixture Channel',
      ),
    ),
    () => find.byType(ChatScreen),
  ),
  _Scenario(
    'onboarding',
    (tester) => pumpStandaloneScreen(tester, const OnboardingScreen()),
    () => find.byType(OnboardingScreen),
  ),
  _Scenario(
    'scanner',
    (tester) => pumpStandaloneScreen(tester, const ScannerScreen()),
    () => find.byType(ScannerScreen),
  ),
];

void main() {
  final report = <String, Object>{};
  tearDownAll(() => writeLayoutReport('screens_baseline', report));

  for (final scenario in _scenarios) {
    group(scenario.name, () {
      for (final viewport in allViewports) {
        testWidgets(viewport.name, (tester) async {
          viewport.applyTo(tester);
          final errors = await captureLayoutErrors(() => scenario.open(tester));
          expect(scenario.reached(), findsWidgets, reason: '$viewport');

          if (scenario.name == 'device sheet') {
            // SH1: Material 3 caps modal sheets at 640 wide. BottomSheet
            // itself spans the window and centres the capped sheet, so the
            // sheet's Material is what gets measured.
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
          if (viewport.compact) {
            expect(summary, isEmpty, reason: '$viewport');
          } else {
            report['${scenario.name} / $viewport'] = summary;
          }
          await unmountShell(tester);
        });
      }
    });
  }
}
