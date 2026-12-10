// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)
import 'package:flutter/material.dart'
    show BackButton, Drawer, Icons, IndexedStack, Locale, Text, TextSelection;
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';
import 'package:socialmesh/core/layout/adaptive_layout.dart';
import 'package:socialmesh/core/widgets/countdown_banner.dart';
import 'package:socialmesh/features/meshcore/widgets/meshcore_shell_nav_bar_item.dart';
import 'package:socialmesh/features/navigation/widgets/nav_bar_item.dart';
import 'package:socialmesh/features/nodes/nodes_screen.dart';
import 'package:socialmesh/features/settings/privacy_settings_screen.dart';
import 'package:socialmesh/features/settings/settings_screen.dart';
import 'package:socialmesh/core/widgets/menu_split_view.dart';
import 'package:socialmesh/l10n/app_localizations.dart';

import '../support/layout_checks.dart';
import '../support/shell_fixture.dart';
import '../support/viewports.dart';

// MainShell with the adaptive layout switched on (docs/research/adaptive-ui/
// README.md, C1): the rail on large windows, the bottom bar on phones,
// content at the full window width, and the open tab kept across layout
// changes.

Viewport _viewport(String name) =>
    allViewports.firstWhere((v) => v.name == name);

final _phone = _viewport('iPhone SE portrait');
final _wide = _viewport('iPad Air 11 landscape');
final _portrait = _viewport('iPad Air 11 portrait');
// The narrowest iPad, where the list and detail do not both fit in portrait.
final _narrowLarge = _viewport('iPad mini portrait');

// Navigation items sit in the rail when every one starts inside the rail's
// width, and in the bottom bar when every one sits in the window's bottom
// band.
bool _inRail(WidgetTester tester, [Type item = NavBarItem]) => tester
    .widgetList(find.byType(item))
    .map((w) => tester.getRect(find.byWidget(w)))
    .every((r) => r.right <= AdaptiveLayout.railWidth);

bool _inBottomBar(WidgetTester tester, Viewport v, [Type item = NavBarItem]) =>
    tester
        .widgetList(find.byType(item))
        .map((w) => tester.getRect(find.byWidget(w)))
        .every((r) => r.top >= v.size.height - 120);

Future<void> _resize(WidgetTester tester, Viewport v) async {
  v.applyTo(tester);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
}

