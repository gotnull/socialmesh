// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

// Game panel of the tool tray: choosing a game never sends it; the user
// confirms "Offer Sam a game of ..." and taps Send offer. Games under way
// are listed with Show game. Refusals stay on screen with Try again.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:socialmesh/features/sip/play/handshake_game_panel.dart';
import 'package:socialmesh/services/protocol/sip/play/sip_play_constants.dart';
import 'package:socialmesh/services/protocol/sip/sip_dm.dart';

import '../widgets/handshake_test_harness.dart';
import 'game_test_fixtures.dart';

Widget _panel({ValueChanged<int>? onJump, VoidCallback? onSent}) =>
    HandshakeGamePanel(
      sessionTag: gameSessionTag,
      peerNodeId: gamePeerId,
      onJumpToGame: onJump ?? (_) {},
      onOfferSent: onSent ?? () {},
    );

void main() {
  testWidgets('choosing a game asks for confirmation and sends nothing', (
    tester,
  ) async {
    final dm = gameManager();
    final probe = await pumpGame(tester, _panel(), dm: dm);
    expect(find.text('Choose a game'), findsOneWidget);
    expect(find.text('Send offer'), findsNothing);

    await tester.tap(find.text('Connect Four'));
    await tester.pump();
    expect(find.text('Offer Sam a game of Connect Four'), findsOneWidget);
    expect(find.text('Send offer'), findsOneWidget);
    expect(probe.calls, isEmpty, reason: 'selection never sends');
    expect(
      tester.getSemantics(find.text('Connect Four')),
      matchesSemantics(
        label: 'Connect Four\nDrop discs into columns. Four in a row wins.',
        isButton: true,
        hasSelectedState: true,
        isSelected: true,
        isInMutuallyExclusiveGroup: true,
        hasEnabledState: true,
        isEnabled: true,
        hasTapAction: true,
        isFocusable: true,
        hasFocusAction: true,
      ),
    );
  });

  testWidgets('Send offer sends the chosen game once', (tester) async {
    final dm = gameManager();
    var sent = 0;
    final probe = await pumpGame(
      tester,
      _panel(onSent: () => sent += 1),
      dm: dm,
    );
    await tester.tap(find.text('Tic-Tac-Toe'));
    await tester.pump();
    await tester.tap(find.text('Send offer'));
    await tester.pump();
    expect(probe.calls, ['offer:ticTacToe']);
    expect(sent, 1);
  });

  testWidgets('a refused offer shows Not sent with Try again', (tester) async {
    final dm = gameManager();
    final probe = await pumpGame(
      tester,
      _panel(),
      dm: dm,
      next: airtimeRefusal,
    );
    await tester.tap(find.text('Tic-Tac-Toe'));
    await tester.pump();
    await tester.tap(find.text('Send offer'));
    await tester.pump();
    expect(find.textContaining('Not sent:'), findsOneWidget);
    await tester.tap(find.text('Try again'));
    await tester.pump();
    expect(probe.calls, ['offer:ticTacToe', 'offer:ticTacToe']);
  });

  testWidgets('a game under way is listed with Show game, and its kind '
      'cannot be offered twice', (tester) async {
    final dm = gameManager();
    addEntries(dm, [
      playEntry(action: SipPlayAction.offer, seq: 0, outbound: true),
    ]);
    final jumps = <int>[];
    await pumpGame(tester, _panel(onJump: jumps.add), dm: dm);
    expect(find.text('Waiting for Sam to accept'), findsOneWidget);
    // Only Connect Four is left to choose.
    expect(find.text('Three in a row on a three by three grid.'), findsNothing);
    expect(
      find.text('Drop discs into columns. Four in a row wins.'),
      findsOneWidget,
    );
    await tester.tap(find.text('Show game'));
    await tester.pump();
    expect(jumps, [gameInstanceId]);
  });

  testWidgets('with two games under way, each Show game names its game '
      'and shows that game, not the newest', (tester) async {
    final handle = tester.ensureSemantics();
    final dm = gameManager();
    addEntries(dm, [
      playEntry(action: SipPlayAction.offer, seq: 0, outbound: true),
      playEntry(
        action: SipPlayAction.offer,
        seq: 0,
        outbound: false,
        instanceId: gameInstanceId + 1,
        game: SipPlayGameType.connectFour,
      ),
    ]);
    final jumps = <int>[];
    await pumpGame(tester, _panel(onJump: jumps.add), dm: dm);
    final ttt = find.bySemanticsLabel('Show game: Tic-Tac-Toe');
    final c4 = find.bySemanticsLabel('Show game: Connect Four');
    expect(ttt, findsOneWidget);
    expect(c4, findsOneWidget);
    await tester.tap(ttt);
    await tester.pump();
    expect(jumps, [gameInstanceId]);
    handle.dispose();
  });

  testWidgets('an incoming offer is listed by the name of who sent it', (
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
    await pumpGame(tester, _panel(), dm: dm);
    expect(find.text('Sam offered Connect Four'), findsOneWidget);
  });

  group('largest text size on a 375pt phone', () {
    testWidgets('chooser with a confirmation', (tester) async {
      final dm = gameManager();
      await pumpGame(tester, _panel(), dm: dm, textScaler: largestTextScaler);
      await tester.tap(find.text('Connect Four'));
      await tester.pump();
      expect(tester.takeException(), isNull);
    });

    testWidgets('a game under way', (tester) async {
      final dm = gameManager();
      addEntries(dm, <SipDmHistoryEntry>[
        playEntry(action: SipPlayAction.offer, seq: 0, outbound: true),
        playEntry(action: SipPlayAction.accept, seq: 1, outbound: false),
      ]);
      await pumpGame(tester, _panel(), dm: dm, textScaler: largestTextScaler);
      expect(find.text('Tic-Tac-Toe in progress'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
