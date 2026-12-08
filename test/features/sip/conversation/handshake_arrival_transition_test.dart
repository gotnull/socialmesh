// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

// The arrival transition: an entry that arrived while the screen is open
// grows in from zero height and keeps its own horizontal alignment (an
// outgoing bubble stays on the right); anything else, and everything when
// reduced motion is on, appears at full height at once and never replays.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:socialmesh/features/sip/conversation/handshake_arrival_transition.dart';

void main() {
  const box = Key('box');

  Future<void> pump(
    WidgetTester tester, {
    required bool animate,
    bool reduceMotion = false,
  }) {
    return tester.pumpWidget(
      MediaQuery(
        data: MediaQueryData(disableAnimations: reduceMotion),
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: Align(
            alignment: Alignment.bottomCenter,
            child: HandshakeArrivalTransition(
              animate: animate,
              outbound: true,
              child: const SizedBox(key: box, width: 100, height: 60),
            ),
          ),
        ),
      ),
    );
  }

  double height(WidgetTester tester) =>
      tester.getSize(find.byType(HandshakeArrivalTransition)).height;

  testWidgets('an arrival grows from zero to full height', (tester) async {
    await pump(tester, animate: true);
    expect(height(tester), lessThan(1));
    await tester.pump(const Duration(milliseconds: 100));
    expect(height(tester), allOf(greaterThan(0), lessThan(60)));
    await tester.pump(HandshakeArrivalTransition.duration);
    expect(height(tester), 60);
  });

  testWidgets('an entry that was already there appears at full height', (
    tester,
  ) async {
    await pump(tester, animate: false);
    expect(height(tester), 60);
  });

  testWidgets('reduced motion shows an arrival at full height at once', (
    tester,
  ) async {
    await pump(tester, animate: true, reduceMotion: true);
    expect(height(tester), 60);
  });

  testWidgets('a rebuild never replays the animation', (tester) async {
    await pump(tester, animate: true);
    await tester.pump(HandshakeArrivalTransition.duration);
    await pump(tester, animate: true);
    expect(height(tester), 60);
  });

  testWidgets('an outgoing message keeps its right alignment while and '
      'after it grows in', (tester) async {
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: 400,
            child: HandshakeArrivalTransition(
              animate: true,
              outbound: true,
              // As the message item lays out an outgoing bubble.
              child: const Padding(
                padding: EdgeInsets.only(left: 64),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [SizedBox(key: box, width: 100, height: 60)],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(HandshakeArrivalTransition.duration);
    expect(tester.getTopRight(find.byKey(box)).dx, 400);
  });
}
