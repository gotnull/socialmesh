// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

// The introduction backdrop is drawn still when either reduced-motion
// signal is on, the iOS Reduce Motion switch included.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:socialmesh/features/sip/onboarding/animation/onboarding_backdrop.dart';

Widget _backdrop() =>
    const MaterialApp(home: OnboardingBackdrop(accent: Colors.blue));

void main() {
  testWidgets('moves when no reduced-motion signal is on', (tester) async {
    await tester.pumpWidget(_backdrop());
    expect(tester.hasRunningAnimations, isTrue);
  });

  testWidgets('is still under the iOS Reduce Motion switch', (tester) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(reduceMotion: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await tester.pumpWidget(_backdrop());
    expect(tester.hasRunningAnimations, isFalse);
  });
}
