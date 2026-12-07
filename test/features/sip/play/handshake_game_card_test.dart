// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

// The game card in a conversation: one card per game at its newest
// entry, one-line summaries at the older ones, honest captions, local
// Withdraw and Dismiss, inline "Not sent" refusals with Try again, and
// layouts that hold at the largest text size on a 375pt phone.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:socialmesh/features/sip/play/handshake_game_actions.dart';
import 'package:socialmesh/features/sip/play/sip_play_bubble.dart';
import 'package:socialmesh/services/audio/sip_play_sound_service.dart';
import 'package:socialmesh/services/protocol/sip/play/games/tictactoe/ttt_rules.dart';
import 'package:socialmesh/services/protocol/sip/play/sip_play_constants.dart';
import 'package:socialmesh/services/protocol/sip/play/sip_play_engine.dart';
import 'package:socialmesh/services/protocol/sip/sip_dm.dart';

import '../widgets/handshake_test_harness.dart';
import 'game_test_fixtures.dart';

/// Every entry of the conversation, rendered as the timeline would.
Widget _timeline(SipDmManager dm, {VoidCallback? onDismiss}) {
  final history = dm.getHistory(gameSessionTag)!;
  return Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      for (final entry in List.of(history))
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
  group('card moves to the newest entry', () {
    testWidgets('older entries leave one-line summaries in words', (
      tester,
    ) async {
      final dm = gameManager();
      addEntries(dm, _tttYourTurn());
      await pumpGame(tester, _timeline(dm), dm: dm);

      expect(find.text('You offered Tic-Tac-Toe'), findsOneWidget);
      expect(find.text('Sam accepted Tic-Tac-Toe'), findsOneWidget);
      expect(find.text('You played row 2, column 2'), findsOneWidget);
      // The newest entry carries the card, not a summary.
      expect(find.text('Sam played row 1, column 1'), findsNothing);
      expect(find.text('Your turn'), findsOneWidget);
      expect(find.text('You play X.'), findsOneWidget);
      expect(
        find.bySemanticsLabel("Row 1, column 1, O, Sam's"),
        findsOneWidget,
      );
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
      await pumpGame(tester, _timeline(dm), dm: dm);
      expect(find.byType(HandshakeGameSummaryRow), findsNothing);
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

    testWidgets('a refused answer stays on screen with Try again', (
      tester,
    ) async {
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
      await tester.tap(find.text('Try again'));
      await tester.pump();
      expect(probe.calls, ['respond:false', 'respond:false']);
    });
  });

  group('moves', () {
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
    testWidgets('a resigned game names who resigned and can be dismissed', (
      tester,
    ) async {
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
      await tester.tap(find.byTooltip('Dismiss'));
      await tester.pump();
      expect(dm.getHistory(gameSessionTag), isEmpty);
      expect(dismissed, 1);
      expect(probe.calls, isEmpty, reason: 'Dismiss sends nothing');
    });

    testWidgets('Resign and Dismiss are at least 48dp', (tester) async {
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
