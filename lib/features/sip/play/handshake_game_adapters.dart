// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

// Everything that differs between games, behind one small adapter per
// game, so the game card has a single board section for every game. The
// helpers below name games and describe entries in words for the screen
// reader announcement of each new entry.

import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../../l10n/app_localizations.dart';
import '../../../services/protocol/sip/play/games/connectfour/c4_codec.dart';
import '../../../services/protocol/sip/play/games/connectfour/c4_payload.dart';
import '../../../services/protocol/sip/play/games/tictactoe/ttt_codec.dart';
import '../../../services/protocol/sip/play/games/tictactoe/ttt_payload.dart';
import '../../../services/protocol/sip/play/sip_play_constants.dart';
import '../../../services/protocol/sip/play/sip_play_engine.dart';
import '../../../services/protocol/sip/play/sip_play_payload.dart';
import 'games/connectfour/c4_board_widget.dart';
import 'games/tictactoe/ttt_board_widget.dart';

/// Localised name of the game behind [gameTypeCode].
String handshakeGameName(AppLocalizations l10n, int gameTypeCode) {
  return switch (SipPlayGameType.fromCode(gameTypeCode)) {
    SipPlayGameType.connectFour => l10n.sipPlayGameConnectFour,
    SipPlayGameType.ticTacToe || null => l10n.sipPlayGameTicTacToe,
  };
}

/// Icon for the game behind [gameTypeCode]. Decorative: the name always
/// sits beside it.
IconData handshakeGameIcon(int gameTypeCode) {
  return switch (SipPlayGameType.fromCode(gameTypeCode)) {
    SipPlayGameType.connectFour => Icons.view_column_outlined,
    SipPlayGameType.ticTacToe || null => Icons.grid_3x3,
  };
}

/// One-line description of a single game entry, in words, or null for an
/// entry that leaves no summary.
String? handshakeGameEntrySummary(
  AppLocalizations l10n, {
  required SipPlayEnvelope envelope,
  required bool outbound,
  required String peerName,
}) {
  final game = handshakeGameName(l10n, envelope.gameTypeCode);
  switch (envelope.action) {
    case SipPlayAction.offer:
      return outbound
          ? l10n.handshakeGameSummaryYouOffered(game)
          : l10n.handshakeGameSummaryTheyOffered(peerName, game);
    case SipPlayAction.accept:
      return outbound
          ? l10n.handshakeGameSummaryYouAccepted(game)
          : l10n.handshakeGameSummaryTheyAccepted(peerName, game);
    case SipPlayAction.decline:
      return outbound
          ? l10n.handshakeGameSummaryYouDeclined(game)
          : l10n.handshakeGameSummaryTheyDeclined(peerName, game);
    case SipPlayAction.resign:
      return outbound
          ? l10n.handshakeGameSummaryYouResigned(game)
          : l10n.handshakeGameSummaryTheyResigned(peerName, game);
    case SipPlayAction.move:
      return _moveSummary(l10n, envelope, outbound, peerName);
    case SipPlayAction.sync:
      return null;
  }
}

String? _moveSummary(
  AppLocalizations l10n,
  SipPlayEnvelope envelope,
  bool outbound,
  String peerName,
) {
  final payload = envelope.gamePayload;
  switch (SipPlayGameType.fromCode(envelope.gameTypeCode)) {
    case SipPlayGameType.ticTacToe:
      final move = TttCodec.decodeMove(payload);
      if (move == null) return null;
      final row = move.cell ~/ 3 + 1;
      final column = move.cell % 3 + 1;
      return outbound
          ? l10n.handshakeGameSummaryYouPlayedCell(row, column)
          : l10n.handshakeGameSummaryTheyPlayedCell(peerName, row, column);
    case SipPlayGameType.connectFour:
      final move = C4Codec.decodeMove(payload);
      if (move == null) return null;
      return outbound
          ? l10n.handshakeGameSummaryYouPlayedColumn(move.column + 1)
          : l10n.handshakeGameSummaryTheyPlayedColumn(
              peerName,
              move.column + 1,
            );
    case null:
      return null;
  }
}

