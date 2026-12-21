// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

// The Handshake conversation screen: a title that names the person and
// nothing it cannot know, bubbles read as "sender, content, time", no
// typing or delivery claims, "Not sent" with the draft kept, the four
// menu actions, a readable ended state, the tool tray, and layout at the
// largest text size on a 375pt phone.

import 'dart:async';
import 'dart:io';
import 'dart:ui' show Tristate;

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:socialmesh/core/theme.dart';
import 'package:socialmesh/providers/accessibility_providers.dart';
import 'package:socialmesh/providers/app_lifecycle_provider.dart';
import 'package:socialmesh/features/nodedex/providers/nodedex_providers.dart';
import 'package:socialmesh/features/sip/conversation/handshake_conversation_actions.dart';
import 'package:socialmesh/features/sip/providers/handshake_people_providers.dart';
import 'package:socialmesh/features/sip/sip_dm_screen.dart';
import 'package:socialmesh/features/sip/widgets/handshake_send_feedback.dart';
import 'package:socialmesh/l10n/app_localizations.dart';
import 'package:socialmesh/l10n/app_localizations_en.dart';
import 'package:socialmesh/providers/app_providers.dart';
import 'package:socialmesh/providers/peer_safety_providers.dart';
import 'package:socialmesh/providers/sip_providers.dart';
import 'package:socialmesh/services/protocol/sip/play/sip_play_constants.dart';
import 'package:socialmesh/services/protocol/sip/sip_discovery.dart';
import 'package:socialmesh/services/protocol/sip/sip_dm.dart';
import 'package:socialmesh/services/protocol/sip/sip_messages_dm.dart';
import 'package:socialmesh/services/protocol/sip/sip_rate_limiter.dart';
import 'package:socialmesh/services/protocol/sip/sip_types.dart';

import '../play/game_test_fixtures.dart';
import '../widgets/handshake_test_harness.dart';

const int _peer = 0x29A9;
const int _tag = 0x51;

final _l10n = AppLocalizationsEn();

class _FakeDiscovery extends SipDiscovery {
  _FakeDiscovery(this.peers)
    : super(rateLimiter: SipRateLimiter(), localNodeId: 1);

  final Map<int, SipPeerCapability> peers;

  @override
  SipPeerCapability? getPeer(int nodeId) => peers[nodeId];
}

class _MyNodeStub extends MyNodeNumNotifier {
  @override
  int? build() => 1;
}

/// Records conversation actions instead of reaching the router.
class _RecordingActions extends HandshakeConversationActions {
  _RecordingActions(super.ref);

  final List<String> calls = [];
  HandshakeNotSentReason? nextRefusal;
  Completer<void>? hold;

  @override
  Future<HandshakeNotSentReason?> sendText({
    required int sessionTag,
    required String text,
  }) async {
    calls.add('send:$text');
    await hold?.future;
    return nextRefusal;
  }

  @override
  void endConversation(int sessionTag) {
    calls.add('end');
    super.endConversation(sessionTag);
  }

  @override
  int deleteConversationForMe(int sessionTag) {
    calls.add('deleteAll');
    return super.deleteConversationForMe(sessionTag);
  }
}

class _Probe {
  _RecordingActions? actions;
}

SipDmManager _manager({List<SipDmHistoryEntry> history = const []}) {
  final dm = SipDmManager(rateLimiter: SipRateLimiter());
  dm.createSession(sessionTag: _tag, peerNodeId: _peer);
  dm.getSession(_tag)!.messages.addAll(history);
  return dm;
}

SipDmHistoryEntry _text(
  String text, {
  bool outbound = false,
  int? atMs,
  String? replyTo,
  int? localReaction,
  int? peerReaction,
}) {
  return SipDmHistoryEntry(
    text: replyTo == null ? text : '> $replyTo\n$text',
    timestampMs: atMs ?? DateTime.now().millisecondsSinceEpoch,
    direction: outbound ? SipDmDirection.outbound : SipDmDirection.inbound,
    replyToText: replyTo,
    localReaction: localReaction,
    peerReaction: peerReaction,
  );
}

