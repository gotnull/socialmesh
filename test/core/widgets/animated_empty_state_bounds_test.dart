// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

// AnimatedEmptyState: every orb and glow is drawn inside the illustration
// box, the title starts below that box, and the title is one typeface
// (the surrounding DefaultTextStyle) across its plain and gradient runs,
// and a screen reader hears the whole title, keyword included.

import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:socialmesh/core/widgets/animated_empty_state.dart';

const _config = AnimatedEmptyStateConfig(
  icons: [Icons.handshake_outlined],
  taglines: ['One instruction.'],
  titlePrefix: 'Looking for ',
  titleKeyword: 'people',
  titleSuffix: 'nearby',
);

void main() {
  group('orb geometry', () {
    const boxRadius = kEmptyStateIllustrationRadius;

    test('the furthest orb at any phase, wobble and tilt stays inside the '
        'box with its glow', () {
      final random = Random(7);
      const maxRaw = 170.0;
      for (var i = 0; i < 2000; i++) {
        final size = 8 + random.nextDouble() * 8;
        final blurSigma = random.nextBool() ? 6 + random.nextDouble() * 6 : 0.0;
        final angle = random.nextDouble() * 2 * pi;
        final rawDistance = random.nextDouble() * maxRaw;
        final reach = floatingOrbReach(
          size: size,
          glowSpread: 2,
          blurSigma: blurSigma,
        );
        final offset = floatingOrbOffset(
          raw: Offset(cos(angle), sin(angle)) * rawDistance,
          maxRawDistance: maxRaw,
          reach: reach,
          boxRadius: boxRadius,
        );
        expect(offset.distance + reach, lessThanOrEqualTo(boxRadius + 1e-9));
      }
    });

    test('an offset past the stated maximum is still held inside', () {
      final reach = floatingOrbReach(size: 16, glowSpread: 2, blurSigma: 12);
      final offset = floatingOrbOffset(
        raw: const Offset(500, 0),
        maxRawDistance: 100,
        reach: reach,
        boxRadius: boxRadius,
      );
      expect(offset.distance + reach, lessThanOrEqualTo(boxRadius + 1e-9));
    });

    test('reach counts the orb, its glow and its blur', () {
      final plain = floatingOrbReach(size: 10, glowSpread: 2, blurSigma: 0);
      final blurred = floatingOrbReach(size: 10, glowSpread: 2, blurSigma: 6);
      expect(plain, greaterThan(5 + 2));
      expect(blurred, closeTo(plain + 18, 1e-9));
    });
  });

  Future<void> pump(WidgetTester tester, {double width = 375}) async {
    tester.view.physicalSize = Size(width, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(
            size: Size(width, 1600),
            disableAnimations: true,
          ),
          child: const Scaffold(
            body: DefaultTextStyle(
              style: TextStyle(fontFamily: 'BrandFont', fontSize: 14),
              child: AnimatedEmptyState(config: _config),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  testWidgets('the title starts below the illustration box', (tester) async {
    await pump(tester);
    final box = find.byWidgetPredicate(
      (w) =>
          w is SizedBox &&
          w.width == kEmptyStateIllustrationRadius * 2 &&
          w.height == kEmptyStateIllustrationRadius * 2,
    );
    expect(box, findsOneWidget);
    final title = find.byWidgetPredicate(
      (w) => w is Text && w.textSpan != null,
    );
    expect(
      tester.getTopLeft(title).dy,
      greaterThanOrEqualTo(tester.getBottomLeft(box).dy),
    );
  });

  testWidgets('a narrow phone shrinks the box to fit', (tester) async {
    await pump(tester, width: 320);
    expect(tester.takeException(), isNull);
    final box = tester.widget<SizedBox>(
      find.byWidgetPredicate(
        (w) =>
            w is SizedBox &&
            w.width != null &&
            w.width == w.height &&
            w.width! > 200,
      ),
    );
    expect(box.width, lessThanOrEqualTo(320 - 64));
  });

  testWidgets('every run of the title uses the surrounding typeface', (
    tester,
  ) async {
    await pump(tester);
    final paragraphs = tester.widgetList<RichText>(find.byType(RichText)).where(
      (r) {
        final plain = r.text.toPlainText();
        return plain.contains('Looking for') || plain.contains('people');
      },
    ).toList();
    expect(paragraphs, isNotEmpty);
    for (final paragraph in paragraphs) {
      expect(paragraph.text.style?.fontFamily, 'BrandFont');
    }
  });

  testWidgets('a screen reader hears the whole title as one heading', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await pump(tester);
    final title = find.bySemanticsLabel('Looking for people nearby');
    expect(title, findsOneWidget);
    expect(tester.getSemantics(title).flagsCollection.isHeader, isTrue);
    expect(find.bySemanticsLabel(RegExp(r'^people$')), findsNothing);
    semantics.dispose();
  });
}
