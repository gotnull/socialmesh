// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:socialmesh/core/widgets/glass_scaffold.dart';
import 'package:socialmesh/features/nodes/nodes_screen.dart';
import 'package:socialmesh/l10n/app_localizations.dart';

import '../../support/shell_fixture.dart';

Future<void> _pumpShell(WidgetTester tester) async {
  tester.view.physicalSize = const Size(375, 667);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await pumpMainShell(tester);
  expect(tester.takeException(), isNull);
}

void main() {
  testWidgets('Nodes consumes the keyboard inset only once inside the shell', (
    tester,
  ) async {
    await _pumpShell(tester);
    final viewport = find.descendant(
      of: find.byType(NodesScreen),
      matching: find.byType(CustomScrollView),
    );
    final initialHeight = tester.getSize(viewport).height;
    final initialBottomGap =
        tester.view.physicalSize.height - tester.getRect(viewport).bottom;

    tester.view.viewInsets = const FakeViewPadding(bottom: 216);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(tester.takeException(), isNull);
    expect(
      initialHeight - tester.getSize(viewport).height,
      closeTo(216 - initialBottomGap, 1),
    );
    final screenContext = tester.element(find.byType(GlassScaffold).first);
    expect(MediaQuery.viewInsetsOf(screenContext).bottom, 0);

    tester.view.viewInsets = FakeViewPadding.zero;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(tester.getSize(viewport).height, closeTo(initialHeight, 1));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('drawer Settings cog is announced as a Settings button', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await _pumpShell(tester);
    final l10n = lookupAppLocalizations(const Locale('en'));

    await tester.tap(find.byTooltip(l10n.navigationMenuTooltip));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(
      tester.getSemantics(find.bySemanticsLabel(l10n.settingsTitle)),
      isSemantics(
        label: l10n.settingsTitle,
        isButton: true,
        hasTapAction: true,
      ),
    );
    await tester.pumpWidget(const SizedBox.shrink());
    semantics.dispose();
  });
}
