// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:socialmesh/core/meshcore_constants.dart';
import 'package:socialmesh/core/widgets/app_bottom_sheet.dart';
import 'package:socialmesh/core/widgets/chat_composer.dart';
import 'package:socialmesh/core/widgets/animated_empty_state.dart';
import 'package:socialmesh/core/widgets/animations.dart';
import 'package:socialmesh/core/widgets/jump_to_latest_pill.dart';
import 'package:socialmesh/features/meshcore/providers/meshcore_room_access_provider.dart';
import 'package:socialmesh/features/meshcore/screens/meshcore_chat_screen.dart';
import 'package:socialmesh/l10n/app_localizations.dart';
import 'package:socialmesh/models/meshcore_channel.dart';
import 'package:socialmesh/models/meshcore_contact.dart';
import 'package:socialmesh/providers/app_providers.dart';
import 'package:socialmesh/providers/meshcore_message_providers.dart';
import 'package:socialmesh/providers/meshcore_providers.dart';

MeshCoreContact _testContact() {
  return MeshCoreContact(
    publicKey: Uint8List.fromList(List.generate(32, (i) => i)),
    name: 'TestPeer',
    type: MeshCoreAdvType.chat,
    pathLength: 0,
    path: Uint8List(0),
    lastSeen: DateTime.now(),
  );
}

MeshCoreChannel _testChannel() {
  return MeshCoreChannel(index: 0, name: 'general', psk: Uint8List(16));
}

/// A no-op stand-in for [MeshCoreConversationsNotifier] that keeps an empty
/// initial state without ever touching the message/contact stores. This
/// avoids the sqlite-init path that would otherwise blow up under
/// flutter_test, and short-circuits the `_loadConversations()` call that
/// reads `state` while the notifier is still being constructed (which is
/// what causes the "uninitialized provider" error in production code under
/// test).
class _StubConversationsNotifier extends MeshCoreConversationsNotifier {
  @override
  MeshCoreConversationsState build() {
    return const MeshCoreConversationsState.initial();
  }
}

class _StubRoomAccessNotifier extends MeshCoreRoomAccessNotifier {
  _StubRoomAccessNotifier(this._initial);
  final Map<String, MeshCoreRoomAccess> _initial;

  @override
  Map<String, MeshCoreRoomAccess> build() => _initial;
}

MeshCoreContact _testRoom() {
  return MeshCoreContact(
    publicKey: Uint8List.fromList(List.generate(32, (i) => 0x60 + i)),
    name: 'TestRoom',
    type: MeshCoreAdvType.room,
    pathLength: 0,
    path: Uint8List(0),
    lastSeen: DateTime.now(),
  );
}

Widget _wrap(
  Widget child, {
  Map<String, MeshCoreRoomAccess> roomAccess = const {},
}) {
  return ProviderScope(
    overrides: [
      meshCoreRoomAccessProvider.overrideWith(
        () => _StubRoomAccessNotifier(roomAccess),
      ),
      // Stub session/adapter to null so the chat screen's
      // _subscribeToIncomingMessages takes the no-op branch and we don't
      // pull in the connection-coordinator chain.
      meshCoreSessionProvider.overrideWithValue(null),
      meshCoreAdapterProvider.overrideWithValue(null),
      // Stub the conversations notifier so the contact-chat path's
      // markAsRead() call resolves cleanly without touching sqlite.
      meshCoreConversationsProvider.overrideWith(
        _StubConversationsNotifier.new,
      ),
      linkStatusProvider.overrideWithValue(
        const LinkStatus(
          protocol: LinkProtocol.meshcore,
          status: LinkConnectionStatus.connected,
          deviceName: 'TestDevice',
        ),
      ),
    ],
    child: MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      theme: ThemeData.dark(),
      builder: (context, child) {
        final media = MediaQuery.of(context);
        return MediaQuery(
          data: media.copyWith(disableAnimations: true),
          child: child!,
        );
      },
      home: child,
    ),
  );
}

