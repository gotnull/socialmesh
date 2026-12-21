// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

// The game card in a conversation: one card per game at its offer,
// updated in place with nothing above the board moving, the latest move
// marked, new entries announced to screen readers, honest captions, local
// Withdraw and a confirmed Delete, inline "Not sent" refusals whose retry
// never skips a confirmation, and layouts that hold at the largest text
// size on a 375pt phone.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:socialmesh/features/sip/play/handshake_game_actions.dart';
import 'package:socialmesh/features/sip/play/sip_play_bubble.dart';
import 'package:socialmesh/l10n/app_localizations_en.dart';
import 'package:socialmesh/providers/sip_providers.dart';
import 'package:socialmesh/services/audio/sip_play_sound_service.dart';
import 'package:socialmesh/services/protocol/sip/play/games/tictactoe/ttt_rules.dart';
import 'package:socialmesh/services/protocol/sip/play/sip_play_constants.dart';
import 'package:socialmesh/services/protocol/sip/play/sip_play_engine.dart';
import 'package:socialmesh/services/protocol/sip/sip_dm.dart';

import '../widgets/handshake_test_harness.dart';
import 'game_test_fixtures.dart';

final _l10n = AppLocalizationsEn();

/// Lets a confirm sheet open or close. The board's turn pulse repeats, so
/// the test never settles by itself.
Future<void> _settleSheet(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 600));
}

/// The entries the conversation lays out, rendered as the timeline would.
Widget _timeline(SipDmManager dm, {VoidCallback? onDismiss}) {
  final history = dm.getHistory(gameSessionTag)!;
  return Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      for (final entry in handshakeTimelineEntries(history))
        SipPlayBubble(
          sessionTag: gameSessionTag,
          peerNodeId: gamePeerId,
          entryPayload: entry.payload!,
          entryTimestampMs: entry.timestampMs,
          onDismiss: onDismiss,
        ),
    ],
  );
}

/// You offered Tic-Tac-Toe, Sam accepted, you took the centre, Sam took
/// the top left. It is your turn.
List<SipDmHistoryEntry> _tttYourTurn() => [
  playEntry(action: SipPlayAction.offer, seq: 0, outbound: true),
  playEntry(action: SipPlayAction.accept, seq: 1, outbound: false),
  playEntry(
    action: SipPlayAction.move,
    seq: 2,
    outbound: true,
    gamePayload: [4],
  ),
  playEntry(
    action: SipPlayAction.move,
    seq: 3,
    outbound: false,
    gamePayload: [0x10],
  ),
];

