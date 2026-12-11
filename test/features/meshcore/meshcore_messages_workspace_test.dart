// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)
import 'dart:typed_data';

import 'package:flutter/material.dart' hide Viewport;
import 'package:flutter_test/flutter_test.dart';
import 'package:socialmesh/core/routing/conversation_routes.dart';
import 'package:socialmesh/features/meshcore/meshcore_messages_pane.dart';
import 'package:socialmesh/features/meshcore/screens/meshcore_chat_screen.dart';
import 'package:socialmesh/features/meshcore/widgets/meshcore_contact_card.dart';
import 'package:socialmesh/models/meshcore_channel.dart';
import 'package:socialmesh/models/meshcore_contact.dart';
import 'package:socialmesh/providers/app_providers.dart';
import 'package:socialmesh/providers/meshcore_message_providers.dart';
import 'package:socialmesh/providers/meshcore_providers.dart';

import '../../support/shell_fixture.dart';
import '../../support/viewports.dart';

// The MeshCore Messages tab's list-detail layout, as on the Meshtastic side
// (docs/research/adaptive-ui/README.md, C4, K-C36): the picked conversation
// beside the lists on two-pane windows, never on screen twice, marked in
// its list, and opened full screen with its draft when two panes become
// one.

Viewport _viewport(String name) =>
    allViewports.firstWhere((v) => v.name == name);

final _phone = _viewport('iPhone SE portrait');
final _wide = _viewport('iPad Air 11 landscape');

final _channel = MeshCoreChannel(
  index: 1,
  name: 'Fixture',
  psk: Uint8List.fromList(List.generate(16, (i) => i + 1)),
);

final _contact = MeshCoreContact(
  publicKey: Uint8List.fromList(List.generate(32, (i) => 0xa0 + i % 16)),
  name: 'Contact Fixture',
  type: 1,
  pathLength: 0,
  path: Uint8List(0),
  lastSeen: DateTime(2026, 12, 11, 9),
);

const _pickChannel = MeshCoreMessagesPaneSelection.channel(1);
final _pickContact = MeshCoreMessagesPaneSelection.contact(
  _contact.publicKeyHex,
);

class _Channels extends MeshCoreChannelsNotifier {
  @override
  MeshCoreChannelsState build() => MeshCoreChannelsState(channels: [_channel]);
}

class _Contacts extends MeshCoreContactsNotifier {
  @override
  MeshCoreContactsState build() => MeshCoreContactsState(contacts: [_contact]);
}

// The contacts list shows only contacts with a conversation.
class _Conversations extends MeshCoreConversationsNotifier {
  @override
  MeshCoreConversationsState build() => MeshCoreConversationsState(
    conversations: [
      MeshCoreConversation(
        id: _contact.publicKeyHex,
        name: _contact.name,
        isChannel: false,
        contact: _contact,
      ),
    ],
  );
}

Finder _chatFor(MeshCoreMessagesPaneSelection s) => find.byWidgetPredicate(
  (w) => w is MeshCoreChatScreen && w.routeTag == s.routeTag,
  skipOffstage: false,
);

Iterable<MeshCoreChatScreen> _fullScreen(
  WidgetTester tester,
  MeshCoreMessagesPaneSelection s,
) => tester.widgetList<MeshCoreChatScreen>(_chatFor(s)).where((w) => !w.inPane);

Finder _composerIn(Finder chat) =>
    find.descendant(of: chat, matching: find.byType(TextField)).last;

Future<void> _pumpWide(WidgetTester tester) async {
  _wide.applyTo(tester);
  await pumpMeshCoreShell(
    tester,
    adaptiveLayout: true,
    overrides: [
      meshCoreChannelsProvider.overrideWith(_Channels.new),
      meshCoreContactsProvider.overrideWith(_Contacts.new),
      meshCoreConversationsProvider.overrideWith(_Conversations.new),
      // The lists show their entries only with a radio connected.
      linkStatusProvider.overrideWithValue(
        const LinkStatus(
          protocol: LinkProtocol.meshcore,
          status: LinkConnectionStatus.connected,
          deviceName: 'Radio Fixture',
        ),
      ),
    ],
  );
}

Future<void> _pick(WidgetTester tester, MeshCoreMessagesPaneSelection s) async {
  fixtureContainer
      .read(meshCoreMessagesPaneSelectionProvider.notifier)
      .select(s);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 5; i++) {
    await tester.pump(const Duration(milliseconds: 200));
  }
}

