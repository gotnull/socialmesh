// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

// Text-only colour tokens reach WCAG 2.2 AA (4.5:1) against both the
// screen background and the card surface, for every selectable accent,
// in the dark and the light theme. Ratios are computed from the actual
// colour values.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:socialmesh/core/theme.dart';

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
    }
  });
}
