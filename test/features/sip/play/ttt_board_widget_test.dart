// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

/// Widget tests for [TttBoardWidget].
///
/// Pinned behaviour:
///   - 9 cells render with stable `ttt_cell_<i>` keys,
///   - tapping an empty cell when `enabled: true` invokes onCellTap
///     with the right cell index,
///   - tapping an occupied cell never invokes onCellTap,
///   - tapping any cell when `enabled: false` (peer's turn /
///     terminal / mid-game block) never invokes onCellTap,
///   - every cell is a labelled button ("Row 2, column 3, empty",
///     "Row 1, column 1, X, yours"), disabled when taken,
///   - the pending overlay reads "sending" and locks the board,
///   - reduced motion stops the pending pulse.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:socialmesh/features/sip/play/games/tictactoe/ttt_board_widget.dart';
import 'package:socialmesh/l10n/app_localizations.dart';
import 'package:socialmesh/services/protocol/sip/play/games/tictactoe/ttt_payload.dart';
import 'package:socialmesh/services/protocol/sip/play/games/tictactoe/ttt_rules.dart';

MaterialApp _wrap(Widget child) => MaterialApp(
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  home: Scaffold(body: SizedBox(width: 240, height: 240, child: child)),
);

Finder _cell(int index) => find.byKey(ValueKey<String>('ttt_cell_$index'));

