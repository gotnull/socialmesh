// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)
import 'package:flutter/material.dart' hide Viewport;
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:socialmesh/features/messaging/messages_pane.dart';
import 'package:socialmesh/features/messaging/messaging_screen.dart';
import 'package:socialmesh/features/messaging/widgets/messages_pane_empty_state.dart';
import 'package:socialmesh/models/mesh_models.dart';
import 'package:socialmesh/providers/app_providers.dart';

import '../../support/shell_fixture.dart';
import '../../support/viewports.dart';

// The Messages tab's list-detail layout (docs/research/adaptive-ui/
// README.md, C4 and C5): the picked conversation in a pane on two-pane
// windows, never on screen twice, and handed with its draft to a
// full-screen chat when two panes become one.

Viewport _viewport(String name) =>
    allViewports.firstWhere((v) => v.name == name);

final _phone = _viewport('iPhone SE portrait');
final _wide = _viewport('iPad Air 11 landscape');

const _channel = MessagesPaneSelection(
  type: ConversationType.channel,
  channelIndex: 0,
  title: 'Fixture Channel',
);
const _dm = MessagesPaneSelection(
  type: ConversationType.directMessage,
  nodeNum: 0x10000001,
  title: 'Fixture Node 1',
);

Finder _chatFor(MessagesPaneSelection s) => find.byWidgetPredicate(
  (w) =>
      w is ChatScreen &&
      w.type == s.type &&
      w.channelIndex == s.channelIndex &&
      w.nodeNum == s.nodeNum,
  skipOffstage: false,
);

Finder _composerIn(Finder chat) =>
    find.descendant(of: chat, matching: find.byType(TextField)).first;

Iterable<ChatScreen> _fullScreen(
  WidgetTester tester,
  MessagesPaneSelection s,
) => tester.widgetList<ChatScreen>(_chatFor(s)).where((w) => !w.inPane);

bool _isTopRoute(WidgetTester tester, Finder finder) =>
    ModalRoute.of(tester.element(finder))?.isCurrent ?? false;

NavigatorState _navigator(WidgetTester tester) =>
    tester.state<NavigatorState>(find.byType(Navigator).first);

// One synthetic primary channel on the default key.
class _Channels extends ChannelsNotifier {
  @override
  List<ChannelConfig> build() => [
    ChannelConfig(index: 0, name: 'Fixture', psk: [1], role: 'PRIMARY'),
  ];
}

// Counts channel mark-read calls; otherwise the real messages notifier.
class _CountingMessages extends MessagesNotifier {
  int channelReads = 0;

  @override
  void markChannelAsRead(int channelIndex) {
    channelReads++;
    super.markChannelAsRead(channelIndex);
  }
}

Future<void> _pumpWide(
  WidgetTester tester, {
  List<Override> overrides = const [],
}) async {
  _wide.applyTo(tester);
  await pumpMainShell(
    tester,
    nodes: fixtureNodes(),
    landingTab: MainShellTab.messages,
    adaptiveLayout: true,
    overrides: overrides,
  );
}

Future<void> _pick(WidgetTester tester, MessagesPaneSelection s) async {
  fixtureContainer.read(messagesPaneSelectionProvider.notifier).select(s);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 5; i++) {
    await tester.pump(const Duration(milliseconds: 200));
  }
}

const _draft = TextEditingValue(
  text: 'half typed reply',
  selection: TextSelection.collapsed(offset: 4),
);

