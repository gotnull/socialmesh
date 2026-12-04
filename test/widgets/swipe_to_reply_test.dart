// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:socialmesh/core/theme.dart';
import 'package:socialmesh/core/widgets/swipe_to_reply.dart';

void main() {
  final message = find.byType(SwipeToReply);

  Future<void> showMessage(
    WidgetTester tester, {
    required VoidCallback onReply,
    VoidCallback? onTap,
    VoidCallback? onLongPress,
    TextDirection direction = TextDirection.ltr,
  }) {
    return tester.pumpWidget(
      Directionality(
        textDirection: direction,
        child: Center(
          child: SwipeToReply(
            onReply: onReply,
            onTap: onTap,
            onLongPress: onLongPress,
            child: const ColoredBox(
              color: AppTheme.primaryPurple,
              child: SizedBox(width: 120, height: 80),
            ),
          ),
        ),
      ),
    );
  }

  testWidgets('a swipe towards the trailing edge replies once', (tester) async {
    var replies = 0;
    await showMessage(tester, onReply: () => replies++);
    final gesture = await tester.startGesture(tester.getCenter(message));
    await gesture.moveBy(const Offset(80, 0));
    expect(replies, 0);
    await gesture.up();
    expect(replies, 1);
  });

  testWidgets('short, vertical, opposite and cancelled drags do not reply', (
    tester,
  ) async {
    var replies = 0;
    await showMessage(tester, onReply: () => replies++);
    await tester.drag(message, const Offset(24, 0));
    await tester.drag(message, const Offset(0, 100));
    await tester.drag(message, const Offset(-80, 0));
    final gesture = await tester.startGesture(tester.getCenter(message));
    await gesture.moveBy(const Offset(80, 0));
    await gesture.cancel();
    expect(replies, 0);
    await tester.drag(message, const Offset(80, 0));
    expect(replies, 1);
  });

  testWidgets('right-to-left text reverses the swipe direction', (
    tester,
  ) async {
    var replies = 0;
    await showMessage(
      tester,
      direction: TextDirection.rtl,
      onReply: () => replies++,
    );
    await tester.drag(message, const Offset(-80, 0));
    expect(replies, 1);
  });

  testWidgets('taps and long presses keep their existing actions', (
    tester,
  ) async {
    var replies = 0;
    var taps = 0;
    var presses = 0;
    await showMessage(
      tester,
      onReply: () => replies++,
      onTap: () => taps++,
      onLongPress: () => presses++,
    );
    await tester.tap(message);
    await tester.longPress(message);
    expect(taps, 1);
    expect(presses, 1);
    expect(replies, 0);
  });
}
