// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

// The app-wide limit on text size stays in place, while a subtree wrapped
// in FullSystemTextScale gets the platform's full size back when the
// user's text-size setting is "system". The app scope also folds the
// platform reduce-motion signals into disableAnimations.

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:socialmesh/core/widgets/platform_text_scale.dart';
import 'package:socialmesh/providers/accessibility_providers.dart';

double _scaleIn(WidgetTester tester, Key key) =>
    MediaQuery.textScalerOf(tester.element(find.byKey(key))).scale(1);

Future<void> _pump(
  WidgetTester tester, {
  required bool followsSystem,
  double platformScale = 3.0,
  bool reduceMotionPreference = false,
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        useSystemTextScaleProvider.overrideWith((_) => followsSystem),
      ],
      child: MediaQuery(
        data: MediaQueryData(textScaler: TextScaler.linear(platformScale)),
        child: AppMediaQueryScope(
          // What main.dart passes: the platform scaler limited to 1.3.
          textScaler: TextScaler.linear(platformScale)
              .clamp(maxScaleFactor: 1.3),
          reduceMotionPreference: reduceMotionPreference,
          child: const Column(
            children: [
              SizedBox(key: Key('elsewhere')),
              FullSystemTextScale(child: SizedBox(key: Key('handshake'))),
            ],
          ),
        ),
      ),
    ),
  );
}

void main() {
  testWidgets('system setting: Handshake follows the full platform size; '
      'other screens keep the limit', (tester) async {
    await _pump(tester, followsSystem: true);
    expect(_scaleIn(tester, const Key('elsewhere')), 1.3);
    expect(_scaleIn(tester, const Key('handshake')), 3.0);
  });

  testWidgets('an explicit size chosen in the app is left as it is', (
    tester,
  ) async {
    await _pump(tester, followsSystem: false);
    expect(_scaleIn(tester, const Key('handshake')), 1.3);
  });

  testWidgets('the app reduce-motion setting reaches disableAnimations', (
    tester,
  ) async {
    await _pump(tester, followsSystem: true, reduceMotionPreference: true);
    final context = tester.element(find.byKey(const Key('handshake')));
    expect(MediaQuery.disableAnimationsOf(context), isTrue);
  });

  testWidgets('the iOS Reduce Motion switch reaches disableAnimations and '
      'rebuilds when it changes', (tester) async {
    await _pump(tester, followsSystem: true);
    final key = const Key('handshake');
    expect(
      MediaQuery.disableAnimationsOf(tester.element(find.byKey(key))),
      isFalse,
    );
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(reduceMotion: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await tester.pump();
    expect(
      MediaQuery.disableAnimationsOf(tester.element(find.byKey(key))),
      isTrue,
    );
  });
}
