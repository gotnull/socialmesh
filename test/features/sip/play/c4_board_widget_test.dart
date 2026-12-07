// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

// Connect Four board: full-height column buttons with spoken labels that
// name free spaces and whose discs are in the column, disabled when full
// or not the user's turn, and no endless animation under reduced motion.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:socialmesh/features/sip/play/games/connectfour/c4_board_widget.dart';
import 'package:socialmesh/l10n/app_localizations.dart';
import 'package:socialmesh/services/protocol/sip/play/games/connectfour/c4_payload.dart';
import 'package:socialmesh/services/protocol/sip/play/games/connectfour/c4_rules.dart';

Widget _wrap(Widget child, {bool reduceMotion = false}) => MediaQuery(
  data: MediaQueryData(disableAnimations: reduceMotion),
  child: MaterialApp(
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: Scaffold(body: SizedBox(width: 350, child: child)),
  ),
);

Finder _column(int index) => find.byKey(ValueKey<String>('c4_col_$index'));

void main() {
  testWidgets('each column is a button naming its free spaces', (tester) async {
    await tester.pumpWidget(
      _wrap(
        C4BoardWidget(
          board: C4Board.empty(),
          localDisc: C4Disc.red,
          peerName: 'Sam',
          enabled: true,
          onColumnTap: (_) {},
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 50));
    expect(
      tester.getSemantics(find.bySemanticsLabel('Column 4, 6 spaces free')),
      matchesSemantics(
        label: 'Column 4, 6 spaces free',
        isButton: true,
        hasEnabledState: true,
        isEnabled: true,
        hasTapAction: true,
      ),
    );
  });

  testWidgets('the label says whose discs are in the column, bottom first', (
    tester,
  ) async {
    final board = C4Board.empty().apply(3, C4Disc.red).apply(3, C4Disc.yellow);
    await tester.pumpWidget(
      _wrap(
        C4BoardWidget(
          board: board,
          localDisc: C4Disc.red,
          peerName: 'Sam',
          enabled: true,
          onColumnTap: (_) {},
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));
    expect(
      find.bySemanticsLabel(
        "Column 4, 4 spaces free. From the bottom: yours, Sam's",
      ),
      findsOneWidget,
    );
  });

  testWidgets('a full column is a disabled button and ignores taps', (
    tester,
  ) async {
    var board = C4Board.empty();
    for (var i = 0; i < C4Board.rows; i += 1) {
      board = board.apply(0, i.isEven ? C4Disc.red : C4Disc.yellow);
    }
    var taps = 0;
    await tester.pumpWidget(
      _wrap(
        C4BoardWidget(
          board: board,
          localDisc: C4Disc.red,
          peerName: 'Sam',
          enabled: true,
          onColumnTap: (_) => taps += 1,
        ),
        reduceMotion: true,
      ),
    );
    await tester.pumpAndSettle();
    expect(
      tester.getSemantics(find.bySemanticsLabel(RegExp(r'^Column 1, full'))),
      matchesSemantics(isButton: true, hasEnabledState: true),
    );
    await tester.tap(_column(0));
    await tester.pumpAndSettle();
    expect(taps, 0);
  });

  testWidgets('a tap on an open column reports it while enabled only', (
    tester,
  ) async {
    final tapped = <int>[];
    Widget board(bool enabled) => _wrap(
      C4BoardWidget(
        board: C4Board.empty(),
        localDisc: C4Disc.red,
        peerName: 'Sam',
        enabled: enabled,
        onColumnTap: tapped.add,
      ),
      reduceMotion: true,
    );
    await tester.pumpWidget(board(false));
    await tester.tap(_column(2));
    await tester.pumpAndSettle();
    expect(tapped, isEmpty);

    await tester.pumpWidget(board(true));
    await tester.tap(_column(2));
    await tester.pumpAndSettle();
    expect(tapped, [2]);
  });

  testWidgets('reduced motion: a pending disc settles instead of pulsing', (
    tester,
  ) async {
    await tester.pumpWidget(
      _wrap(
        C4BoardWidget(
          board: C4Board.empty(),
          localDisc: C4Disc.red,
          peerName: 'Sam',
          enabled: false,
          pendingMove: C4Move(column: 1, disc: C4Disc.red),
          onColumnTap: (_) {},
        ),
        reduceMotion: true,
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.bySemanticsLabel(
        'Column 2, 5 spaces free. From the bottom: yours, sending',
      ),
      findsOneWidget,
    );
  });
}
