// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

import 'dart:ui';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:socialmesh/core/utils/reduce_motion.dart';

class _Features implements AccessibilityFeatures {
  const _Features({this.reduceMotion = false});

  @override
  final bool reduceMotion;

  @override
  dynamic noSuchMethod(Invocation invocation) => false;
}

Future<bool> _probe(
  WidgetTester tester, {
  bool disableAnimations = false,
}) async {
  late bool result;
  await tester.pumpWidget(
    MediaQuery(
      data: MediaQueryData(disableAnimations: disableAnimations),
      child: Builder(
        builder: (context) {
          result = shouldReduceMotion(context);
          return const SizedBox.shrink();
        },
      ),
    ),
  );
  return result;
}

void main() {
  testWidgets('false when neither flag is set', (tester) async {
    expect(await _probe(tester), isFalse);
  });

  testWidgets('true when MediaQuery disables animations', (tester) async {
    expect(await _probe(tester, disableAnimations: true), isTrue);
  });

  testWidgets('true when only the iOS Reduce Motion switch is on', (
    tester,
  ) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue = const _Features(
      reduceMotion: true,
    );
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    expect(await _probe(tester), isTrue);
  });
}
