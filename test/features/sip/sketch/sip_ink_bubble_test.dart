// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:socialmesh/features/sip/sketch/sip_ink_bubble.dart';
import 'package:socialmesh/services/haptic_service.dart';
import 'package:socialmesh/services/protocol/sip/sip_ink_constants.dart';
import 'package:socialmesh/services/protocol/sip/sip_ink_encoder.dart';
import 'package:socialmesh/services/protocol/sip/sip_ink_payload.dart';

import '../signal/tool_test_fakes.dart';
import '../widgets/handshake_test_harness.dart';

Widget _wrap(Widget child, {TextScaler textScaler = TextScaler.noScaling}) =>
    testApp(
      Center(child: child),
      overrides: [hapticServiceProvider.overrideWith(RecordingHaptics.new)],
      textScaler: textScaler,
    );

Uint8List _validSketch() {
  final sketch = SipInkSketch(
    canvasSize: SipInkConstants.canvas64,
    strokes: [
      SipInkStroke(
        width: 2,
        points: const [
          SipInkPoint(10, 10),
          SipInkPoint(13, 12),
          SipInkPoint(15, 15),
        ],
      ),
    ],
  );
  return SipInkEncoder.encode(sketch).bytes!;
}

void main() {
  testWidgets('SipInkBubble renders a valid sketch payload without errors', (
    tester,
  ) async {
    final sketch = SipInkSketch(
      canvasSize: SipInkConstants.canvas64,
      strokes: [
        SipInkStroke(
          width: 2,
          points: const [
            SipInkPoint(10, 10),
            SipInkPoint(13, 12),
            SipInkPoint(15, 15),
          ],
        ),
      ],
    );
    final bytes = SipInkEncoder.encode(sketch).bytes!;

    await tester.pumpWidget(
      _wrap(SipInkBubble(payload: bytes, isOutbound: true)),
    );
    await tester.pump();

    expect(find.byType(SipInkBubble), findsOneWidget);
    // No fallback shown when decoding succeeds.
    expect(find.byIcon(Icons.broken_image_outlined), findsNothing);
  });

  testWidgets(
    'SipInkBubble shows "Unsupported sketch" fallback for malformed payload',
    (tester) async {
      // Random bytes that fail to decode as a v1 sketch.
      final junk = Uint8List.fromList([0xFF, 0xFF, 0xFF, 0xFF, 0xFF]);

      await tester.pumpWidget(
        _wrap(SipInkBubble(payload: junk, isOutbound: false)),
      );
      await tester.pump();

      expect(find.byType(SipInkBubble), findsOneWidget);
      expect(find.byIcon(Icons.broken_image_outlined), findsOneWidget);
      // Localised string from app_en.arb -> sipInkUnsupportedSketch.
      expect(find.text('Unsupported sketch'), findsOneWidget);
    },
  );

  testWidgets('SipInkBubble does not throw on truncated header', (
    tester,
  ) async {
    final tiny = Uint8List.fromList([0x11, 0x00]);

    await tester.pumpWidget(
      _wrap(SipInkBubble(payload: tiny, isOutbound: false)),
    );
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(find.text('Unsupported sketch'), findsOneWidget);
  });

  testWidgets('reads as one button: sender, sketch, time', (tester) async {
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(
      _wrap(
        SipInkBubble(
          payload: _validSketch(),
          isOutbound: false,
          senderLabel: 'From Sam',
          timeLabel: '2:40pm',
        ),
      ),
    );
    expect(
      tester.getSemantics(find.bySemanticsLabel('From Sam, sketch, 2:40pm')),
      containsSemantics(isButton: true, hasTapAction: true),
    );
    semantics.dispose();
  });

  testWidgets('tapping opens the sketch larger', (tester) async {
    usePhoneSurface(tester);
    await tester.pumpWidget(
      _wrap(SipInkBubble(payload: _validSketch(), isOutbound: true)),
    );
    await tester.tap(find.byType(SipInkBubble));
    await tester.pumpAndSettle();
    // The sheet title names the content.
    expect(find.text('Sketch'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the fallback lays out at the largest text size', (tester) async {
    usePhoneSurface(tester);
    await tester.pumpWidget(
      _wrap(
        SipInkBubble(
          payload: Uint8List.fromList([0x11, 0x00]),
          isOutbound: false,
        ),
        textScaler: largestTextScaler,
      ),
    );
    expect(tester.takeException(), isNull);
  });
}
