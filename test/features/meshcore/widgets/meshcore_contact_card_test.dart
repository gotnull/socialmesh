// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)
import 'dart:typed_data';

import 'package:flutter/material.dart' hide Viewport;
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:socialmesh/models/meshcore_contact.dart';
import 'package:socialmesh/providers/app_providers.dart';
import 'package:socialmesh/providers/meshcore_message_providers.dart';
import 'package:socialmesh/providers/meshcore_providers.dart';

import '../../../support/shell_fixture.dart';
import '../../../support/viewports.dart';

// A MeshCore contact card shows the last message on up to two lines, the
// same as a Meshtastic contact card.

const _longText =
    'Can you check the Echo Point tower battery when you get a chance? '
    'Heading back to base by three.';

final _contact = MeshCoreContact(
  publicKey: Uint8List.fromList(List.generate(32, (i) => 0xa0 + i % 16)),
  name: 'Contact Fixture',
  type: 1,
  pathLength: 0,
  path: Uint8List(0),
  lastSeen: DateTime(2026, 12, 12, 9),
);

class _Contacts extends MeshCoreContactsNotifier {
  @override
  MeshCoreContactsState build() => MeshCoreContactsState(contacts: [_contact]);
}

class _Conversations extends MeshCoreConversationsNotifier {
  @override
  MeshCoreConversationsState build() => MeshCoreConversationsState(
    conversations: [
      MeshCoreConversation(
        id: _contact.publicKeyHex,
        name: _contact.name,
        isChannel: false,
        contact: _contact,
        lastMessageText: _longText,
        lastMessageTime: DateTime(2026, 12, 12, 9, 41),
      ),
    ],
  );
}

void main() {
  testWidgets('a long last message wraps onto a second line', (tester) async {
    allViewports
        .firstWhere((v) => v.name == 'iPhone SE portrait')
        .applyTo(tester);
    await pumpMeshCoreShell(
      tester,
      overrides: [
        meshCoreContactsProvider.overrideWith(_Contacts.new),
        meshCoreConversationsProvider.overrideWith(_Conversations.new),
        linkStatusProvider.overrideWithValue(
          const LinkStatus(
            protocol: LinkProtocol.meshcore,
            status: LinkConnectionStatus.connected,
            deviceName: 'Radio Fixture',
          ),
        ),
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