void main() {
  Future<void> receive(
    WidgetTester tester,
    SipDmManager dm,
    List<int> m, {
    required int seq,
    required bool outbound,
  }) async {
    addEntries(dm, [
      playEntry(
        action: SipPlayAction.move,
        seq: seq,
        outbound: outbound,
        gamePayload: m,
      ),
    ]);
    ProviderScope.containerOf(tester.element(find.byType(SipPlayBubble)))
        .read(sipDmEpochProvider.notifier)
        .bump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  group('one card per game, updated in place', () {
    testWidgets('the game shows once, at its offer, with no move-by-move '
        'rows and the latest move marked', (tester) async {
      final dm = gameManager();
      addEntries(dm, _tttYourTurn());
      await pumpGame(tester, _timeline(dm), dm: dm);

      expect(find.byType(SipPlayBubble), findsOneWidget);
      expect(find.text('You offered Tic-Tac-Toe'), findsNothing);
      expect(find.text('Sam accepted Tic-Tac-Toe'), findsNothing);
      expect(find.text('You played row 2, column 2'), findsNothing);
      expect(find.text('Your turn'), findsOneWidget);
      expect(find.text('You play X.'), findsOneWidget);
      expect(
        find.bySemanticsLabel("Row 1, column 1, O, Sam's, last move"),
        findsOneWidget,
      );
    });

    testWidgets('a move updates the board in place: the title, the action '
        'and every cell stay where they are', (tester) async {
      final dm = gameManager();
      addEntries(dm, _tttYourTurn());
      await pumpGame(tester, _timeline(dm), dm: dm);
      final title = find.text('Tic-Tac-Toe');
      final firstCell = find.byKey(const ValueKey<String>('ttt_cell_0'));
      final lastCell = find.byKey(const ValueKey<String>('ttt_cell_8'));
      final titleAt = tester.getTopLeft(title);
      final firstAt = tester.getTopLeft(firstCell);
      final lastAt = tester.getTopLeft(lastCell);
      final boardState = tester.state(firstCell);

      await receive(tester, dm, [8], seq: 4, outbound: true);
      expect(find.text("Waiting for Sam's move"), findsOneWidget);
      expect(tester.getTopLeft(title), titleAt);
      expect(tester.getTopLeft(firstCell), firstAt);
      expect(tester.getTopLeft(lastCell), lastAt);
      expect(
        identical(tester.state(firstCell), boardState),
        isTrue,
        reason: 'the board is updated, never rebuilt from scratch',
      );
      expect(
        find.bySemanticsLabel('Row 3, column 3, X, yours, last move'),
        findsOneWidget,
      );

      await receive(tester, dm, [0x12], seq: 5, outbound: false);
      expect(find.text('Your turn'), findsOneWidget);
      expect(tester.getTopLeft(title), titleAt);
      expect(tester.getTopLeft(firstCell), firstAt);
      expect(tester.getTopLeft(lastCell), lastAt);
    });

    testWidgets("the other player's move is announced; opening is quiet and "
        'your own move is not announced', (tester) async {
      final announced = <String>[];
      tester.binding.defaultBinaryMessenger
          .setMockDecodedMessageHandler<Object?>(SystemChannels.accessibility, (
            message,
          ) async {
            final data = (message! as Map)['data'] as Map;
            if (data['message'] case final String text) announced.add(text);
            return null;
          });
      addTearDown(
        () => tester.binding.defaultBinaryMessenger
            .setMockDecodedMessageHandler<Object?>(
              SystemChannels.accessibility,
              null,
            ),
      );
      final dm = gameManager();
      addEntries(dm, _tttYourTurn());
      await pumpGame(tester, _timeline(dm), dm: dm);
      expect(announced, isEmpty);

      await receive(tester, dm, [8], seq: 4, outbound: true);
      expect(announced, isEmpty);

      await receive(tester, dm, [0x12], seq: 5, outbound: false);
      expect(announced, ['Sam played row 1, column 3']);
    });

    testWidgets('after your move the caption waits, it never says received', (
      tester,
    ) async {
      final dm = gameManager();
      addEntries(dm, [
        ..._tttYourTurn(),
        playEntry(
          action: SipPlayAction.move,
          seq: 4,
          outbound: true,
          gamePayload: [8],
        ),
      ]);
      await pumpGame(tester, _timeline(dm), dm: dm);
      expect(find.text("Waiting for Sam's move"), findsOneWidget);
      expect(find.textContaining('received'), findsNothing);
      expect(find.textContaining('delivered'), findsNothing);
    });

    testWidgets('a game whose offer is gone leaves nothing behind', (
      tester,
    ) async {
      final dm = gameManager();
      addEntries(dm, _tttYourTurn().sublist(1));
      expect(handshakeTimelineEntries(dm.getHistory(gameSessionTag)!), isEmpty);
      await pumpGame(
        tester,
        SipPlayBubble(
          sessionTag: gameSessionTag,
          peerNodeId: gamePeerId,
          entryPayload: dm.getHistory(gameSessionTag)!.last.payload!,
          entryTimestampMs: dm.getHistory(gameSessionTag)!.last.timestampMs,
        ),
        dm: dm,
      );
      expect(find.text('Your turn'), findsNothing);
    });
  });

  group('offers', () {
    testWidgets('your pending offer waits for Sam; Withdraw is local', (
      tester,
    ) async {
      final dm = gameManager();
      addEntries(dm, [
        playEntry(action: SipPlayAction.offer, seq: 0, outbound: true),
      ]);
      var dismissed = 0;
      final probe = await pumpGame(
        tester,
        _timeline(dm, onDismiss: () => dismissed += 1),
        dm: dm,
      );
      expect(find.text('Waiting for Sam to accept'), findsOneWidget);
      expect(find.textContaining('this phone only'), findsOneWidget);

      await tester.tap(find.text('Withdraw'));
      await tester.pump();
      expect(dm.getHistory(gameSessionTag), isEmpty);
      expect(dismissed, 1);
      expect(probe.calls, isEmpty, reason: 'Withdraw sends nothing');
    });

    testWidgets('an incoming offer names the person; Accept is explicit', (
      tester,
    ) async {
      final dm = gameManager();
      addEntries(dm, [
        playEntry(
          action: SipPlayAction.offer,
          seq: 0,
          outbound: false,
          game: SipPlayGameType.connectFour,
        ),
      ]);
      final probe = await pumpGame(tester, _timeline(dm), dm: dm);
      expect(find.text('Sam wants to play Connect Four'), findsOneWidget);
      expect(probe.calls, isEmpty);

      await tester.tap(find.text('Accept'));
      await tester.pump();
      expect(probe.calls, ['respond:true']);
    });

    testWidgets('a refused answer stays on screen with no generic Try '
        'again: the user answers again with Accept or Decline', (tester) async {
      final dm = gameManager();
      addEntries(dm, [
        playEntry(action: SipPlayAction.offer, seq: 0, outbound: false),
      ]);
      final probe = await pumpGame(
        tester,
        _timeline(dm),
        dm: dm,
        next: airtimeRefusal,
      );
      await tester.tap(find.text('Decline'));
      await tester.pump();
      expect(
        find.text(
          'Not sent: the shared airtime limit is reached. '
          'Try again in a minute.',
        ),
        findsOneWidget,
      );
      expect(find.textContaining('conversation has ended'), findsNothing);
      // A retry that does not say what it answers could accept an offer
      // the user meant to decline.
      expect(find.text(_l10n.handshakeTryAgain), findsNothing);
      probe.actions!.next = HandshakeGameSendResult.accepted;
      await tester.tap(find.text('Accept'));
      await tester.pump();
      expect(probe.calls, ['respond:false', 'respond:true']);
    });
  });

  group('moves', () {
    testWidgets('on a 375pt phone each Connect Four column is at least 44pt '
        'wide and takes a tap anywhere across it', (tester) async {
      final semantics = tester.ensureSemantics();
      final dm = gameManager();
      addEntries(dm, [
        playEntry(
          action: SipPlayAction.offer,
          seq: 0,
          outbound: false,
          game: SipPlayGameType.connectFour,
        ),
        playEntry(
          action: SipPlayAction.accept,
          seq: 1,
          outbound: true,
          game: SipPlayGameType.connectFour,
        ),
        playEntry(
          action: SipPlayAction.move,
          seq: 2,
          outbound: false,
          game: SipPlayGameType.connectFour,
          // Sam offered, so Sam plays red and went first, in column 4.
          gamePayload: [3],
        ),
      ]);
      final probe = await pumpGame(tester, _timeline(dm), dm: dm);
      for (var col = 0; col < 7; col++) {
        final column = find.byKey(ValueKey<String>('c4_col_$col'));
        expect(
          tester.getSize(column).width,
          greaterThanOrEqualTo(44),
          reason: 'column ${col + 1}',
        );
      }
      await expectLater(tester, meetsGuideline(iOSTapTargetGuideline));
      // Just inside the left edge of the first column, where the board's
      // padding used to swallow the tap.
      final first = find.byKey(const ValueKey<String>('c4_col_0'));
      expect(find.text('Your turn'), findsOneWidget);
      await tester.tapAt(tester.getTopLeft(first) + const Offset(1, 60));
      await tester.pump();
      expect(probe.calls, hasLength(1));
      expect(probe.calls.single, startsWith('move:'));
      semantics.dispose();
    });

    testWidgets('a tap on an empty cell sends that move', (tester) async {
      final dm = gameManager();
      addEntries(dm, _tttYourTurn());
      final probe = await pumpGame(tester, _timeline(dm), dm: dm);
      await tester.tap(find.byKey(const ValueKey<String>('ttt_cell_8')));
      await tester.pump();
      expect(probe.calls, ['move:8']);
      expect(find.text('Your move: sending'), findsOneWidget);
    });

    testWidgets('a refused move clears the ghost and offers Try again', (
      tester,
    ) async {
      final dm = gameManager();
      addEntries(dm, _tttYourTurn());
      final probe = await pumpGame(
        tester,
        _timeline(dm),
        dm: dm,
        next: airtimeRefusal,
      );
      await tester.tap(find.byKey(const ValueKey<String>('ttt_cell_8')));
      await tester.pump();
      expect(find.text('Your turn'), findsOneWidget);
      expect(find.text('Try again'), findsOneWidget);
      await tester.tap(find.text('Try again'));
      await tester.pump();
      expect(probe.calls, ['move:8', 'move:8']);
    });
  });

  group('finished games', () {
    testWidgets('a resigned game names who resigned; its X deletes it only '
        'after the user confirms', (tester) async {
      final dm = gameManager();
      addEntries(dm, [
        ..._tttYourTurn(),
        playEntry(action: SipPlayAction.resign, seq: 4, outbound: false),
      ]);
      var dismissed = 0;
      final probe = await pumpGame(
        tester,
        _timeline(dm, onDismiss: () => dismissed += 1),
        dm: dm,
      );
      expect(find.text('Sam resigned'), findsOneWidget);
      final delete = find.byTooltip(_l10n.handshakeGameDelete);

      // Cancel keeps the game.
      await tester.tap(delete);
      await _settleSheet(tester);
      expect(find.text(_l10n.handshakeDeleteGameTitle), findsOneWidget);
      expect(
        find.text(_l10n.handshakeDeleteMessageBody('Sam')),
        findsOneWidget,
      );
      await tester.tap(find.text(_l10n.sipDmConfirmCancel));
      await _settleSheet(tester);
      expect(dm.getHistory(gameSessionTag), isNotEmpty);
      expect(dismissed, 0);

      // Delete removes it from this phone and sends nothing.
      await tester.tap(delete);
      await _settleSheet(tester);
      await tester.tap(find.text(_l10n.handshakeDeleteAction));
      await _settleSheet(tester);
      expect(dm.getHistory(gameSessionTag), isEmpty);
      expect(dismissed, 1);
      expect(probe.calls, isEmpty, reason: 'Delete sends nothing');
    });

    testWidgets('a refused resignation retries only through the confirm '
        'sheet', (tester) async {
      final dm = gameManager();
      addEntries(dm, _tttYourTurn());
      final probe = await pumpGame(
        tester,
        _timeline(dm),
        dm: dm,
        next: airtimeRefusal,
      );
      await tester.tap(find.byTooltip('Resign'));
      await _settleSheet(tester);
      await tester.tap(find.text(_l10n.sipPlayResignConfirmAction));
      await _settleSheet(tester);
      expect(probe.calls, ['resign']);
      await tester.tap(find.text(_l10n.handshakeTryAgain));
      await _settleSheet(tester);
      // Try again asks again; nothing is sent until the user confirms.
      expect(find.text(_l10n.sipPlayResignConfirmTitle), findsOneWidget);
      expect(probe.calls, ['resign']);
      await tester.tap(find.text(_l10n.sipPlayResignConfirmCancel));
      await _settleSheet(tester);
      expect(probe.calls, ['resign']);
    });

    testWidgets('a refusal and its retry clear once the game moves on', (
      tester,
    ) async {
      final dm = gameManager();
      addEntries(dm, _tttYourTurn());
      await pumpGame(tester, _timeline(dm), dm: dm, next: airtimeRefusal);
      await tester.tap(find.byKey(const ValueKey<String>('ttt_cell_8')));
      await tester.pump();
      expect(find.text(_l10n.handshakeTryAgain), findsOneWidget);
      // Sam resigns before the user retries: the old retry would act on
      // a game that has ended.
      addEntries(dm, [
        playEntry(action: SipPlayAction.resign, seq: 4, outbound: false),
      ]);
      ProviderScope.containerOf(tester.element(find.byType(SipPlayBubble)))
          .read(sipDmEpochProvider.notifier)
          .bump();
      await tester.pump();
      expect(find.text('Sam resigned'), findsOneWidget);
      expect(find.text(_l10n.handshakeTryAgain), findsNothing);
    });

    testWidgets('Resign is at least 48dp', (tester) async {
      final dm = gameManager();
      addEntries(dm, _tttYourTurn());
      await pumpGame(tester, _timeline(dm), dm: dm);
      final resign = tester.getSize(find.byTooltip('Resign'));
      expect(resign.width, greaterThanOrEqualTo(kMinInteractiveDimension));
      expect(resign.height, greaterThanOrEqualTo(kMinInteractiveDimension));
    });
  });

  group('largest text size on a 375pt phone', () {
    final cases = <String, List<SipDmHistoryEntry> Function()>{
      'pending outgoing offer': () => [
        playEntry(action: SipPlayAction.offer, seq: 0, outbound: true),
      ],
      'incoming offer': () => [
        playEntry(action: SipPlayAction.offer, seq: 0, outbound: false),
      ],
      'Tic-Tac-Toe in play with summaries': _tttYourTurn,
      'Connect Four in play': () => [
        playEntry(
          action: SipPlayAction.offer,
          seq: 0,
          outbound: false,
          game: SipPlayGameType.connectFour,
        ),
        playEntry(
          action: SipPlayAction.accept,
          seq: 1,
          outbound: true,
          game: SipPlayGameType.connectFour,
        ),
        playEntry(
          action: SipPlayAction.move,
          seq: 2,
          outbound: false,
          game: SipPlayGameType.connectFour,
          gamePayload: [3, 0],
        ),
      ],
      'finished game': () => [
        ..._tttYourTurn(),
        playEntry(action: SipPlayAction.resign, seq: 4, outbound: true),
      ],
    };
    for (final entry in cases.entries) {
      testWidgets(entry.key, (tester) async {
        final dm = gameManager();
        addEntries(dm, entry.value());
        await pumpGame(
          tester,
          _timeline(dm),
          dm: dm,
          textScaler: largestTextScaler,
        );
        expect(tester.takeException(), isNull);
      });
    }
  });

  group('sound cues', () {
    late SipPlaySoundCueSink sink;
    setUp(() {
      sink = SipPlaySoundCueSink();
      SipPlaySoundService.overrideSinkForTest = sink;
    });
    tearDown(() => SipPlaySoundService.overrideSinkForTest = null);

    SipPlayInstanceState stateWith(SipPlayInstanceStatus status) =>
        TttInstanceState(
          gameTypeCode: SipPlayGameType.ticTacToe.code,
          instanceId: 7,
          status: status,
          lastAppliedSeq: 0,
          localMark: null,
          remoteMark: null,
          board: TttBoard.empty(),
          turn: null,
          winner: null,
        );

    test('the first sighting of a game records it silently', () {
      HandshakeGameCueTracker().observe(
        sessionTag: 1,
        state: stateWith(SipPlayInstanceStatus.active),
        sounds: SipPlaySoundService(),
      );
      expect(sink.recorded, isEmpty);
    });

    test('accepted and declined play once per transition', () {
      final tracker = HandshakeGameCueTracker();
      final sounds = SipPlaySoundService();
      for (final status in [
        SipPlayInstanceStatus.pendingOffer,
        SipPlayInstanceStatus.active,
        SipPlayInstanceStatus.active,
      ]) {
        tracker.observe(
          sessionTag: 1,
          state: stateWith(status),
          sounds: sounds,
        );
      }
      expect(sink.recorded, [SipPlaySoundCue.gameStart]);
    });
  });
}
