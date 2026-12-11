// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)
import 'package:flutter/material.dart' hide Viewport;
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:socialmesh/features/messaging/dm_contacts_provider.dart';

import '../../support/shell_fixture.dart';
import '../../support/viewports.dart';

// A contact card in the Messages list shows the last direct message on up
// to two lines, so a typical mesh message reads in full in the list.

const _longText =
    'Can you check the Echo Point tower battery when you get a chance? '
    'Heading back to base by three.';

void main() {
  testWidgets('a long last message wraps onto a second line', (tester) async {
    allViewports
        .firstWhere((v) => v.name == 'iPhone SE portrait')
        .applyTo(tester);
    await pumpMainShell(
      tester,
      nodes: fixtureNodes(),
      landingTab: MainShellTab.messages,
      overrides: [
        dmContactInfoProvider.overrideWithValue({
          0x10000001: DmContactInfo(
            lastMessage: _longText,
            lastMessageTime: DateTime(2026, 12, 12, 9, 41),
          ),
        }),
      ],
    );

    final preview = find.text(_longText);
    expect(preview, findsOneWidget);
    final paragraph = tester.renderObject<RenderParagraph>(
      find.descendant(of: preview, matching: find.byType(RichText)),
    );
    final lines = paragraph
        .getBoxesForSelection(
          TextSelection(baseOffset: 0, extentOffset: _longText.length),
        )
        .map((box) => box.top)
        .toSet();
    expect(lines.length, 2);
  });
}
