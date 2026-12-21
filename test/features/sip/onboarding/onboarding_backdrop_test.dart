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

  double seconds(WidgetTester tester) => OnboardingBackdrop.debugElapsedSeconds(
    tester.state<State<OnboardingBackdrop>>(find.byType(OnboardingBackdrop)),
  );

  /// Pumps [total] in 50 ms frames and checks after each that the motion
  /// moved forward by a frame and never jumped back.
  Future<void> run(WidgetTester tester, Duration total) async {
    const frame = Duration(milliseconds: 50);
    for (var i = 0; i < total.inMilliseconds ~/ frame.inMilliseconds; i++) {
      final before = seconds(tester);
      await tester.pump(frame);
      final step = seconds(tester) - before;
      expect(step, greaterThan(0), reason: 'frame $i');
      expect(step, lessThanOrEqualTo(0.1), reason: 'frame $i');
    }
  }

  testWidgets('keeps moving forward across the old 14 s and 28 s cycle '
      'ends, never starting over', (tester) async {
    await tester.pumpWidget(_backdrop());
    await tester.pump();
    await run(tester, const Duration(seconds: 30));
    expect(seconds(tester), greaterThan(28));
  });

  testWidgets('a pause holds the motion, and resuming continues from where '
      'it stopped', (tester) async {
    Widget host({required bool active}) => MaterialApp(
      home: OnboardingBackdrop(accent: Colors.blue, active: active),
    );
    await tester.pumpWidget(host(active: true));
    await tester.pump();
    await run(tester, const Duration(seconds: 5));
    final paused = seconds(tester);
    await tester.pumpWidget(host(active: false));
    await tester.pump(const Duration(seconds: 20));
    expect(seconds(tester), closeTo(paused, 0.1));
    expect(tester.hasRunningAnimations, isFalse);

    await tester.pumpWidget(host(active: true));
    await tester.pump();
    await run(tester, const Duration(seconds: 2));
    // From where it stopped: neither back to 0 nor 20 s on.
    expect(seconds(tester), greaterThan(paused + 1.5));
    expect(seconds(tester), lessThan(paused + 3));
  });

  testWidgets('is still under the iOS Reduce Motion switch', (tester) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(reduceMotion: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await tester.pumpWidget(_backdrop());
    expect(tester.hasRunningAnimations, isFalse);
  });
}