void main() {
  testWidgets('two panes: the pane waits for a pick, then shows the chat '
      'with no back button', (tester) async {
    await _pumpWide(tester);
    expect(find.text('No conversation selected'), findsOneWidget);

    await _pick(tester, _pickChannel);
    expect(
      tester.widget<MeshCoreChatScreen>(_chatFor(_pickChannel)).inPane,
      isTrue,
    );
    expect(_fullScreen(tester, _pickChannel), isEmpty);
    expect(
      find.descendant(
        of: _chatFor(_pickChannel),
        matching: find.byType(BackButton),
      ),
      findsNothing,
    );

    await _pick(tester, _pickContact);
    expect(_chatFor(_pickChannel), findsNothing);
    expect(
      tester.widget<MeshCoreChatScreen>(_chatFor(_pickContact)).inPane,
      isTrue,
    );
    await unmountShell(tester);
  });

  testWidgets('two panes becoming one hand the draft to a full-screen chat', (
    tester,
  ) async {
    await _pumpWide(tester);
    await _pick(tester, _pickChannel);
    await tester.enterText(
      _composerIn(_chatFor(_pickChannel)),
      'half typed reply',
    );
    await tester.pump();

    _phone.applyTo(tester);
    await _settle(tester);

    expect(_fullScreen(tester, _pickChannel), hasLength(1));
    expect(
      tester
          .widget<TextField>(_composerIn(_chatFor(_pickChannel)))
          .controller!
          .text,
      'half typed reply',
    );
    await unmountShell(tester);
  });

  testWidgets('switching conversation in the pane leaves no draft behind', (
    tester,
  ) async {
    await _pumpWide(tester);
    await _pick(tester, _pickChannel);
    await tester.enterText(_composerIn(_chatFor(_pickChannel)), 'draft');
    await _pick(tester, _pickContact);
    await tester.pump();
    await tester.pump();
    expect(
      fixtureContainer.read(meshCoreChatHandoffSlotProvider).isEmpty,
      true,
    );
    await unmountShell(tester);
  });

  testWidgets('a conversation opened full screen is never shown twice', (
    tester,
  ) async {
    await _pumpWide(tester);
    await _pick(tester, _pickChannel);
    final navigator = tester.state<NavigatorState>(
      find.byType(Navigator).first,
    );
    navigator.push(
      MaterialPageRoute<void>(
        settings: RouteSettings(name: meshCoreChannelRouteName(1)),
        builder: (_) => MeshCoreChatScreen.channel(channel: _channel),
      ),
    );
    const frame = Duration(milliseconds: 16);
    for (var i = 0; i < 40; i++) {
      await tester.pump(frame);
      expect(
        _chatFor(_pickChannel).evaluate().length,
        lessThanOrEqualTo(1),
        reason: 'chat on screen twice at frame $i',
      );
    }
    await unmountShell(tester);
  });

  // The MeshCore shell keeps every tab alive; a hidden Messages tab must not
  // open its picked chat over the tab on screen.
  testWidgets('narrowing while another tab shows waits for the Messages '
      'tab', (tester) async {
    await _pumpWide(tester);
    await _pick(tester, _pickChannel);
    await tester.tap(find.text('Map').last);
    await _settle(tester);

    _phone.applyTo(tester);
    await _settle(tester);
    expect(_fullScreen(tester, _pickChannel), isEmpty);

    await tester.tap(find.text('Messages').last);
    await _settle(tester);
    expect(_fullScreen(tester, _pickChannel), hasLength(1));
    await unmountShell(tester);
  });

  testWidgets('Nodes: a tap shows the node\'s chat beside the list and '
      'marks it', (tester) async {
    await _pumpWide(tester);
    await tester.tap(find.text('Nodes').last);
    await _settle(tester);
    expect(find.text('No node selected'), findsOneWidget);

    await tester.tap(find.text('Contact Fixture').last);
    await _settle(tester);
    expect(
      fixtureContainer.read(meshCoreNodesPaneSelectionProvider),
      _pickContact,
    );
    final chats = tester
        .widgetList<MeshCoreChatScreen>(_chatFor(_pickContact))
        .toList();
    expect(chats, hasLength(1));
    expect(chats.single.inPane, isTrue);
    // The card on screen, not the chat title beside it or the Messages
    // tab's hidden card.
    final card = find
        .widgetWithText(MeshCoreContactCard, 'Contact Fixture')
        .hitTestable();
    expect(tester.getSemantics(card), isSemantics(isSelected: true));
    await unmountShell(tester);
  });

  testWidgets('the same contact picked in Messages and Nodes is held only '
      'by the tab showing', (tester) async {
    await _pumpWide(tester);
    await _pick(tester, _pickContact);
    fixtureContainer
        .read(meshCoreNodesPaneSelectionProvider.notifier)
        .select(_pickContact);
    await tester.tap(find.text('Nodes').last);
    await _settle(tester);
    expect(_chatFor(_pickContact), findsOneWidget);
    await unmountShell(tester);
  });

  testWidgets('a tap in the contact list picks and marks the contact', (
    tester,
  ) async {
    await _pumpWide(tester);
    await tester.tap(find.text('Contact Fixture').first);
    await _settle(tester);

    expect(
      fixtureContainer.read(meshCoreMessagesPaneSelectionProvider),
      _pickContact,
    );
    expect(_fullScreen(tester, _pickContact), isEmpty);
    expect(
      tester.getSemantics(find.text('Contact Fixture').first),
      isSemantics(isSelected: true),
    );
    await unmountShell(tester);
  });

  testWidgets('a tap in the channel list picks and marks the channel', (
    tester,
  ) async {
    await _pumpWide(tester);
    await tester.tap(find.text('Channels').first);
    await _settle(tester);
    await tester.tap(find.text('Fixture').first);
    await _settle(tester);

    expect(
      fixtureContainer.read(meshCoreMessagesPaneSelectionProvider),
      _pickChannel,
    );
    expect(_fullScreen(tester, _pickChannel), isEmpty);
    expect(
      tester.getSemantics(find.text('Fixture').first),
      isSemantics(isSelected: true),
    );
    await unmountShell(tester);
  });
}