/// The game-specific half of a game card: who won, how a tap becomes a
/// move, how a move is encoded, and the board itself.
abstract class HandshakeGameAdapter<
  S extends SipPlayInstanceState,
  M extends Object
> {
  const HandshakeGameAdapter();

  bool localWon(S state);

  bool remoteWon(S state);

  /// The move for a tap on [target] (a cell or a column), or null when
  /// the tap is not a legal move for the local player.
  M? moveAt(S state, int target);

  /// Codec bytes for [move], or null when it cannot be encoded.
  Uint8List? encode(M move);

  /// The cell or column a move's [gamePayload] played, or null when it
  /// cannot be decoded. Marks the latest move on the board.
  int? targetOf(Uint8List gamePayload);

  /// Short line naming the local player's side, or null before the game
  /// has started.
  String? legend(AppLocalizations l10n, S state, String peerName);

  Widget board({
    required S state,
    required String peerName,
    required bool enabled,
    required M? pending,
    required int? lastMove,
    required ValueChanged<int> onTarget,
  });
}

class TttGameAdapter extends HandshakeGameAdapter<TttInstanceState, TttMove> {
  const TttGameAdapter();

  @override
  bool localWon(TttInstanceState state) =>
      state.status == SipPlayInstanceStatus.won &&
      state.winner == state.localMark;

  @override
  bool remoteWon(TttInstanceState state) =>
      state.status == SipPlayInstanceStatus.won &&
      state.winner == state.remoteMark;

  @override
  TttMove? moveAt(TttInstanceState state, int target) {
    final mark = state.localMark;
    if (mark == null || !state.board.isLegalMove(target)) return null;
    return TttMove(cell: target, mark: mark);
  }

  @override
  Uint8List? encode(TttMove move) => TttCodec.encodeMove(move);

  @override
  int? targetOf(Uint8List gamePayload) =>
      TttCodec.decodeMove(gamePayload)?.cell;

  @override
  String? legend(
    AppLocalizations l10n,
    TttInstanceState state,
    String peerName,
  ) {
    final mark = state.localMark;
    return mark == null
        ? null
        : l10n.handshakeGameTttLegend(tttMarkSymbol(mark));
  }

  @override
  Widget board({
    required TttInstanceState state,
    required String peerName,
    required bool enabled,
    required TttMove? pending,
    required int? lastMove,
    required ValueChanged<int> onTarget,
  }) {
    return TttBoardWidget(
      board: state.board,
      localMark: state.localMark,
      peerName: peerName,
      enabled: enabled,
      pendingMove: pending,
      lastMoveCell: lastMove,
      onCellTap: onTarget,
    );
  }
}

class C4GameAdapter extends HandshakeGameAdapter<C4InstanceState, C4Move> {
  const C4GameAdapter();

  @override
  bool localWon(C4InstanceState state) =>
      state.status == SipPlayInstanceStatus.won &&
      state.winner == state.localDisc;

  @override
  bool remoteWon(C4InstanceState state) =>
      state.status == SipPlayInstanceStatus.won &&
      state.winner == state.remoteDisc;

  @override
  C4Move? moveAt(C4InstanceState state, int target) {
    final disc = state.localDisc;
    if (disc == null || !state.board.isLegalMove(target)) return null;
    return C4Move(column: target, disc: disc);
  }

  @override
  Uint8List? encode(C4Move move) => C4Codec.encodeMove(move);

  @override
  int? targetOf(Uint8List gamePayload) =>
      C4Codec.decodeMove(gamePayload)?.column;

  @override
  String? legend(
    AppLocalizations l10n,
    C4InstanceState state,
    String peerName,
  ) {
    return state.localDisc == null
        ? null
        : l10n.handshakeGameC4Legend(peerName);
  }

  @override
  Widget board({
    required C4InstanceState state,
    required String peerName,
    required bool enabled,
    required C4Move? pending,
    required int? lastMove,
    required ValueChanged<int> onTarget,
  }) {
    return C4BoardWidget(
      board: state.board,
      localDisc: state.localDisc,
      peerName: peerName,
      enabled: enabled,
      pendingMove: pending,
      lastMoveColumn: lastMove,
      onColumnTap: onTarget,
    );
  }
}