void main() {
  testWidgets('a large window shows the rail instead of the bottom bar', (
    tester,
  ) async {
    _wide.applyTo(tester);
    await pumpMainShell(tester, nodes: fixtureNodes(), adaptiveLayout: true);
    expect(find.byType(NavBarItem), findsNWidgets(4));
    expect(_inRail(tester), isTrue);
    await unmountShell(tester);
  });

  testWidgets('a phone keeps the bottom bar with the switch on', (
    tester,
  ) async {
    _phone.applyTo(tester);
    await pumpMainShell(tester, nodes: fixtureNodes(), adaptiveLayout: true);
    expect(_inBottomBar(tester, _phone), isTrue);
    await unmountShell(tester);
  });

  testWidgets('with the switch off a large window keeps the bottom bar', (
    tester,
  ) async {
    _wide.applyTo(tester);
    await pumpMainShell(tester, nodes: fixtureNodes());
    expect(_inBottomBar(tester, _wide), isTrue);
    await unmountShell(tester);
  });

  // T0: the open tab's State survives every change of layout.
  testWidgets('the open tab keeps its state when the layout changes', (
    tester,
  ) async {
    _wide.applyTo(tester);
    await pumpMainShell(tester, nodes: fixtureNodes(), adaptiveLayout: true);
    final original = tester.state(find.byType(NodesScreen));

    await _resize(tester, _phone);
    expect(_inBottomBar(tester, _phone), isTrue);
    expect(identical(tester.state(find.byType(NodesScreen)), original), isTrue);

    await _resize(tester, _wide);
    expect(_inRail(tester), isTrue);
    expect(identical(tester.state(find.byType(NodesScreen)), original), isTrue);
    await unmountShell(tester);
  });

  // Rail items are narrow: a label keeps its words whole in every language,
  // shrinking to fit instead of breaking mid-word.
  for (final locale in AppLocalizations.supportedLocales) {
    testWidgets('rail labels stay on one line in ${locale.languageCode}', (
      tester,
    ) async {
      _wide.applyTo(tester);
      await pumpMainShell(
        tester,
        nodes: fixtureNodes(),
        adaptiveLayout: true,
        locale: locale,
      );
      final labels = find.descendant(
        of: find.byType(NavBarItem),
        matching: find.byType(Text),
      );
      expect(labels, findsWidgets);
      for (final label in labels.evaluate()) {
        final paragraph = label.renderObject! as RenderParagraph;
        final lines = paragraph
            .getBoxesForSelection(
              TextSelection(
                baseOffset: 0,
                extentOffset: paragraph.text.toPlainText().length,
              ),
            )
            .map((box) => box.top)
            .toSet();
        expect(lines.length, 1, reason: paragraph.text.toPlainText());
      }
      await unmountShell(tester);
    });
  }

  // CB1: the countdown banner shows in both layouts.
  for (final v in [_phone, _wide]) {
    testWidgets('the countdown banner shows on $v', (tester) async {
      v.applyTo(tester);
      await pumpMainShell(
        tester,
        nodes: fixtureNodes(),
        countdowns: true,
        adaptiveLayout: true,
      );
      expect(find.byType(CountdownBanner), findsOneWidget);
      await unmountShell(tester);
    });
  }

  testWidgets('an 11-inch iPad in portrait shows the rail', (tester) async {
    _portrait.applyTo(tester);
    await pumpMainShell(tester, nodes: fixtureNodes(), adaptiveLayout: true);
    expect(_inRail(tester), isTrue);
    await unmountShell(tester);
  });

  testWidgets('a single-pane large window uses the full width', (tester) async {
    _narrowLarge.applyTo(tester);
    await pumpMainShell(tester, nodes: fixtureNodes(), adaptiveLayout: true);
    expect(_inBottomBar(tester, _narrowLarge), isTrue);
    expect(
      tester.getSize(find.byType(NodesScreen)).width,
      _narrowLarge.size.width,
    );
    await unmountShell(tester);
  });

  testWidgets('a phone uses the full width', (tester) async {
    _phone.applyTo(tester);
    await pumpMainShell(tester, nodes: fixtureNodes(), adaptiveLayout: true);
    expect(tester.getSize(find.byType(NodesScreen)).width, _phone.size.width);
    await unmountShell(tester);
  });

  // G2 for the adaptive layout: every large window lays out without errors.
  group('large windows lay out without errors', () {
    for (final v in largeViewports) {
      testWidgets('$v', (tester) async {
        v.applyTo(tester);
        final errors = await captureLayoutErrors(
          () => pumpMainShell(
            tester,
            nodes: fixtureNodes(),
            adaptiveLayout: true,
          ),
        );
        expect(summariseErrors(errors), isEmpty);
        await unmountShell(tester);
      });
    }
  });
  // Settings opens over the shell from the side menu and lays itself out:
  // the menu beside the page on two-pane windows (K-C36).
  Future<void> openSettings(WidgetTester tester) async {
    final l10n = lookupAppLocalizations(const Locale('en'));
    await tester.tap(find.byTooltip(l10n.navigationMenuTooltip).first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(
      find.descendant(
        of: find.byType(Drawer),
        matching: find.byIcon(Icons.settings_outlined),
      ),
    );
    // The drawer closes, then the page is pushed and slides in.
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
  }

  testWidgets('settings shows its menu beside the page on a large window', (
    tester,
  ) async {
    _wide.applyTo(tester);
    await pumpMainShell(tester, nodes: fixtureNodes(), adaptiveLayout: true);
    await openSettings(tester);
    expect(find.byType(MenuSplitView), findsOneWidget);
    expect(tester.getSize(find.byType(SettingsScreen)).width, _wide.size.width);

    // A menu row opens its page in the page column, beside the menu.
    final l10n = lookupAppLocalizations(const Locale('en'));
    await tester.tap(find.text(l10n.settingsTilePrivacyTitle).first);
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(
      tester.getRect(find.byType(PrivacySettingsScreen)).left,
      greaterThan(AdaptiveLayout.listPreferredWidth),
    );

    // The menu's back button closes Settings.
    await tester.tap(
      find
          .descendant(
            of: find.byType(MenuSplitView),
            matching: find.byType(BackButton),
          )
          .first,
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(SettingsScreen), findsNothing);
    await unmountShell(tester);
  });

  testWidgets('settings on a phone keeps one page', (tester) async {
    _phone.applyTo(tester);
    await pumpMainShell(tester, nodes: fixtureNodes(), adaptiveLayout: true);
    await openSettings(tester);
    expect(find.byType(SettingsScreen), findsOneWidget);
    expect(find.byType(MenuSplitView), findsNothing);
    await unmountShell(tester);
  });

  group('MeshCoreShell', () {
    testWidgets('a large window shows the rail', (tester) async {
      _wide.applyTo(tester);
      await pumpMeshCoreShell(tester, adaptiveLayout: true);
      expect(_inRail(tester, MeshCoreNavBarItem), isTrue);
      await unmountShell(tester);
    });

    testWidgets('a phone keeps the bottom bar', (tester) async {
      _phone.applyTo(tester);
      await pumpMeshCoreShell(tester, adaptiveLayout: true);
      expect(_inBottomBar(tester, _phone, MeshCoreNavBarItem), isTrue);
      await unmountShell(tester);
    });

    testWidgets('the tabs keep their state when the layout changes', (
      tester,
    ) async {
      _wide.applyTo(tester);
      await pumpMeshCoreShell(tester, adaptiveLayout: true);
      final tabs = find.byType(IndexedStack);
      final original = tester.element(tabs);

      await _resize(tester, _phone);
      expect(_inBottomBar(tester, _phone, MeshCoreNavBarItem), isTrue);
      expect(identical(tester.element(tabs), original), isTrue);

      await _resize(tester, _wide);
      expect(identical(tester.element(tabs), original), isTrue);
      await unmountShell(tester);
    });

    testWidgets('a single-pane large window uses the full width', (
      tester,
    ) async {
      _narrowLarge.applyTo(tester);
      await pumpMeshCoreShell(tester, adaptiveLayout: true);
      expect(
        tester.getSize(find.byType(IndexedStack)).width,
        _narrowLarge.size.width,
      );
      await unmountShell(tester);
    });

    group('large windows lay out without errors', () {
      for (final v in largeViewports) {
        testWidgets('$v', (tester) async {
          v.applyTo(tester);
          final errors = await captureLayoutErrors(
            () => pumpMeshCoreShell(tester, adaptiveLayout: true),
          );
          expect(summariseErrors(errors), isEmpty);
          await unmountShell(tester);
        });
      }
    });
  });
}
