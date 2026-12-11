// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:socialmesh/core/theme.dart';
import 'package:socialmesh/core/widgets/app_bottom_sheet.dart';
import 'package:socialmesh/core/widgets/menu_split_view.dart';
import 'package:socialmesh/core/widgets/settings_primitives.dart';
import 'package:socialmesh/l10n/app_localizations.dart';

// A menu beside the page it opens (docs/research/adaptive-ui/
// README.md, K-C36): the menu's ordinary pushes land in the page column,
// pages opened from a page stack in the column, and sheets and named routes
// still cover the window.

const _window = Size(1180, 820);
const _menuWidth = 360.0;

class _Page extends StatelessWidget {
  const _Page(this.name);
  final String name;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(name)),
    body: Column(
      children: [
        TextButton(
          onPressed: () => Navigator.of(
            context,
          ).push(MaterialPageRoute<void>(builder: (_) => _Page('$name child'))),
          child: Text('open from $name'),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text('close $name'),
        ),
      ],
    ),
  );
}

class _Menu extends StatelessWidget {
  const _Menu();

  @override
  Widget build(BuildContext context) => Scaffold(
    body: ListView(
      children: [
        for (final name in ['Radio', 'Display'])
          SettingsNavTile(
            icon: Icons.tune,
            title: name,
            onTap: () =>
                Navigator.of(context)
                    .push(MaterialPageRoute<void>(builder: (_) => _Page(name))),
          ),
        SettingsNavTile(
          icon: Icons.tune,
          title: 'Sheet',
          // As in the settings menu: the sheet's own button closes it
          // through the menu's context.
          onTap: () => AppBottomSheet.show<void>(
            context: context,
            child: TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('close sheet'),
            ),
          ),
        ),
        ListTile(
          title: const Text('Named'),
          onTap: () => Navigator.pushNamed(context, '/named'),
        ),
        // A row with its own layout, as the premium and profile rows have.
        SettingsRowCard(
          id: 'Custom',
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute<void>(builder: (_) => const _Page('Custom')),
          ),
          child: const Padding(
            padding: EdgeInsets.all(12),
            child: Text('Custom row'),
          ),
        ),
      ],
    ),
  );
}

Future<void> _pump(WidgetTester tester) async {
  tester.view.physicalSize = _window * 2;
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.darkTheme(AccentColors.magenta),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      routes: {'/named': (_) => const _Page('Named page')},
      home: const MenuSplitView(
        menuWidth: _menuWidth,
        menu: _Menu(),
        placeholderLabel: 'No setting selected',
      ),
    ),
  );
  await tester.pump(const Duration(seconds: 1));
}

Rect _rectOf(WidgetTester tester, String text) =>
    tester.getRect(find.text(text).last);

Future<void> _tap(WidgetTester tester, String text) async {
  await tester.tap(find.text(text).last);
  // The column's placeholder animates without end, so wait out the page
  // transitions instead of waiting for the frames to settle.
  await tester.pump();
  await tester.pump(const Duration(seconds: 1));
}

void main() {
  testWidgets('the menu stays visible to accessibility beside the page', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await _pump(tester);
    expect(find.bySemanticsLabel('Radio'), findsOneWidget);
    expect(find.bySemanticsLabel('No setting selected'), findsOneWidget);

    await _tap(tester, 'Radio');
    expect(find.bySemanticsLabel('Display'), findsOneWidget);
    expect(find.bySemanticsLabel('open from Radio'), findsOneWidget);
    semantics.dispose();
  });

  testWidgets('the row whose page is open is marked', (tester) async {
    final semantics = tester.ensureSemantics();
    await _pump(tester);
    final below = tester.getRect(find.text('Display'));
    await _tap(tester, 'Radio');
    expect(
      tester.getSemantics(find.text('Radio').first),
      containsSemantics(isSelected: true),
    );
    // The mark does not move the rows around it.
    expect(tester.getRect(find.text('Display')), below);
    expect(
      tester.getSemantics(find.text('Display')),
      containsSemantics(isSelected: false),
    );

    // A row that opens a sheet does not take the mark.
    await _tap(tester, 'Sheet');
    await _tap(tester, 'close sheet');
    expect(
      tester.getSemantics(find.text('Radio').first),
      containsSemantics(isSelected: true),
    );
    expect(
      tester.getSemantics(find.text('Sheet')),
      containsSemantics(isSelected: false),
    );

    // The mark goes when the page closes.
    await _tap(tester, 'close Radio');
    expect(
      tester.getSemantics(find.text('Radio').first),
      containsSemantics(isSelected: false),
    );
    semantics.dispose();
  });

  testWidgets('a row with its own layout is marked like the others', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await _pump(tester);
    await _tap(tester, 'Custom row');
    expect(
      tester.getSemantics(find.text('Custom row')),
      containsSemantics(isSelected: true),
    );
    expect(
      tester.getSemantics(find.text('Radio')),
      containsSemantics(isSelected: false),
    );
    semantics.dispose();
  });

  testWidgets('the placeholder text sits on a Material surface', (
    tester,
  ) async {
    await _pump(tester);
    expect(
      find.ancestor(
        of: find.text('No setting selected'),
        matching: find.byType(Material),
      ),
      findsWidgets,
    );
  });

  testWidgets('a page opened from the menu shows beside it', (tester) async {
    await _pump(tester);
    await _tap(tester, 'Radio');
    expect(_rectOf(tester, 'open from Radio').left, greaterThan(_menuWidth));
    // The first page in the column has no back button, as in split views.
    expect(find.byType(BackButton), findsNothing);
    expect(_rectOf(tester, 'Display').right, lessThanOrEqualTo(_menuWidth));
  });

  testWidgets('a second page from the menu replaces the first', (tester) async {
    await _pump(tester);
    await _tap(tester, 'Radio');
    await _tap(tester, 'Display');
    expect(find.text('open from Radio'), findsNothing);
    expect(find.text('open from Display'), findsOneWidget);

    await _tap(tester, 'close Display');
    expect(find.text('open from Radio'), findsNothing);
    expect(find.text('No setting selected'), findsOneWidget);
  });

  testWidgets('a page opened from a page stacks in the column', (tester) async {
    await _pump(tester);
    await _tap(tester, 'Radio');
    await _tap(tester, 'open from Radio');
    expect(
      _rectOf(tester, 'open from Radio child').left,
      greaterThan(_menuWidth),
    );

    await _tap(tester, 'close Radio child');
    expect(find.text('open from Radio'), findsOneWidget);
  });

  testWidgets('a sheet from the menu covers the window', (tester) async {
    await _pump(tester);
    await _tap(tester, 'Sheet');
    final sheet = tester.getRect(find.byType(AppBottomSheet));
    expect(sheet.width, greaterThan(_menuWidth));

    await _tap(tester, 'close sheet');
    expect(find.byType(AppBottomSheet), findsNothing);
    expect(find.text('Display'), findsOneWidget);
  });

  testWidgets('a named route from the menu covers the window', (tester) async {
    await _pump(tester);
    await _tap(tester, 'Named');
    expect(_rectOf(tester, 'open from Named page').left, lessThan(_menuWidth));
  });
}