void main() {
  group('TttBoardWidget', () {
    testWidgets('renders 9 cells with stable keys', (tester) async {
      await tester.pumpWidget(
        _wrap(
          TttBoardWidget(
            board: TttBoard.empty(),
            localMark: TttMark.x,
            peerName: 'Sam',
            enabled: true,
            onCellTap: (_) {},
          ),
        ),
      );
      for (var i = 0; i < 9; i += 1) {
        expect(_cell(i), findsOneWidget, reason: 'cell $i must exist');
      }
    });

    testWidgets('tap on empty cell when enabled fires onCellTap with index', (
      tester,
    ) async {
      var lastTapped = -1;
      await tester.pumpWidget(
        _wrap(
          TttBoardWidget(
            board: TttBoard.empty(),
            localMark: TttMark.x,
            peerName: 'Sam',
            enabled: true,
            onCellTap: (cell) => lastTapped = cell,
          ),
        ),
      );
      await tester.tap(_cell(2));
      // Bounded pump - the parent's pulse animation runs forever
      // by design (overlay breathing) so pumpAndSettle would deadlock.
      await tester.pump(const Duration(milliseconds: 50));
      expect(lastTapped, equals(2));
    });

    testWidgets('tap on occupied cell does NOT fire onCellTap', (tester) async {
      var taps = 0;
      final board = TttBoard.empty().apply(0, TttMark.x);
      await tester.pumpWidget(
        _wrap(
          TttBoardWidget(
            board: board,
            localMark: TttMark.x,
            peerName: 'Sam',
            enabled: true,
            onCellTap: (_) => taps += 1,
          ),
        ),
      );
      await tester.tap(_cell(0));
      // Bounded pump - the parent's pulse animation runs forever
      // by design (overlay breathing) so pumpAndSettle would deadlock.
      await tester.pump(const Duration(milliseconds: 50));
      expect(taps, equals(0));
    });

    testWidgets('tap on any cell when enabled=false does NOT fire onCellTap', (
      tester,
    ) async {
      var taps = 0;
      await tester.pumpWidget(
        _wrap(
          TttBoardWidget(
            board: TttBoard.empty(),
            localMark: TttMark.x,
            peerName: 'Sam',
            enabled: false,
            onCellTap: (_) => taps += 1,
          ),
        ),
      );
      for (var i = 0; i < 9; i += 1) {
        await tester.tap(_cell(i));
      }
      // Bounded pump - the parent's pulse animation runs forever
      // by design (overlay breathing) so pumpAndSettle would deadlock.
      await tester.pump(const Duration(milliseconds: 50));
      expect(taps, equals(0));
    });

    testWidgets('every cell is a labelled button naming row, column and '
        'owner', (tester) async {
      final board = TttBoard.empty().apply(0, TttMark.x).apply(4, TttMark.o);
      await tester.pumpWidget(
        _wrap(
          TttBoardWidget(
            board: board,
            localMark: TttMark.x,
            peerName: 'Sam',
            enabled: true,
            onCellTap: (_) {},
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 50));

      expect(
        find.bySemanticsLabel('Row 1, column 1, X, yours'),
        findsOneWidget,
      );
      expect(
        find.bySemanticsLabel("Row 2, column 2, O, Sam's"),
        findsOneWidget,
      );
      expect(find.bySemanticsLabel('Row 2, column 3, empty'), findsOneWidget);
      final empty = tester.getSemantics(
        find.bySemanticsLabel('Row 2, column 3, empty'),
      );
      expect(
        empty,
        matchesSemantics(
          label: 'Row 2, column 3, empty',
          isButton: true,
          hasEnabledState: true,
          isEnabled: true,
          hasTapAction: true,
        ),
      );
      final taken = tester.getSemantics(
        find.bySemanticsLabel('Row 1, column 1, X, yours'),
      );
      expect(
        taken,
        matchesSemantics(
          label: 'Row 1, column 1, X, yours',
          isButton: true,
          hasEnabledState: true,
        ),
        reason: 'an occupied cell is a disabled button with no tap action',
      );
    });

    testWidgets('pending move reads "sending", never as placed', (
      tester,
    ) async {
      await tester.pumpWidget(
        _wrap(
          TttBoardWidget(
            board: TttBoard.empty(),
            localMark: TttMark.x,
            peerName: 'Sam',
            enabled: false, // parent locks input while pending
            pendingMove: TttMove(cell: 4, mark: TttMark.x),
            onCellTap: (_) {},
          ),
        ),
      );
      await tester.pump();
      expect(
        find.bySemanticsLabel('Row 2, column 2, X, sending'),
        findsOneWidget,
      );
      expect(find.bySemanticsLabel('Row 2, column 2, X, yours'), findsNothing);
    });

    testWidgets('reduced motion: the pending ghost holds still', (
      tester,
    ) async {
      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(disableAnimations: true),
          child: _wrap(
            TttBoardWidget(
              board: TttBoard.empty(),
              localMark: TttMark.x,
              peerName: 'Sam',
              enabled: false,
              pendingMove: TttMove(cell: 4, mark: TttMark.x),
              onCellTap: (_) {},
            ),
          ),
        ),
      );
      // A repeating pulse would never settle; under reduced motion it
      // is stopped, so this returns.
      await tester.pumpAndSettle();
      expect(
        find.bySemanticsLabel('Row 2, column 2, X, sending'),
        findsOneWidget,
      );
    });

    testWidgets('tapping a cell while pendingMove is set does NOT fire '
        'onCellTap on that cell (interaction lock)', (tester) async {
      var taps = 0;
      await tester.pumpWidget(
        _wrap(
          TttBoardWidget(
            board: TttBoard.empty(),
            localMark: TttMark.x,
            peerName: 'Sam',
            enabled: false, // parent passes false while pending in-flight
            pendingMove: TttMove(cell: 4, mark: TttMark.x),
            onCellTap: (_) => taps += 1,
          ),
        ),
      );
      // Tap the pending cell.
      await tester.tap(_cell(4));
      // Tap a different empty cell.
      await tester.tap(_cell(0));
      // The pending overlay's pulse animation never finishes by
      // design - use bounded pumps instead of pumpAndSettle to
      // process the tap callbacks.
      await tester.pump(const Duration(milliseconds: 50));
      expect(
        taps,
        equals(0),
        reason:
            'while a pending overlay is active the parent passes '
            'enabled:false; no taps should propagate to onCellTap',
      );
    });
  });
}