void main() {
  testWidgets('two panes: the pane waits for a pick, then shows the chat', (
    tester,
  ) async {
    await _pumpWide(tester);
    expect(
      find.byWidgetPredicate(
        (w) => w is MessagesPaneEmptyState && !w.openFullScreen,
      ),
      findsOneWidget,
    );
    await _pick(tester, _channel);
    expect(tester.widget<ChatScreen>(_chatFor(_channel)).inPane, isTrue);
    expect(_fullScreen(tester, _channel), isEmpty);
    await unmountShell(tester);
  });

  // T3: the draft and its cursor reach the full-screen chat.
  testWidgets('two panes becoming one hand the draft to a full-screen chat', (
    tester,
  ) async {
    await _pumpWide(tester);
    await _pick(tester, _channel);
    final composer = _composerIn(_chatFor(_channel));
    await tester.enterText(composer, _draft.text);
    tester.widget<TextField>(composer).controller!.selection = _draft.selection;
    await tester.pump();

    _phone.applyTo(tester);
    await _settle(tester);

    expect(_fullScreen(tester, _channel), hasLength(1));
    expect(_isTopRoute(tester, _chatFor(_channel)), isTrue);
    final handed = tester
        .widget<TextField>(_composerIn(_chatFor(_channel)))
        .controller!
        .value;
    expect(handed.text, _draft.text);
    expect(handed.selection, _draft.selection);
    await unmountShell(tester);
  });

  // T13: a hand-off nobody takes is gone a frame later.
  testWidgets('switching conversation in the pane leaves no draft behind', (
    tester,
  ) async {
    await _pumpWide(tester);
    await _pick(tester, _channel);
    await tester.enterText(_composerIn(_chatFor(_channel)), _draft.text);
    await _pick(tester, _dm);
    await tester.pump();
    await tester.pump();
    expect(fixtureContainer.read(chatHandoffSlotProvider).isEmpty, isTrue);

    await _pick(tester, _channel);
    expect(
      tester
          .widget<TextField>(_composerIn(_chatFor(_channel)))
          .controller!
          .text,
      isEmpty,
    );
    await unmountShell(tester);
  });

  // T5: a conversation open full screen is never also in the pane.
  testWidgets('a conversation opened full screen is never shown twice', (
    tester,
  ) async {
    await _pumpWide(tester);
    await _pick(tester, _channel);
    _navigator(tester).push(
      MaterialPageRoute<void>(
        settings: RouteSettings(name: _channel.routeTag),
        builder: (_) => const ChatScreen(
          type: ConversationType.channel,
          channelIndex: 0,
          title: 'Fixture Channel',
        ),
      ),
    );
    const frame = Duration(milliseconds: 16);
    for (var i = 0; i < 40; i++) {
      await tester.pump(frame);
      expect(_chatFor(_channel).evaluate().length, lessThanOrEqualTo(1));
    }
    _navigator(tester).pop();
    for (var i = 0; i < 40; i++) {
      await tester.pump(frame);
      expect(_chatFor(_channel).evaluate().length, lessThanOrEqualTo(1));
    }
    expect(tester.widget<ChatScreen>(_chatFor(_channel)).inPane, isTrue);
    await unmountShell(tester);
  });

  // T15: with another screen on top, the full-screen open waits, and the
  // draft waits with it.
  testWidgets('the full-screen open waits until the shell is on top', (
    tester,
  ) async {
    await _pumpWide(tester);
    await _pick(tester, _channel);
    await tester.enterText(_composerIn(_chatFor(_channel)), _draft.text);
    _navigator(tester).push(
      MaterialPageRoute<void>(builder: (_) => const Text('Covering screen')),
    );
    await _settle(tester);

    _phone.applyTo(tester);
    await _settle(tester);
    expect(_fullScreen(tester, _channel), isEmpty, reason: 'covered');

    _navigator(tester).pop();
    await _settle(tester);
    expect(_fullScreen(tester, _channel), hasLength(1));
    expect(_isTopRoute(tester, _chatFor(_channel)), isTrue);
    expect(
      tester
          .widget<TextField>(_composerIn(_chatFor(_channel)))
          .controller!
          .text,
      _draft.text,
    );
    await unmountShell(tester);
  });

  // T7: the pane adds no mark-read of its own: one per chat that opens,
  // as on a phone.
  testWidgets('marking read happens once per chat that opens', (tester) async {
    final messages = _CountingMessages();
    await _pumpWide(
      tester,
      overrides: [messagesProvider.overrideWith(() => messages)],
    );
    await _pick(tester, _channel);
    expect(messages.channelReads, 1, reason: 'pane chat opened');

    _phone.applyTo(tester);
    await _settle(tester);
    expect(_fullScreen(tester, _channel), hasLength(1));
    expect(messages.channelReads, 2, reason: 'full-screen chat opened');
    await unmountShell(tester);
  });

  testWidgets('a tap in the direct message list picks the conversation', (
    tester,
  ) async {
    await _pumpWide(tester);
    await tester.tap(find.text('Fixture Node 1').first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(fixtureContainer.read(messagesPaneSelectionProvider), _dm);
    expect(tester.widget<ChatScreen>(_chatFor(_dm)).inPane, isTrue);
    expect(_fullScreen(tester, _dm), isEmpty);
    await unmountShell(tester);
  });

  testWidgets('two panes: the picked conversation is marked in the list', (
    tester,
  ) async {
    Finder mark(String name) => find.ancestor(
      of: find.text(name),
      matching: find.byWidgetPredicate(
        (w) => w is Semantics && w.properties.selected == true,
      ),
    );
    await _pumpWide(tester);
    expect(mark('Fixture Node 1'), findsNothing);
    await tester.tap(find.text('Fixture Node 1').first);
    await tester.pump();
    expect(mark('Fixture Node 1'), findsOneWidget);
    expect(mark('Fixture Node 2'), findsNothing);
    await unmountShell(tester);
  });

  testWidgets('a tap in the channel list picks and marks the channel', (
    tester,
  ) async {
    await _pumpWide(
      tester,
      overrides: [channelsProvider.overrideWith(_Channels.new)],
    );
    await tester.tap(find.text('Channels'));
    await _settle(tester);
    await tester.tap(find.text('Fixture').first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(fixtureContainer.read(messagesPaneSelectionProvider), _channel);
    expect(tester.widget<ChatScreen>(_chatFor(_channel)).inPane, isTrue);
    expect(
      find.ancestor(
        of: find.text('Fixture').first,
        matching: find.byWidgetPredicate(
          (w) => w is Semantics && w.properties.selected == true,
        ),
      ),
      findsOneWidget,
    );
    await unmountShell(tester);
  });
}