Future<_Probe> _pump(
  WidgetTester tester, {
  required SipDmManager dm,
  int features = SipFeatureBits.sip1,
  bool advertised = true,
  bool connected = true,
  TextScaler textScaler = TextScaler.noScaling,
  ThemeData? theme,
}) async {
  usePhoneSurface(tester);
  tester.view.physicalSize = const Size(375, 812);
  final probe = _Probe();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        sipDmManagerProvider.overrideWithValue(dm),
        sipDiscoveryProvider.overrideWith(
          (_) => _FakeDiscovery({
            _peer: testPeer(
              nodeId: _peer,
              features: features,
              advertised: advertised,
            ),
          }),
        ),
        isLinkConnectedProvider.overrideWith((_) => connected),
        useSystemTextScaleProvider.overrideWith((_) => false),
        handshakeDisplayNameProvider(_peer).overrideWith((_) => 'Sam'),
        nodeDexEntryProvider(_peer).overrideWith((_) => null),
        nodeDexEntryProvider(1).overrideWith((_) => null),
        peerSafetyManagerProvider.overrideWith(PeerSafetyStub.new),
        nodesProvider.overrideWith(NodesStub.new),
        myNodeNumProvider.overrideWith(_MyNodeStub.new),
        handshakeConversationActionsProvider.overrideWith(
          (ref) => probe.actions = _RecordingActions(ref),
        ),
      ],
      child: MaterialApp(
        theme: theme,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: textScaler),
          child: child!,
        ),
        home: const SipDmScreen(sessionTag: _tag),
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
  ProviderScope.containerOf(tester.element(find.byType(SipDmScreen)))
      .read(handshakeConversationActionsProvider);
  return probe;
}

const int _allTools =
    SipFeatureBits.sip1 |
    SipFeatureBits.dmInkV1 |
    SipFeatureBits.dmPlayV1 |
    SipFeatureBits.dmSignalV1;

