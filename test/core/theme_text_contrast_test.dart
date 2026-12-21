// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

// Text-only colour tokens reach WCAG 2.2 AA (4.5:1) against both the
// screen background and the card surface, for every selectable accent,
// in the dark and the light theme, and every fill under white text (primary
// buttons, confirm buttons, outgoing bubbles) reaches 4.5:1 with it. Ratios
// are computed from the actual colour values.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:socialmesh/core/theme.dart';
import 'package:socialmesh/core/widgets/app_bottom_sheet.dart';
import 'package:socialmesh/core/widgets/primary_gradient_button.dart';

void main() {
  const themes = {
    'dark': [AppTheme.darkBackground, AppTheme.darkCard],
    'light': [AppTheme.lightBackground, AppTheme.lightCard],
  };

  test('the contrast ratio matches the WCAG definition', () {
    expect(TextContrast.ratio(Colors.white, Colors.black), closeTo(21, 0.01));
    expect(TextContrast.ratio(Colors.white, Colors.white), closeTo(1, 0.001));
    // The values the accessibility review measured for the dark theme.
    expect(
      TextContrast.ratio(AccentColors.magenta, AppTheme.darkBackground),
      closeTo(3.64, 0.02),
    );
    expect(
      TextContrast.ratio(SemanticColors.error, AppTheme.darkCard),
      closeTo(3.52, 0.02),
    );
  });

  for (final theme in themes.entries) {
    final surfaces = theme.value;
    test('${theme.key} theme: every accent as text reaches 4.5:1 on the '
        'background and the card', () {
      for (final accent in AccentColors.all) {
        final text = TextContrast.readableOn(accent, surfaces: surfaces);
        for (final surface in surfaces) {
          expect(
            TextContrast.ratio(text, surface),
            greaterThanOrEqualTo(TextContrast.minimumTextContrast),
            reason:
                'accent ${accent.toARGB32().toRadixString(16)} on '
                '${surface.toARGB32().toRadixString(16)}',
          );
        }
      }
    });

    test('${theme.key} theme: error as text reaches 4.5:1 on the background '
        'and the card', () {
      final text = TextContrast.readableOn(
        SemanticColors.error,
        surfaces: surfaces,
      );
      for (final surface in surfaces) {
        expect(
          TextContrast.ratio(text, surface),
          greaterThanOrEqualTo(TextContrast.minimumTextContrast),
        );
      }
    });
  }

  test('a colour that already passes is left unchanged', () {
    expect(
      TextContrast.readableOn(Colors.white, surfaces: themes['dark']!),
      Colors.white,
    );
  });

  testWidgets('the context tokens follow the active theme', (tester) async {
    for (final data in [
      AppTheme.darkTheme(AccentColors.magenta),
      AppTheme.lightTheme(AccentColors.magenta),
    ]) {
      late BuildContext captured;
      await tester.pumpWidget(
        MaterialApp(
          theme: data,
          home: Builder(
            builder: (context) {
              captured = context;
              return const SizedBox.shrink();
            },
          ),
        ),
      );
      for (final surface in [captured.background, captured.card]) {
        expect(
          TextContrast.ratio(captured.accentTextColor, surface),
          greaterThanOrEqualTo(TextContrast.minimumTextContrast),
        );
        expect(
          TextContrast.ratio(captured.errorTextColor, surface),
          greaterThanOrEqualTo(TextContrast.minimumTextContrast),
        );
      }
      for (final fill in [captured.accentFillColor, captured.errorFillColor]) {
        expect(
          TextContrast.ratio(SemanticColors.onAccent, fill),
          greaterThanOrEqualTo(TextContrast.minimumTextContrast),
        );
      }
    }
  });

  group('fills under white text', () {
    test('the raw magenta and error red fail with white, as measured', () {
      expect(
        TextContrast.ratio(SemanticColors.onAccent, AccentColors.magenta),
        closeTo(4.18, 0.02),
      );
      expect(
        TextContrast.ratio(SemanticColors.onAccent, SemanticColors.error),
        closeTo(3.76, 0.02),
      );
    });

    test('every accent and the error colour as a fill, and the darker far '
        'stop of its gradient, reach 4.5:1 with white', () {
      for (final colour in [...AccentColors.all, SemanticColors.error]) {
        final fill = TextContrast.fillFor(colour);
        final shade = TextContrast.fillShade(fill);
        for (final c in [fill, shade]) {
          expect(
            TextContrast.ratio(SemanticColors.onAccent, c),
            greaterThanOrEqualTo(TextContrast.minimumTextContrast),
            reason: colour.toARGB32().toRadixString(16),
          );
        }
      }
    });

    test('a fill that already passes is left unchanged', () {
      expect(TextContrast.fillFor(Colors.black), Colors.black);
    });

    testWidgets('the primary button keeps its white label readable across '
        'its whole gradient', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme(AccentColors.magenta),
          home: Scaffold(
            body: PrimaryGradientButton(label: 'Send', onPressed: () {}),
          ),
        ),
      );
      final box = tester
          .widgetList<Container>(
            find.descendant(
              of: find.byType(PrimaryGradientButton),
              matching: find.byType(Container),
            ),
          )
          .map((c) => c.decoration)
          .whereType<BoxDecoration>()
          .firstWhere((d) => d.gradient != null);
      for (final stop in box.gradient!.colors) {
        expect(stop.a, 1.0, reason: 'no see-through stop');
        expect(
          TextContrast.ratio(SemanticColors.onAccent, stop),
          greaterThanOrEqualTo(TextContrast.minimumTextContrast),
        );
      }
    });

    testWidgets('a destructive confirm has a readable red button and Cancel', (
      tester,
    ) async {
      final theme = AppTheme.darkTheme(AccentColors.magenta);
      await tester.pumpWidget(
        MaterialApp(
          theme: theme,
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => AppBottomSheet.showConfirm(
                  context: context,
                  title: 'Delete?',
                  message: 'Gone from this phone.',
                  confirmLabel: 'Delete',
                  cancelLabel: 'Cancel',
                  isDestructive: true,
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      final confirm = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'Delete'),
      );
      final fill = confirm.style!.backgroundColor!.resolve({})!;
      expect(
        TextContrast.ratio(SemanticColors.onAccent, fill),
        greaterThanOrEqualTo(TextContrast.minimumTextContrast),
      );
      final cancel = tester.widget<OutlinedButton>(
        find.widgetWithText(OutlinedButton, 'Cancel'),
      );
      final cancelText = cancel.style!.foregroundColor!.resolve({})!;
      expect(
        TextContrast.ratio(cancelText, AppTheme.darkCard),
        greaterThanOrEqualTo(TextContrast.minimumTextContrast),
      );
    });
  });
}
