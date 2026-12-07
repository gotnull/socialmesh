// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

// The conversation anchor: a reader at the newest message is never
// anchored, a scrolled-up reader is anchored to the lowest message whose
// bottom edge is in view, and the physics keeps that message in place
// when the list grows below it. The conversation screen tests check the
// same behaviour frame by frame on the full screen.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:socialmesh/features/sip/conversation/handshake_conversation_anchor.dart';

void main() {
  final anchor = HandshakeConversationAnchor();
  final controller = ScrollController();
  var items = List<String>.generate(40, (i) => 'item $i');

  Widget list() => Directionality(
    textDirection: TextDirection.ltr,
    child: CustomScrollView(
      controller: controller,
      reverse: true,
      physics: HandshakeAnchoredScrollPhysics(anchor: anchor),
      slivers: [
        SliverList(
          key: anchor.sliverKey,
          delegate: SliverChildBuilderDelegate(
            childCount: items.length,
            findChildIndexCallback: (key) {
              if (key is! ValueKey<String>) return null;
              final index = items.indexOf(key.value);
              return index < 0 ? null : items.length - 1 - index;
            },
            (context, index) {
              final item = items[items.length - 1 - index];
              return SizedBox(
                key: ValueKey<String>(item),
                height: 50,
                child: Text(item),
              );
            },
          ),
        ),
      ],
    ),
  );

  setUp(() {
    anchor.clear();
    items = List<String>.generate(40, (i) => 'item $i');
  });

  test('applying the physics to the platform physics keeps the anchor', () {
    final applied = HandshakeAnchoredScrollPhysics(anchor: anchor)
        .applyTo(const BouncingScrollPhysics());
    expect(identical(applied.anchor, anchor), isTrue);
    expect(applied.parent, isA<BouncingScrollPhysics>());
  });

  test('with nothing recorded, adjusting changes nothing', () {
    expect(anchor.isSet, isFalse);
    expect(anchor.adjust(120), 120);
  });

  testWidgets('a reader at the newest message is not anchored', (tester) async {
    anchor.entryAt = (index) => items[items.length - 1 - index];
    await tester.pumpWidget(list());
    anchor.record(pixels: 0, atBottom: true);
    expect(anchor.isSet, isFalse);
  });

  testWidgets('a scrolled-up reader keeps their place when items are added '
      'below', (tester) async {
    anchor.entryAt = (index) => items[items.length - 1 - index];
    await tester.pumpWidget(list());
    controller.jumpTo(400);
    await tester.pump();
    anchor.record(pixels: controller.offset, atBottom: false);
    expect(anchor.isSet, isTrue);
    final reading = find.text('item 30');
    final at = tester.getTopLeft(reading);

    items = [...items, 'item 40', 'item 41'];
    anchor.entryAt = (index) => items[items.length - 1 - index];
    await tester.pumpWidget(list());
    expect(tester.getTopLeft(reading), at);
    expect(controller.offset, 500);
  });
}
