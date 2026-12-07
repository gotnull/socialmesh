// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

// The one place conversation widgets reach the DM router and manager.
// Widgets never build frames or call the protocol service: they call
// these actions and render the result.
//
// Sends go through `sipDmRouterProvider`, which picks one transport and
// returns a refusal before anything is sent. Deleting removes entries
// from this phone only and sends nothing. Ending is the one action that
// still hands a frame built by the manager to the protocol service,
// because the router has no close API yet.

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/logging.dart';
import '../../../providers/app_providers.dart';
import '../../../providers/sip_dm_secure_router.dart';
import '../../../providers/sip_providers.dart';
import '../../../services/protocol/sip/sip_dm.dart';
import '../widgets/handshake_send_feedback.dart';

/// Conversation actions for the Handshake conversation screen.
class HandshakeConversationActions {
  HandshakeConversationActions(this._ref);

  final Ref _ref;

  /// Sends [text] (already carrying any reply quote). Returns null when
  /// the router took it, or the reason it was refused before sending.
  /// Taking it means only that it was handed on; nothing here claims the
  /// other person received it.
  Future<HandshakeNotSentReason?> sendText({
    required int sessionTag,
    required String text,
  }) async {
    if (!_ref.read(isLinkConnectedProvider)) {
      return HandshakeNotSentReason.notConnected;
    }
    final outcome = await _ref
        .read(sipDmRouterProvider)
        .sendText(sessionTag: sessionTag, text: text);
    if (outcome.isOk) return null;
    AppLogging.sip(
      'HANDSHAKE_UI: text not sent tag=0x${sessionTag.toRadixString(16)} '
      'error=${outcome.error?.name}',
    );
    return handshakeNotSentReasonFor(outcome.error);
  }

  /// Sends a reaction. A reaction replaces the previous one on the other
  /// phone; there is no way to send a removal yet.
  Future<HandshakeNotSentReason?> react({
    required int sessionTag,
    required SipDmHistoryEntry entry,
    required int emojiIndex,
  }) async {
    if (!_ref.read(isLinkConnectedProvider)) {
      return HandshakeNotSentReason.notConnected;
    }
    final outcome = await _ref
        .read(sipDmRouterProvider)
        .sendReaction(
          sessionTag: sessionTag,
          emojiIndex: emojiIndex,
          targetEntry: entry,
        );
    if (outcome.isOk) return null;
    return handshakeNotSentReasonFor(outcome.error);
  }

  /// Removes one message from this phone. Sends nothing.
  bool deleteMessageForMe(int sessionTag, SipDmHistoryEntry entry) {
    final dm = _ref.read(sipDmManagerProvider);
    if (dm == null) return false;
    final removed = dm.removeMessage(sessionTag, entry);
    AppLogging.sip(
      'HANDSHAKE_UI: message deleted on this phone only '
      'tag=0x${sessionTag.toRadixString(16)} removed=$removed',
    );
    return removed;
  }

  /// Removes every message of the conversation from this phone. The
  /// conversation itself stays open: deleting never ends it. Sends
  /// nothing.
  int deleteConversationForMe(int sessionTag) {
    final dm = _ref.read(sipDmManagerProvider);
    final history = dm?.getHistory(sessionTag);
    if (dm == null || history == null) return 0;
    var removed = 0;
    for (final entry in history) {
      if (dm.removeMessage(sessionTag, entry)) removed++;
    }
    AppLogging.sip(
      'HANDSHAKE_UI: conversation cleared on this phone only '
      'tag=0x${sessionTag.toRadixString(16)} removed=$removed',
    );
    return removed;
  }

  /// Ends the conversation. It ends here at once; the other phone learns
  /// of it only if the close message reaches it. Deleting history is a
  /// separate action.
  void endConversation(int sessionTag) {
    final dm = _ref.read(sipDmManagerProvider);
    if (dm == null) return;
    final encoded = dm.closeSession(sessionTag);
    if (encoded != null) {
      _ref.read(protocolServiceProvider).sendSipPacket(encoded);
    }
    AppLogging.sip(
      'HANDSHAKE_UI: conversation ended tag=0x${sessionTag.toRadixString(16)} '
      'closeQueued=${encoded != null}',
    );
  }
}

final handshakeConversationActionsProvider =
    Provider<HandshakeConversationActions>(HandshakeConversationActions.new);
