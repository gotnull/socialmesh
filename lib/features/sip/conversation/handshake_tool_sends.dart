// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

// Tool sends that are with the router, per conversation. A tool sheet is
// disposed whenever it closes, so it cannot hold this itself: a sheet
// reopened while its earlier send is still under way reads the send from
// here, shows it as sending and cannot send the same draft again.

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'handshake_tool_tray.dart';

/// Session tag and tool of each send under way.
class HandshakeToolSends extends Notifier<Set<(int, HandshakeTool)>> {
  @override
  Set<(int, HandshakeTool)> build() => const {};

  /// Records a send of [tool] in [sessionTag]. False when one is already
  /// under way, in which case nothing may be sent.
  bool begin(int sessionTag, HandshakeTool tool) {
    final key = (sessionTag, tool);
    if (state.contains(key)) return false;
    state = {...state, key};
    return true;
  }

  /// The router answered the send of [tool] in [sessionTag].
  void end(int sessionTag, HandshakeTool tool) {
    state = {...state}..remove((sessionTag, tool));
  }
}

final handshakeToolSendsProvider =
    NotifierProvider<HandshakeToolSends, Set<(int, HandshakeTool)>>(
      HandshakeToolSends.new,
    );