Future<void> _settle(WidgetTester tester) async {
  // The screen kicks off async storage init in initState. The screen's
  // _loadMessages already swallows storage errors (sqlite is not available
  // in flutter_test). Just pump a few frames so the build settles.
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
  await tester.pump(const Duration(milliseconds: 50));
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  MeshCoreMessage testMessage({
    required String id,
    required String text,
    required bool isOutgoing,
    MeshCoreMessageDeliveryStatus status =
        MeshCoreMessageDeliveryStatus.delivered,
  }) {
    return MeshCoreMessage(
      id: id,
      text: text,
      timestamp: DateTime(2026, 5, 4, 10, 30),
      isOutgoing: isOutgoing,
      status: status,
      senderKey: Uint8List.fromList(List.generate(32, (i) => i + 1)),
      senderName: 'RelayPeer',
    );
  }

  testWidgets(
    'contact chat: renders the canonical AnimatedEmptyState when no messages',
    (tester) async {
      tester.view.physicalSize = const Size(1080, 4000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(
        _wrap(MeshCoreChatScreen.contact(contact: _testContact())),
      );
      await _settle(tester);

      // The hand-rolled Icon+Text empty state has been replaced with the
      // canonical AnimatedEmptyState. Pin the canonical primitive renders
      // when there are no messages, and that the contact-only markAsRead
      // path doesn't crash with a stubbed conversations notifier.
      expect(find.byType(AnimatedEmptyState), findsOneWidget);
    },
  );

  testWidgets(
    'channel chat: renders the canonical AnimatedEmptyState when no messages',
    (tester) async {
      tester.view.physicalSize = const Size(1080, 4000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(
        _wrap(MeshCoreChatScreen.channel(channel: _testChannel())),
      );
      await _settle(tester);

      // Same canonical primitive used for both contact and channel chats.
      expect(find.byType(AnimatedEmptyState), findsOneWidget);
    },
  );

  testWidgets('chat renders the canonical Meshtastic-style composer', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1080, 4000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(
      _wrap(MeshCoreChatScreen.contact(contact: _testContact())),
    );
    await _settle(tester);

    expect(find.byType(ChatComposer), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(ChatComposer),
        matching: find.byType(TextField),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byType(ChatComposer),
        matching: find.byIcon(Icons.send),
      ),
      findsOneWidget,
    );
  });

  testWidgets(
    'chat aligns incoming and outgoing bubbles like Meshtastic chat',
    (tester) async {
      tester.view.physicalSize = const Size(1080, 4000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(
        _wrap(
          MeshCoreChatScreen.contact(
            contact: _testContact(),
            initialMessages: [
              testMessage(
                id: 'incoming',
                text: 'incoming packet',
                isOutgoing: false,
              ),
              testMessage(
                id: 'outgoing',
                text: 'outgoing packet',
                isOutgoing: true,
              ),
            ],
          ),
        ),
      );
      await _settle(tester);

      final incomingRect = tester.getRect(find.text('incoming packet'));
      final outgoingRect = tester.getRect(find.text('outgoing packet'));

      expect(incomingRect.left, lessThan(outgoingRect.left));
      expect(outgoingRect.right, greaterThan(incomingRect.right));
    },
  );

  testWidgets('chat send button stays inert for empty drafts and sends text', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1080, 4000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(
      _wrap(MeshCoreChatScreen.contact(contact: _testContact())),
    );
    await _settle(tester);

    final sendTapTarget = find
        .descendant(
          of: find.byType(ChatComposer),
          matching: find.byType(GestureDetector),
        )
        .last;

    await tester.tap(sendTapTarget, warnIfMissed: false);
    await tester.pump();
    expect(find.text('fresh meshcore message'), findsNothing);

    await tester.enterText(
      find.descendant(
        of: find.byType(ChatComposer),
        matching: find.byType(TextField),
      ),
      'fresh meshcore message',
    );
    await tester.pump();
    await tester.tap(sendTapTarget, warnIfMissed: false);
    await tester.pump();

    expect(find.text('fresh meshcore message'), findsOneWidget);
    // The send reads self info, whose provider schedules its load on a
    // zero-length timer; let it run before the tree is torn down.
    await tester.pump(const Duration(milliseconds: 100));
  });

  testWidgets('a DM draft is held to the 158 bytes a frame carries', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1080, 4000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(
      _wrap(MeshCoreChatScreen.contact(contact: _testContact())),
    );
    await _settle(tester);

    final composer = tester.widget<ChatComposer>(find.byType(ChatComposer));
    expect(composer.maxLength, 158);
    expect(composer.budgetResolver!('a' * 158).fitsInPacket, isTrue);
    expect(composer.budgetResolver!('a' * 159).fitsInPacket, isFalse);
    // Bytes, not characters: 39 four-byte emoji fit, 40 do not.
    expect(composer.budgetResolver!('📡' * 39).fitsInPacket, isTrue);
    expect(composer.budgetResolver!('📡' * 40).fitsInPacket, isFalse);
  });

  testWidgets('a channel draft leaves room for the sender name', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1080, 4000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(
      _wrap(MeshCoreChatScreen.channel(channel: _testChannel())),
    );
    await _settle(tester);

    // No self info loaded: the name is taken at its 31-byte maximum.
    final composer = tester.widget<ChatComposer>(find.byType(ChatComposer));
    expect(composer.maxLength, 127);
    expect(composer.budgetResolver!('a' * 128).fitsInPacket, isFalse);
  });

  testWidgets('chat info sheet opens from the header action', (tester) async {
    tester.view.physicalSize = const Size(1080, 4000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(
      _wrap(MeshCoreChatScreen.contact(contact: _testContact())),
    );
    await _settle(tester);

    await tester.tap(find.byIcon(Icons.info_outline_rounded).first);
    await tester.pump(const Duration(milliseconds: 500));

    expect(find.text('TestPeer'), findsWidgets);
    expect(find.textContaining('00010203'), findsOneWidget);

    Navigator.of(tester.element(find.byType(MeshCoreChatScreen))).pop();
    await tester.pump();
  });

  // D14: send-semantics regression pins. The bug was that `_sendMessage`
  // waited for RESP_CODE_OK on both chat types, but firmware actually
  // returns RESP_CODE_SENT (0x06) for contact sends. iPhone bridge
  // captured a real false `send.timeout` on a contact whose 0x82
  // routed-ack already arrived. These three pure helpers are extracted
  // so the wire-level behaviour is testable independently of the
  // widget tree.
  group('meshCoreExpectedSendResponseCode (D14)', () {
    test('contact send waits for RESP_CODE_SENT (0x06) not OK (0x00)', () {
      // The actual D14 bug: pre-fix this returned ok for both, causing
      // a 5s false timeout on every contact send despite firmware
      // having queued the message and a routed-ack arriving.
      expect(
        meshCoreExpectedSendResponseCode(MeshCoreChatType.contact),
        equals(MeshCoreResponses.sent),
      );
      expect(
        meshCoreExpectedSendResponseCode(MeshCoreChatType.contact),
        equals(0x06),
      );
    });

    test('channel send still waits for RESP_CODE_OK (0x00)', () {
      // Regression pin: the channel path was working pre-D14 and must
      // not change. Channels are flooded with no per-recipient ack so
      // OK with empty payload IS the entire firmware confirmation.
      expect(
        meshCoreExpectedSendResponseCode(MeshCoreChatType.channel),
        equals(MeshCoreResponses.ok),
      );
      expect(
        meshCoreExpectedSendResponseCode(MeshCoreChatType.channel),
        equals(0x00),
      );
    });

    test('contact and channel return distinct codes', () {
      // Defensive: if someone refactors `MeshCoreResponses` and
      // accidentally aliases sent and ok, the bug returns silently.
      // This test would catch that even if the individual asserts
      // above were updated to use the constants.
      expect(
        meshCoreExpectedSendResponseCode(MeshCoreChatType.contact),
        isNot(
          equals(meshCoreExpectedSendResponseCode(MeshCoreChatType.channel)),
        ),
      );
    });
  });

  group('meshCoreOutgoingStatusMayMove', () {
    const pending = MeshCoreMessageDeliveryStatus.pending;
    const sent = MeshCoreMessageDeliveryStatus.sent;
    const delivered = MeshCoreMessageDeliveryStatus.delivered;
    const failed = MeshCoreMessageDeliveryStatus.failed;
    bool may(
      MeshCoreMessageDeliveryStatus from,
      MeshCoreMessageDeliveryStatus to,
    ) => meshCoreOutgoingStatusMayMove(from, to);

    test(
      'a late timeout never fails a message the radio or peer confirmed',
      () {
        expect(may(sent, failed), isFalse);
        expect(may(delivered, failed), isFalse);
      },
    );

    test('a real timeout still fails a pending message', () {
      expect(may(pending, failed), isTrue);
    });

    test('the peer confirmation marks pending and sent messages delivered', () {
      expect(may(pending, delivered), isTrue);
      expect(may(sent, delivered), isTrue);
    });

    test('a second confirmation is a no-op', () {
      expect(may(delivered, delivered), isFalse);
    });

    test('a confirmation does not silently reverse a failure', () {
      expect(may(failed, delivered), isFalse);
    });

    test('the radio accepting a send never steps a message back', () {
      expect(may(pending, sent), isTrue);
      expect(may(delivered, sent), isFalse);
      expect(may(failed, sent), isFalse);
    });

    test('nothing moves to pending; the retry path sets that itself', () {
      for (final from in MeshCoreMessageDeliveryStatus.values) {
        expect(may(from, pending), isFalse);
      }
    });
  });

  // ---------------------------------------------------------------------
  // D30: message UX parity
  //
  // Pins the structural shape of the new affordances so a regression
  // that re-introduces the pre-D30 UI (no jump-to-bottom pill, no
  // long-press menu, no SNR/path readout, no delete-locally) trips
  // here instead of silently shipping.
  // ---------------------------------------------------------------------
  group('channel sender from the text prefix', () {
    // A channel frame carries its sender only as `<name>: ` in the text.
    Future<void> pumpChannel(WidgetTester tester, String text) async {
      tester.view.physicalSize = const Size(1080, 4000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      await tester.pumpWidget(
        _wrap(
          MeshCoreChatScreen.channel(
            channel: _testChannel(),
            initialMessages: [
              MeshCoreMessage(
                id: 'channel-in',
                text: text,
                timestamp: DateTime(2026, 11, 30, 21, 56),
                isOutgoing: false,
                status: MeshCoreMessageDeliveryStatus.delivered,
              ),
            ],
          ),
        ),
      );
      await _settle(tester);
    }

    testWidgets('shows the sender name and the body without the prefix', (
      tester,
    ) async {
      await pumpChannel(tester, 'Jeff_KB7TJM: Pretty good. How about you?');

      expect(find.text('Jeff_KB7TJM'), findsOneWidget);
      expect(find.text('Pretty good. How about you?'), findsOneWidget);
      expect(find.textContaining('Jeff_KB7TJM:'), findsNothing);
      expect(find.text('Unknown'), findsNothing);
    });

    testWidgets('leaves text with no sender prefix untouched', (tester) async {
      await pumpChannel(tester, 'no prefix here');

      expect(find.text('no prefix here'), findsOneWidget);
      expect(find.text('Unknown'), findsOneWidget);
    });
  });

  group('D30 message UX parity', () {
    MeshCoreMessage failedOutbound() {
      return MeshCoreMessage(
        id: 'failed-1',
        text: 'failed packet',
        timestamp: DateTime(2026, 5, 4, 10, 30),
        isOutgoing: true,
        status: MeshCoreMessageDeliveryStatus.failed,
      );
    }

    MeshCoreMessage inboundWithLinkMeta() {
      return MeshCoreMessage(
        id: 'inbound-meta',
        text: 'inbound packet',
        timestamp: DateTime(2026, 5, 4, 10, 30),
        isOutgoing: false,
        status: MeshCoreMessageDeliveryStatus.delivered,
        senderKey: Uint8List.fromList(List.generate(32, (i) => i + 1)),
        senderName: 'RelayPeer',
        pathLength: 2,
        snrQuarter: -14, // -3.5 dB
      );
    }

    testWidgets(
      'jump-to-latest pill is present in the chat layout (D30 Part D)',
      (tester) async {
        tester.view.physicalSize = const Size(1080, 4000);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        await tester.pumpWidget(
          _wrap(
            MeshCoreChatScreen.contact(
              contact: _testContact(),
              initialMessages: [
                testMessage(id: 'one', text: 'first', isOutgoing: false),
              ],
            ),
          ),
        );
        await _settle(tester);

        // The pill is mounted inside a Stack overlay regardless of the
        // user's scroll position; visibility flips via AnimatedOpacity
        // and IgnorePointer when the user scrolls away from the bottom.
        // Pin the structural mount so a regression that drops it (or
        // reverts to a plain ListView) is caught here.
        expect(find.byType(JumpToLatestPill), findsOneWidget);
      },
    );

    testWidgets(
      'inbound bubble surfaces inline SNR + hop-count metadata (D30 Part C)',
      (tester) async {
        tester.view.physicalSize = const Size(1080, 4000);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        await tester.pumpWidget(
          _wrap(
            MeshCoreChatScreen.contact(
              contact: _testContact(),
              initialMessages: [inboundWithLinkMeta()],
            ),
          ),
        );
        await _settle(tester);

        // -14 / 4 = -3.5 dB; pathLength 2 -> "via 2 hops".
        expect(
          find.textContaining('SNR -3.5 dB'),
          findsOneWidget,
          reason: 'inbound bubble must show parsed SNR in dB',
        );
        expect(
          find.textContaining('via 2 hops'),
          findsOneWidget,
          reason: 'inbound bubble must show parsed hop count',
        );
      },
    );

    testWidgets(
      'inbound bubble shows "direct" when pathLength is 0 (live-smoke fix)',
      (tester) async {
        tester.view.physicalSize = const Size(1080, 4000);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        // Live D30 smoke surfaced "via 0 hops" on legacy channel
        // bubbles where the firmware reports pathLen == 0 (no
        // intermediate relays). That reads awkwardly. The widget now
        // treats hops <= 1 as "direct"; pin both 0 and 1.
        await tester.pumpWidget(
          _wrap(
            MeshCoreChatScreen.contact(
              contact: _testContact(),
              initialMessages: [
                MeshCoreMessage(
                  id: 'inbound-direct-0',
                  text: 'unrelayed',
                  timestamp: DateTime(2026, 5, 4, 10, 30),
                  isOutgoing: false,
                  status: MeshCoreMessageDeliveryStatus.delivered,
                  senderKey: Uint8List.fromList(
                    List.generate(32, (i) => i + 1),
                  ),
                  pathLength: 0,
                ),
              ],
            ),
          ),
        );
        await _settle(tester);

        expect(find.textContaining('direct'), findsOneWidget);
        expect(find.textContaining('via 0 hops'), findsNothing);
      },
    );

    testWidgets('inbound bubble HIDES path metadata when pathLength is 0xFF '
        '(firmware "path unknown" sentinel - D30 live-smoke fix)', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1080, 4000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      // Live D30 smoke surfaced "via 255 hops" on every contact DM
      // bubble after the radios were brought onto a common region.
      // 0xFF (255) is the firmware sentinel for "path unknown / not
      // yet established", not a literal hop count; the metadata row
      // must hide the path part (SNR if present still renders).
      await tester.pumpWidget(
        _wrap(
          MeshCoreChatScreen.contact(
            contact: _testContact(),
            initialMessages: [
              MeshCoreMessage(
                id: 'inbound-pathless',
                text: 'fresh DM',
                timestamp: DateTime(2026, 5, 4, 10, 30),
                isOutgoing: false,
                status: MeshCoreMessageDeliveryStatus.delivered,
                senderKey: Uint8List.fromList(List.generate(32, (i) => i + 1)),
                pathLength: 0xFF,
                snrQuarter: -8,
              ),
            ],
          ),
        ),
      );
      await _settle(tester);

      expect(find.textContaining('via 255 hops'), findsNothing);
      expect(find.textContaining('255'), findsNothing);
      // SNR still renders even when path is unknown.
      expect(find.textContaining('SNR -2.0 dB'), findsOneWidget);
    });

    testWidgets(
      'outbound bubble does NOT show inline link metadata (D30 Part C)',
      (tester) async {
        tester.view.physicalSize = const Size(1080, 4000);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        // Outbound carries no SNR or path from firmware; the metadata
        // row must stay collapsed even if the model fields somehow
        // leaked across (defence against a future model refactor that
        // accidentally copies inbound fields onto outbound bubbles).
        await tester.pumpWidget(
          _wrap(
            MeshCoreChatScreen.contact(
              contact: _testContact(),
              initialMessages: [
                MeshCoreMessage(
                  id: 'outbound-with-fake-meta',
                  text: 'outgoing packet',
                  timestamp: DateTime(2026, 5, 4, 10, 30),
                  isOutgoing: true,
                  status: MeshCoreMessageDeliveryStatus.sent,
                  pathLength: 5, // ignored on outbound
                  snrQuarter: -10, // ignored on outbound
                ),
              ],
            ),
          ),
        );
        await _settle(tester);

        expect(find.textContaining('SNR'), findsNothing);
        expect(find.textContaining('hops'), findsNothing);
      },
    );

    testWidgets(
      'long-press on a failed outbound bubble surfaces Copy + Retry + '
      'Delete (D30 Part E)',
      (tester) async {
        tester.view.physicalSize = const Size(1080, 4000);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        await tester.pumpWidget(
          _wrap(
            MeshCoreChatScreen.contact(
              contact: _testContact(),
              initialMessages: [failedOutbound()],
            ),
          ),
        );
        await _settle(tester);

        // Long-press the failed bubble. The bubble's GestureDetector
        // surrounds the inner Container so any text inside it is a
        // valid hit-target.
        await tester.longPress(find.text('failed packet'));
        await tester.pump(const Duration(milliseconds: 300));

        // The action sheet is an AppBottomSheet.showActions surface.
        // All three actions must be present for failed outbound.
        expect(find.byType(AppBottomSheet), findsOneWidget);
        expect(find.text('Copy'), findsOneWidget);
        expect(find.text('Retry'), findsOneWidget);
        expect(find.text('Delete locally'), findsOneWidget);
      },
    );

    testWidgets(
      'long-press on an inbound bubble does NOT show Retry (D30 Part E)',
      (tester) async {
        tester.view.physicalSize = const Size(1080, 4000);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        await tester.pumpWidget(
          _wrap(
            MeshCoreChatScreen.contact(
              contact: _testContact(),
              initialMessages: [
                testMessage(
                  id: 'inbound-1',
                  text: 'inbound packet',
                  isOutgoing: false,
                ),
              ],
            ),
          ),
        );
        await _settle(tester);

        await tester.longPress(find.text('inbound packet'));
        await tester.pump(const Duration(milliseconds: 300));

        // Inbound + delivered: Retry must be hidden so a stray tap
        // can't try to "retry sending" a message we received. Copy
        // and Delete locally are still offered.
        expect(find.text('Copy'), findsOneWidget);
        expect(find.text('Delete locally'), findsOneWidget);
        expect(find.text('Retry'), findsNothing);
      },
    );

    testWidgets(
      'long-press on a successfully sent outbound bubble does NOT show '
      'Retry (D30 Part B/E)',
      (tester) async {
        tester.view.physicalSize = const Size(1080, 4000);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        // Retry is gated to `failed` outbound only. Pin that gate so
        // a future regression that loosens the predicate (e.g. allows
        // retry for `sent` too) trips here. Resending a delivered
        // message would create a duplicate at the peer.
        await tester.pumpWidget(
          _wrap(
            MeshCoreChatScreen.contact(
              contact: _testContact(),
              initialMessages: [
                MeshCoreMessage(
                  id: 'sent-ok',
                  text: 'happy path',
                  timestamp: DateTime(2026, 5, 4, 10, 30),
                  isOutgoing: true,
                  status: MeshCoreMessageDeliveryStatus.delivered,
                ),
              ],
            ),
          ),
        );
        await _settle(tester);

        await tester.longPress(find.text('happy path'));
        await tester.pump(const Duration(milliseconds: 300));

        expect(find.text('Copy'), findsOneWidget);
        expect(find.text('Delete locally'), findsOneWidget);
        expect(find.text('Retry'), findsNothing);
      },
    );

    test(
      'MeshCoreMessage round-trips snrQuarter through copyWith (D30 model)',
      () {
        // copyWith only takes a status override - the rest of the
        // fields (including snrQuarter) must propagate untouched so
        // a status flip during retry doesn't drop the inbound link
        // metadata we already showed the user.
        final msg = MeshCoreMessage(
          id: 'm1',
          text: 't',
          timestamp: DateTime(2026, 5, 4),
          isOutgoing: false,
          status: MeshCoreMessageDeliveryStatus.delivered,
          pathLength: 3,
          snrQuarter: -8,
        );
        final flipped = msg.copyWith(
          status: MeshCoreMessageDeliveryStatus.delivered,
        );
        expect(flipped.snrQuarter, equals(-8));
        expect(flipped.pathLength, equals(3));
      },
    );
  });

  group('Message path', () {
    MeshCoreMessage received(String text, {Uint8List? path}) => MeshCoreMessage(
      id: text,
      text: text,
      timestamp: DateTime(2026, 12, 18, 8, 10),
      isOutgoing: false,
      status: MeshCoreMessageDeliveryStatus.delivered,
      pathLength: path?.length,
      pathBytes: path,
    );

    testWidgets('long-press offers Path and lists each hop', (tester) async {
      tester.view.physicalSize = const Size(1080, 4000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(
        _wrap(
          MeshCoreChatScreen.channel(
            channel: _testChannel(),
            initialMessages: [
              received(
                'Bot: Pong!',
                path: Uint8List.fromList([0x9d, 0xe2, 0x93]),
              ),
            ],
          ),
        ),
      );
      await _settle(tester);

      await tester.longPress(find.text('Pong!'));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('Path'));
      await tester.pump(const Duration(milliseconds: 300));

      expect(
        find.byKey(const ValueKey('meshcore-message-path-list')),
        findsOneWidget,
      );
      expect(find.text('1. 9D'), findsOneWidget);
      expect(find.text('2. E2'), findsOneWidget);
      expect(find.text('3. 93'), findsOneWidget);
      expect(find.text('Unknown repeater'), findsNWidgets(3));
    });

    testWidgets('no Path action without a known path', (tester) async {
      tester.view.physicalSize = const Size(1080, 4000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(
        _wrap(
          MeshCoreChatScreen.channel(
            channel: _testChannel(),
            initialMessages: [received('Bot: Ping')],
          ),
        ),
      );
      await _settle(tester);

      await tester.longPress(find.text('Ping'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Copy'), findsOneWidget);
      expect(find.text('Path'), findsNothing);
    });
  });

  group('Room access', () {
    const joinBanner = ValueKey('meshcore-room-access-join');
    const readOnlyBanner = ValueKey('meshcore-room-access-read-only');

    bool composerEnabled(WidgetTester tester) =>
        tester.widget<ChatComposer>(find.byType(ChatComposer)).enabled;

    setUp(() => FlutterSecureStorage.setMockInitialValues({}));

    testWidgets('a direct chat shows no room banner', (tester) async {
      await tester.pumpWidget(
        _wrap(MeshCoreChatScreen.contact(contact: _testContact())),
      );
      await _settle(tester);
      expect(find.byKey(joinBanner), findsNothing);
      expect(find.byKey(readOnlyBanner), findsNothing);
    });

    testWidgets('a room not joined offers the login and keeps the composer', (
      tester,
    ) async {
      await tester.pumpWidget(
        _wrap(MeshCoreChatScreen.contact(contact: _testRoom())),
      );
      await _settle(tester);
      expect(find.byKey(joinBanner), findsOneWidget);
      expect(composerEnabled(tester), isTrue);

      await tester.tap(find.byKey(joinBanner));
      await _settle(tester);
      const remember = ValueKey('meshcore-room-login-remember');
      expect(tester.widget<ThemedSwitch>(find.byKey(remember)).value, isFalse);

      // The label toggles the switch as well as the switch itself.
      await tester.tap(find.text('Remember password'));
      await _settle(tester);
      expect(tester.widget<ThemedSwitch>(find.byKey(remember)).value, isTrue);
    });

    testWidgets('read-only access disables the composer', (tester) async {
      final room = _testRoom();
      await tester.pumpWidget(
        _wrap(
          MeshCoreChatScreen.contact(contact: room),
          roomAccess: {room.publicKeyHex: MeshCoreRoomAccess.readOnly},
        ),
      );
      await _settle(tester);
      expect(find.byKey(readOnlyBanner), findsOneWidget);
      expect(composerEnabled(tester), isFalse);
    });

    testWidgets('read/write access shows no banner', (tester) async {
      final room = _testRoom();
      await tester.pumpWidget(
        _wrap(
          MeshCoreChatScreen.contact(contact: room),
          roomAccess: {room.publicKeyHex: MeshCoreRoomAccess.readWrite},
        ),
      );
      await _settle(tester);
      expect(find.byKey(joinBanner), findsNothing);
      expect(find.byKey(readOnlyBanner), findsNothing);
      expect(composerEnabled(tester), isTrue);
    });
  });
}