void main() {
  group('title', () {
    testWidgets('names the person and opens their profile; no node id, '
        'expiry or connection words', (tester) async {
      await _pump(tester, dm: _manager(history: [_text('hello')]));
      final title = tester.getSemantics(find.bySemanticsLabel('Sam').first);
      expect(title.hint, _l10n.handshakeOpenProfileHint);
      expect(find.textContaining('!'), findsNothing);
      expect(find.textContaining('Chat ends'), findsNothing);
      expect(find.textContaining('Expires'), findsNothing);
      expect(find.textContaining('ncrypt'), findsNothing);
      expect(find.textContaining('First contact'), findsNothing);
    });
  });

  group('bubbles', () {
    testWidgets('each bubble reads sender, content and time, with actions', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await _pump(
        tester,
        dm: _manager(
          history: [_text('hello from Sam'), _text('hi Sam', outbound: true)],
        ),
      );
      final inbound = find.bySemanticsLabel(
        RegExp(r'^From Sam, hello from Sam, '),
      );
      final outbound = find.bySemanticsLabel(RegExp(r'^You, hi Sam, '));
      expect(inbound, findsOneWidget);
      expect(outbound, findsOneWidget);
      final data = tester.getSemantics(inbound).getSemanticsData();
      final actions = data.customSemanticsActionIds!
          .map((id) => CustomSemanticsAction.getAction(id)!.label)
          .toSet();
      expect(
        actions,
        containsAll([
          _l10n.handshakeMessageActionReply,
          _l10n.handshakeMessageActionReact,
          _l10n.handshakeMessageActionCopy,
          _l10n.handshakeMessageActionDeleteForMe,
        ]),
      );
      handle.dispose();
    });

    testWidgets('no delivery or encryption state is shown', (tester) async {
      await _pump(tester, dm: _manager(history: [_text('hi', outbound: true)]));
      for (final word in ['Sent', 'Delivered', 'Sending', 'ncrypt']) {
        expect(find.textContaining(word), findsNothing, reason: word);
      }
    });

    testWidgets('a day separator names the day', (tester) async {
      await _pump(tester, dm: _manager(history: [_text('hello')]));
      expect(find.text(_l10n.timelineToday), findsOneWidget);
    });
  });

  group('sending', () {
    testWidgets('a refusal reads "Not sent", keeps the draft and retries', (
      tester,
    ) async {
      final probe = await _pump(tester, dm: _manager());
      probe.actions!.nextRefusal = HandshakeNotSentReason.airtime;
      await tester.enterText(find.byType(TextField), 'hello');
      await tester.pump();
      await tester.tap(find.bySemanticsLabel(_l10n.handshakeComposerSend));
      await tester.pump();
      expect(find.text(_l10n.handshakeNotSentAirtime), findsOneWidget);
      expect(find.text('hello'), findsOneWidget);
      probe.actions!.nextRefusal = null;
      await tester.tap(find.text(_l10n.handshakeTryAgain));
      await tester.pump();
      expect(probe.actions!.calls, ['send:hello', 'send:hello']);
      expect(find.text(_l10n.handshakeNotSentAirtime), findsNothing);
    });

    testWidgets('a second tap while sending sends nothing more', (
      tester,
    ) async {
      final probe = await _pump(tester, dm: _manager());
      final hold = Completer<void>();
      probe.actions!.hold = hold;
      await tester.enterText(find.byType(TextField), 'once');
      await tester.pump();
      await tester.tap(find.bySemanticsLabel(_l10n.handshakeComposerSend));
      await tester.pump();
      await tester.tap(find.bySemanticsLabel(_l10n.handshakeComposerSend));
      await tester.pump();
      hold.complete();
      await tester.pump();
      expect(probe.actions!.calls, ['send:once']);
    });

    testWidgets('while the router has a message, Send shows as disabled and '
        'text typed after it is kept when it goes', (tester) async {
      final semantics = tester.ensureSemantics();
      final probe = await _pump(tester, dm: _manager());
      final hold = Completer<void>();
      probe.actions!.hold = hold;
      await tester.enterText(find.byType(TextField), 'hello');
      await tester.pump();
      await tester.tap(find.bySemanticsLabel(_l10n.handshakeComposerSend));
      await tester.pump();
      expect(
        tester.getSemantics(find.bySemanticsLabel(_l10n.handshakeComposerSend)),
        containsSemantics(isButton: true, isEnabled: false),
      );
      // The field empties on the tap; the user starts the next message.
      final field = tester.widget<TextField>(find.byType(TextField));
      expect(field.controller!.text, isEmpty);
      await tester.enterText(find.byType(TextField), 'and more');
      await tester.pump();
      hold.complete();
      await tester.pump();
      expect(probe.actions!.calls, ['send:hello']);
      expect(field.controller!.text, 'and more');
      semantics.dispose();
    });

    testWidgets('a refused message goes back into the field, ahead of '
        'anything typed since, with its reply', (tester) async {
      final probe = await _pump(
        tester,
        dm: _manager(history: [_text('quote me')]),
      );
      probe.actions!.nextRefusal = HandshakeNotSentReason.airtime;
      final hold = Completer<void>();
      probe.actions!.hold = hold;
      await tester.drag(find.text('quote me'), const Offset(80, 0));
      await tester.pump();
      await tester.enterText(find.byType(TextField), 'hello');
      await tester.pump();
      await tester.tap(find.bySemanticsLabel(_l10n.handshakeComposerSend));
      await tester.pump();
      await tester.enterText(find.byType(TextField), 'more');
      await tester.pump();
      hold.complete();
      await tester.pump();
      expect(find.text(_l10n.handshakeNotSentAirtime), findsOneWidget);
      final value = tester
          .widget<TextField>(find.byType(TextField))
          .controller!
          .value;
      expect(value.text, 'hello more');
      expect(value.selection, const TextSelection.collapsed(offset: 10));
      expect(find.text(_l10n.handshakeReplyingTo('Sam')), findsOneWidget);
    });

    testWidgets('a word the keyboard is still composing when the send '
        'completes is left exactly as the keyboard has it', (tester) async {
      final probe = await _pump(tester, dm: _manager());
      final hold = Completer<void>();
      probe.actions!.hold = hold;
      await tester.showKeyboard(find.byType(TextField));
      tester.testTextInput.updateEditingValue(
        const TextEditingValue(
          text: 'alpha',
          selection: TextSelection.collapsed(offset: 5),
        ),
      );
      await tester.pump();
      await tester.tap(find.bySemanticsLabel(_l10n.handshakeComposerSend));
      await tester.pump();
      // The keyboard is composing "beta" in the emptied field when the
      // router answers.
      const composing = TextEditingValue(
        text: 'beta',
        selection: TextSelection.collapsed(offset: 4),
        composing: TextRange(start: 0, end: 4),
      );
      tester.testTextInput.updateEditingValue(composing);
      await tester.pump();
      hold.complete();
      await tester.pump();
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.value,
        composing,
      );
    });

    testWidgets('a new draft and a new reply chosen while the router has a '
        'message are kept whole', (tester) async {
      final probe = await _pump(
        tester,
        dm: _manager(history: [_text('quote me')]),
      );
      final hold = Completer<void>();
      probe.actions!.hold = hold;
      await tester.enterText(find.byType(TextField), 'first');
      await tester.pump();
      await tester.tap(find.bySemanticsLabel(_l10n.handshakeComposerSend));
      await tester.pump();
      await tester.enterText(find.byType(TextField), 'second');
      // The list ignores taps while the field has focus.
      FocusManager.instance.primaryFocus!.unfocus();
      await tester.pump();
      await tester.drag(find.text('quote me'), const Offset(80, 0));
      await tester.pump();
      hold.complete();
      await tester.pump();
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        'second',
      );
      expect(find.text(_l10n.handshakeReplyingTo('Sam')), findsOneWidget);
    });

    testWidgets('a reply quote counts towards the size limit', (tester) async {
      await _pump(tester, dm: _manager(history: [_text('a message to quote')]));
      final before = tester
          .widget<TextField>(find.byType(TextField))
          .maxLength!;
      expect(before, SipDmConstants.maxDmTextBytes);
      final bubble = find.text('a message to quote');
      await tester.drag(bubble, const Offset(80, 0));
      await tester.pump();
      final after = tester.widget<TextField>(find.byType(TextField)).maxLength!;
      expect(after, lessThan(before));
      expect(find.text(_l10n.handshakeReplyingTo('Sam')), findsOneWidget);
    });

    test('the screen sends no typing frames and shows no typing state', () {
      final src = File('lib/features/sip/sip_dm_screen.dart')
          .readAsStringSync();
      expect(src.contains('buildTypingIndicator'), isFalse);
      expect(src.contains('isPeerTyping'), isFalse);
      expect(src.contains('protocolServiceProvider'), isFalse);
    });
  });

  group('menu', () {
    testWidgets('offers mute, delete, end and block only', (tester) async {
      await _pump(tester, dm: _manager(history: [_text('hello')]));
      await tester.tap(find.byIcon(Icons.more_vert));
      await tester.pumpAndSettle();
      expect(find.text(_l10n.handshakeMenuMute), findsOneWidget);
      expect(find.text(_l10n.handshakeMenuDeleteConversation), findsOneWidget);
      expect(find.text(_l10n.handshakeMenuEndConversation), findsOneWidget);
      expect(find.text(_l10n.handshakeBlockPerson('Sam')), findsOneWidget);
      expect(find.textContaining('Reset'), findsNothing);
      expect(find.textContaining('both'), findsNothing);
    });

    testWidgets('delete clears this phone and keeps the conversation open', (
      tester,
    ) async {
      final dm = _manager(history: [_text('hello')]);
      final probe = await _pump(tester, dm: dm);
      await tester.tap(find.byIcon(Icons.more_vert));
      await tester.pumpAndSettle();
      await tester.tap(find.text(_l10n.handshakeMenuDeleteConversation));
      await tester.pumpAndSettle();
      expect(
        find.text(_l10n.handshakeDeleteConversationBody('Sam')),
        findsOneWidget,
      );
      await tester.tap(find.text(_l10n.handshakeDeleteAction));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(probe.actions!.calls, ['deleteAll']);
      expect(dm.getSession(_tag)?.status, SipDmSessionStatus.active);
      expect(find.byType(TextField), findsOneWidget);
    });

    testWidgets('end confirms, keeps the messages and offers a new '
        'Handshake', (tester) async {
      final probe = await _pump(
        tester,
        dm: _manager(history: [_text('still readable')]),
      );
      await tester.tap(find.byIcon(Icons.more_vert));
      await tester.pumpAndSettle();
      await tester.tap(find.text(_l10n.handshakeMenuEndConversation));
      await tester.pumpAndSettle();
      expect(
        find.text(_l10n.handshakeEndConversationBody('Sam')),
        findsOneWidget,
      );
      await tester.tap(find.text(_l10n.handshakeEndConversationAction));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(probe.actions!.calls, contains('end'));
      expect(find.text('still readable'), findsOneWidget);
      expect(find.text(_l10n.handshakeConversationEndedByYou), findsOneWidget);
      expect(find.text(_l10n.handshakeStartNew), findsOneWidget);
      expect(find.byType(TextField), findsNothing);
    });
  });

  group('ended conversation', () {
    testWidgets('closed by the other side: readable with a closing row', (
      tester,
    ) async {
      final dm = _manager(history: [_text('last words')]);
      dm.getSession(_tag)!.status = SipDmSessionStatus.closed;
      await _pump(tester, dm: dm);
      expect(find.text('last words'), findsOneWidget);
      expect(find.text(_l10n.handshakeConversationEnded), findsOneWidget);
      expect(find.text(_l10n.handshakeStartNew), findsOneWidget);
    });

    testWidgets('gone from this phone: says so instead of an empty screen', (
      tester,
    ) async {
      await _pump(tester, dm: SipDmManager(rateLimiter: SipRateLimiter()));
      expect(find.text(_l10n.handshakeConversationEnded), findsOneWidget);
      expect(find.text(_l10n.handshakeConversationHistoryGone), findsOneWidget);
      expect(find.text(_l10n.handshakeStartNew), findsOneWidget);
    });
  });

  group('tool tray', () {
    testWidgets('the labelled + opens Sketch, Game, Morse and Tune', (
      tester,
    ) async {
      await _pump(
        tester,
        dm: _manager(history: [_text('hi')]),
        features: _allTools,
      );
      await tester.tap(find.bySemanticsLabel(_l10n.handshakeToolsButton));
      await tester.pumpAndSettle();
      for (final label in [
        _l10n.handshakeToolSketch,
        _l10n.handshakeToolGame,
        _l10n.handshakeToolMorse,
        _l10n.handshakeToolTune,
      ]) {
        expect(find.bySemanticsLabel(label), findsOneWidget, reason: label);
      }
      expect(find.textContaining('cannot receive'), findsNothing);
    });

    testWidgets('tools their app lacks are left out and named once', (
      tester,
    ) async {
      await _pump(
        tester,
        dm: _manager(history: [_text('hi')]),
        features: SipFeatureBits.sip1 | SipFeatureBits.dmPlayV1,
      );
      await tester.tap(find.bySemanticsLabel(_l10n.handshakeToolsButton));
      await tester.pumpAndSettle();
      expect(find.bySemanticsLabel(_l10n.handshakeToolSketch), findsNothing);
      expect(
        find.text(
          _l10n.handshakeToolsUnavailable('Sam', 'Sketch, Morse, Tune'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('no tools at all hides the +', (tester) async {
      await _pump(tester, dm: _manager());
      expect(find.bySemanticsLabel(_l10n.handshakeToolsButton), findsNothing);
    });

    testWidgets('known only from their Handshake request: the + waits for '
        'their features and is never hidden', (tester) async {
      // A request carries only the bits it asks for, not the person's
      // tools, so a row filled from it says nothing about the tools.
      await _pump(
        tester,
        dm: _manager(),
        features: SipFeatureBits.allV01,
        advertised: false,
      );
      expect(find.bySemanticsLabel(_l10n.handshakeToolsButton), findsNothing);
      final waiting = find.bySemanticsLabel(_l10n.handshakeToolsChecking);
      expect(waiting, findsOneWidget);
      expect(
        tester.getSemantics(waiting).flagsCollection.isEnabled,
        Tristate.isFalse,
      );
      // The waiting + is its own 48pt node, not a label over the screen.
      expect(tester.getSemantics(waiting).rect.size, const Size(48, 48));
    });
  });

  group('keyboard', () {
    testWidgets('the list scrolls while the message field has focus', (
      tester,
    ) async {
      final now = DateTime.now().millisecondsSinceEpoch;
      await _pump(
        tester,
        dm: _manager(
          history: [
            for (var i = 0; i < 40; i++) _text('message $i', atMs: now + i),
          ],
        ),
      );
      await tester.showKeyboard(find.byType(TextField));
      await tester.pump();
      // The conversation is the one list that scrolls up from the
      // composer.
      final list = find.byWidgetPredicate(
        (w) => w is Scrollable && w.axisDirection == AxisDirection.up,
      );
      final position = tester.state<ScrollableState>(list).position;
      final before = position.pixels;
      // Newest first: the conversation opens at offset 0, and dragging
      // down reads earlier messages.
      expect(before, position.minScrollExtent);
      await tester.drag(list, const Offset(0, 300));
      await tester.pump();
      expect(position.maxScrollExtent, greaterThan(0));
      expect(position.pixels, isNot(before));
    });
  });

  testWidgets('conversation and open tool tray meet the iOS and Android '
      'tap target minimums on a 375pt phone', (tester) async {
    final semantics = tester.ensureSemantics();
    await _pump(
      tester,
      dm: _manager(history: [_text('hello there')]),
      features: _allTools,
    );
    await tester.pump(const Duration(milliseconds: 300));
    await expectLater(tester, meetsGuideline(iOSTapTargetGuideline));
    await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
    await tester.tap(find.bySemanticsLabel(_l10n.handshakeToolsButton));
    await tester.pumpAndSettle();
    await expectLater(tester, meetsGuideline(iOSTapTargetGuideline));
    await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
    semantics.dispose();
  });

  group('viewport stability', () {
    List<SipDmHistoryEntry> chatThenGame(int now) => [
      for (var i = 0; i < 40; i++)
        _text('message $i', outbound: i.isOdd, atMs: now - 90000 + i * 1000),
      playEntry(
        action: SipPlayAction.offer,
        seq: 0,
        outbound: true,
        timestampMs: now - 30000,
      ),
      playEntry(
        action: SipPlayAction.accept,
        seq: 1,
        outbound: false,
        timestampMs: now - 29000,
      ),
      playEntry(
        action: SipPlayAction.move,
        seq: 2,
        outbound: true,
        gamePayload: [4],
        timestampMs: now - 28000,
      ),
    ];

    // The conversation is the one list that scrolls up from the composer.
    Finder list() => find.byWidgetPredicate(
      (w) => w is Scrollable && w.axisDirection == AxisDirection.up,
    );

    ScrollPosition position(WidgetTester tester) =>
        tester.state<ScrollableState>(list()).position;

    /// Adds [entry] as the router would, then checks [still] after every
    /// frame for half a second, so a single bad frame fails the test.
    Future<void> arrive(
      WidgetTester tester,
      SipDmManager dm,
      SipDmHistoryEntry entry, {
      required Finder still,
    }) async {
      final at = tester.getTopLeft(still);
      dm.getSession(_tag)!.messages.add(entry);
      ProviderScope.containerOf(tester.element(find.byType(SipDmScreen)))
          .read(sipDmEpochProvider.notifier)
          .bump();
      for (var frame = 0; frame < 30; frame++) {
        await tester.pump(const Duration(milliseconds: 16));
        expect(
          tester.getTopLeft(still),
          at,
          reason: 'frame $frame of ${entry.contentType.name}',
        );
      }
    }

    testWidgets('opens at the newest message, with the board against the '
        'composer', (tester) async {
      final now = DateTime.now().millisecondsSinceEpoch;
      await _pump(tester, dm: _manager(history: chatThenGame(now)));
      final p = position(tester);
      expect(p.pixels, p.minScrollExtent);
      expect(p.maxScrollExtent, greaterThan(0));
      expect(find.byKey(const ValueKey<String>('ttt_cell_0')), findsOneWidget);
    });

    testWidgets('a game move at the newest message updates the board in '
        'place: no scroll, no movement in any frame', (tester) async {
      final now = DateTime.now().millisecondsSinceEpoch;
      final dm = _manager(history: chatThenGame(now));
      await _pump(tester, dm: dm);
      final cell = find.byKey(const ValueKey<String>('ttt_cell_0'));
      final pixels = position(tester).pixels;

      await arrive(
        tester,
        dm,
        playEntry(
          action: SipPlayAction.move,
          seq: 3,
          outbound: false,
          gamePayload: [0x10],
          timestampMs: now,
        ),
        still: cell,
      );
      expect(find.text('Your turn'), findsOneWidget);
      expect(position(tester).pixels, pixels);

      await arrive(
        tester,
        dm,
        playEntry(
          action: SipPlayAction.move,
          seq: 4,
          outbound: true,
          gamePayload: [8],
          timestampMs: now + 1000,
        ),
        still: cell,
      );
      expect(find.text("Waiting for Sam's move"), findsOneWidget);
      expect(position(tester).pixels, pixels);
    });

    testWidgets('reading earlier messages: a new message, a move or a '
        'reaction out of view below never moves the reader in any frame', (
      tester,
    ) async {
      final now = DateTime.now().millisecondsSinceEpoch;
      final history = chatThenGame(now);
      final dm = _manager(history: history);
      await _pump(tester, dm: dm);
      await tester.drag(list(), const Offset(0, 500));
      await tester.pump(const Duration(milliseconds: 600));
      final reading = find.text('message 34');
      expect(reading, findsOneWidget);
      expect(position(tester).pixels, greaterThan(200));

      final newest = _text('a new message', atMs: now);
      await arrive(tester, dm, newest, still: reading);
      await arrive(
        tester,
        dm,
        playEntry(
          action: SipPlayAction.move,
          seq: 3,
          outbound: false,
          gamePayload: [0x10],
          timestampMs: now + 1000,
        ),
        still: reading,
      );
      // A reaction lands on the newest message, out of view below.
      expect(find.text('a new message'), findsNothing);
      newest.peerReaction = 0;
      ProviderScope.containerOf(tester.element(find.byType(SipDmScreen)))
          .read(sipDmEpochProvider.notifier)
          .bump();
      final at = tester.getTopLeft(reading);
      for (var frame = 0; frame < 30; frame++) {
        await tester.pump(const Duration(milliseconds: 16));
        expect(tester.getTopLeft(reading), at, reason: 'frame $frame');
      }
    });

    testWidgets('a new message at the newest end grows in: older messages '
        'slide up over several frames and never jump or move back', (
      tester,
    ) async {
      final now = DateTime.now().millisecondsSinceEpoch;
      final dm = _manager(history: chatThenGame(now));
      await _pump(tester, dm: dm);
      final title = find.text('Tic-Tac-Toe');
      final start = tester.getTopLeft(title).dy;
      dm.getSession(_tag)!.messages.add(_text('a new message', atMs: now));
      ProviderScope.containerOf(tester.element(find.byType(SipDmScreen)))
          .read(sipDmEpochProvider.notifier)
          .bump();
      final ys = <double>[start];
      for (var frame = 0; frame < 25; frame++) {
        await tester.pump(const Duration(milliseconds: 16));
        ys.add(tester.getTopLeft(title).dy);
      }
      final travel = start - ys.last;
      expect(travel, greaterThan(20), reason: 'the card moves up for it');
      var largestStep = 0.0;
      for (var i = 1; i < ys.length; i++) {
        final step = ys[i - 1] - ys[i];
        expect(step, greaterThanOrEqualTo(0), reason: 'never moves back');
        if (step > largestStep) largestStep = step;
      }
      expect(
        largestStep,
        lessThan(travel / 2),
        reason: 'spread over frames, not one step',
      );
      expect(position(tester).pixels, position(tester).minScrollExtent);
    });

    testWidgets('at the newest message, a new message from them lands at the '
        'composer with no scroll', (tester) async {
      final now = DateTime.now().millisecondsSinceEpoch;
      final dm = _manager(history: chatThenGame(now));
      await _pump(tester, dm: dm);
      dm.getSession(_tag)!.messages.add(_text('a new message', atMs: now));
      ProviderScope.containerOf(tester.element(find.byType(SipDmScreen)))
          .read(sipDmEpochProvider.notifier)
          .bump();
      await tester.pump();
      // It grows in from zero height, then sits against the composer.
      await tester.pump(const Duration(milliseconds: 300));
      final p = position(tester);
      expect(p.pixels, p.minScrollExtent);
      expect(find.text('a new message'), findsOneWidget);
      final composer = tester.getTopLeft(find.byType(TextField));
      expect(
        tester.getBottomLeft(find.text('a new message')).dy,
        lessThan(composer.dy),
      );
    });
  });

  group('read marks follow what is on screen', () {
    ProviderContainer containerOf(WidgetTester tester) =>
        ProviderScope.containerOf(tester.element(find.byType(SipDmScreen)));

    int? readUpTo(WidgetTester tester) =>
        containerOf(tester).read(handshakeConversationReadMarksProvider)[_tag];

    Future<void> receive(
      WidgetTester tester,
      SipDmManager dm,
      SipDmHistoryEntry entry,
    ) async {
      dm.getSession(_tag)!.messages.add(entry);
      containerOf(tester).read(sipDmEpochProvider.notifier).bump();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
    }

    testWidgets('a message that arrives under a sheet stays unread until the '
        'sheet closes', (tester) async {
      final now = DateTime.now().millisecondsSinceEpoch;
      final dm = _manager(history: [_text('first', atMs: now - 5000)]);
      await _pump(tester, dm: dm);
      expect(readUpTo(tester), now - 5000);

      await tester.longPress(find.text('first'));
      await tester.pumpAndSettle();
      expect(
        find.text(_l10n.handshakeMessageActionDeleteForMe),
        findsOneWidget,
      );
      await receive(tester, dm, _text('second', atMs: now));
      expect(readUpTo(tester), now - 5000);

      Navigator.of(
        tester.element(find.text(_l10n.handshakeMessageActionDeleteForMe)),
      ).pop();
      await tester.pumpAndSettle();
      expect(readUpTo(tester), now);
    });

    testWidgets('a message out of view below stays unread until the reader '
        'scrolls to it', (tester) async {
      final now = DateTime.now().millisecondsSinceEpoch;
      final dm = _manager(
        history: [
          for (var i = 0; i < 40; i++)
            _text('message $i', atMs: now - 90000 + i * 1000),
        ],
      );
      await _pump(tester, dm: dm);
      final list = find.byWidgetPredicate(
        (w) => w is Scrollable && w.axisDirection == AxisDirection.up,
      );
      await tester.drag(list, const Offset(0, 900));
      await tester.pump(const Duration(milliseconds: 600));
      final before = readUpTo(tester);

      await receive(tester, dm, _text('new below', atMs: now));
      expect(find.text('new below'), findsNothing);
      expect(readUpTo(tester), before);

      await tester.drag(list, const Offset(0, -5000));
      await tester.pump(const Duration(milliseconds: 600));
      expect(find.text('new below'), findsOneWidget);
      expect(readUpTo(tester), now);
    });

    testWidgets('nothing is marked read while the app is in the background', (
      tester,
    ) async {
      final now = DateTime.now().millisecondsSinceEpoch;
      final dm = _manager(history: [_text('first', atMs: now - 5000)]);
      await _pump(tester, dm: dm);
      final lifecycle = containerOf(tester).read(appLifecycleProvider.notifier);
      lifecycle.didChangeAppLifecycleState(AppLifecycleState.paused);
      await receive(tester, dm, _text('second', atMs: now));
      expect(readUpTo(tester), now - 5000);
      lifecycle.didChangeAppLifecycleState(AppLifecycleState.resumed);
      await tester.pump();
      await tester.pump();
      expect(readUpTo(tester), now);
    });
  });

  group('Show game', () {
    testWidgets('with two games under way, shows and outlines the chosen '
        'one, not the newest', (tester) async {
      final now = DateTime.now().millisecondsSinceEpoch;
      await _pump(
        tester,
        dm: _manager(
          history: [
            playEntry(
              action: SipPlayAction.offer,
              seq: 0,
              outbound: true,
              timestampMs: now - 60000,
            ),
            for (var i = 0; i < 6; i++)
              _text('message $i', atMs: now - 50000 + i * 1000),
            playEntry(
              action: SipPlayAction.offer,
              seq: 0,
              outbound: true,
              instanceId: gameInstanceId + 1,
              game: SipPlayGameType.connectFour,
              timestampMs: now - 1000,
            ),
          ],
        ),
        features: _allTools,
      );
      Finder outlined() => find.byWidgetPredicate(
        (w) => w is Container && w.foregroundDecoration != null,
      );
      expect(outlined(), findsNothing);
      await tester.tap(find.bySemanticsLabel(_l10n.handshakeToolsButton));
      await tester.pumpAndSettle();
      await tester.tap(find.bySemanticsLabel(_l10n.handshakeToolGame));
      await tester.pumpAndSettle();
      await tester.tap(find.bySemanticsLabel('Show game: Tic-Tac-Toe'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      expect(
        find.descendant(of: outlined(), matching: find.text('Tic-Tac-Toe')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: outlined(), matching: find.text('Connect Four')),
        findsNothing,
      );
      // The outline goes once it has drawn the eye.
      await tester.pump(const Duration(seconds: 2));
      expect(outlined(), findsNothing);
    });
  });

  group('contrast and links in bubbles', () {
    testWidgets('an outgoing bubble keeps white text at 4.5:1 or more, the '
        'time included', (tester) async {
      // The default magenta accent, where plain white measured 4.18:1.
      await _pump(
        tester,
        dm: _manager(history: [_text('hi', outbound: true)]),
        theme: AppTheme.darkTheme(AccentColors.magenta),
      );
      final bubble = tester.widget<Container>(
        find
            .ancestor(of: find.text('hi'), matching: find.byType(Container))
            .first,
      );
      final fill = (bubble.decoration! as BoxDecoration).color!;
      expect(
        TextContrast.ratio(SemanticColors.onAccent, fill),
        greaterThanOrEqualTo(TextContrast.minimumTextContrast),
      );
      final times = tester
          .widgetList<Text>(
            find.descendant(
              of: find.byWidget(bubble),
              matching: find.byType(Text),
            ),
          )
          .where((t) => t.data != null && t.data != 'hi');
      for (final time in times) {
        expect(time.style!.color, SemanticColors.onAccent);
      }
    });

    testWidgets('each link in a message is an action a screen reader can '
        'use', (tester) async {
      final handle = tester.ensureSemantics();
      await _pump(
        tester,
        dm: _manager(
          history: [
            _text('see https://example.com/page and -37.8136, 144.9631'),
          ],
        ),
      );
      final bubble = find.bySemanticsLabel(RegExp(r'^From Sam, see '));
      final labels = tester
          .getSemantics(bubble)
          .getSemanticsData()
          .customSemanticsActionIds!
          .map((id) => CustomSemanticsAction.getAction(id)!.label)
          .toSet();
      expect(labels, contains('Open https://example.com/page'));
      expect(labels, contains('Open -37.8136, 144.9631'));
      handle.dispose();
    });
  });

  group('largest text size on a 375pt phone', () {
    Future<void> expectClean(WidgetTester tester) async {
      await tester.pump(const Duration(milliseconds: 300));
      expect(tester.takeException(), isNull);
    }

    testWidgets('conversation with a reply, reactions and the tools', (
      tester,
    ) async {
      final now = DateTime.now().millisecondsSinceEpoch;
      await _pump(
        tester,
        dm: _manager(
          history: [
            _text('hello there', atMs: now - 1000, peerReaction: 0),
            _text(
              'replying to that with a longer message',
              outbound: true,
              atMs: now,
              replyTo: 'hello there',
              localReaction: 1,
            ),
          ],
        ),
        features: _allTools,
        textScaler: largestTextScaler,
      );
      await expectClean(tester);
      await tester.tap(find.bySemanticsLabel(_l10n.handshakeToolsButton));
      await tester.pumpAndSettle();
      await expectClean(tester);
    });

    testWidgets('message actions sheet', (tester) async {
      await _pump(
        tester,
        dm: _manager(history: [_text('hold me')]),
        textScaler: largestTextScaler,
      );
      await tester.longPress(find.text('hold me'));
      await tester.pumpAndSettle();
      expect(
        find.text(_l10n.handshakeMessageActionDeleteForMe),
        findsOneWidget,
      );
      await expectClean(tester);
    });

    testWidgets('empty conversation', (tester) async {
      await _pump(tester, dm: _manager(), textScaler: largestTextScaler);
      await expectClean(tester);
    });

    testWidgets('ended conversation', (tester) async {
      await _pump(
        tester,
        dm: SipDmManager(rateLimiter: SipRateLimiter()),
        textScaler: largestTextScaler,
      );
      await expectClean(tester);
    });

    testWidgets('a refusal notice', (tester) async {
      final probe = await _pump(
        tester,
        dm: _manager(),
        textScaler: largestTextScaler,
      );
      probe.actions!.nextRefusal = HandshakeNotSentReason.notConnected;
      await tester.enterText(find.byType(TextField), 'hi');
      await tester.pump();
      await tester.tap(find.bySemanticsLabel(_l10n.handshakeComposerSend));
      await tester.pump();
      expect(find.text(_l10n.handshakeNotSentNotConnected), findsOneWidget);
      await expectClean(tester);
    });
  });
}
