// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

// One row per conversation: name, last message, when it was sent, when
// the person was last heard, and when the chat ends, all in words. There
// is no "Connected" badge: a conversation says nothing about whether the
// person is in range now.

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/logging.dart';
import '../../../l10n/app_localizations.dart';
import '../../../providers/sip_providers.dart';
import '../../../services/haptic_service.dart';
import '../../../services/protocol/sip/sip_dm.dart';
import '../../../services/protocol/sip/signal/sip_signal_constants.dart';
import '../sip_dm_screen.dart';
import 'handshake_person_tile.dart';
import 'handshake_status_text.dart';

/// Conversation row. Tapping opens the conversation.
class HandshakeConversationTile extends ConsumerWidget {
  const HandshakeConversationTile({
    super.key,
    required this.session,
    this.lastSeenMs,
  });

  final SipDmSession session;

  /// When the person was last heard, or null when unknown.
  final int? lastSeenMs;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    ref.watch(sipDmEpochProvider);
    final dm = ref.watch(sipDmManagerProvider);
    final history = dm?.getHistory(session.sessionTag) ?? const [];
    final last = history.isNotEmpty ? history.last : null;
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final remaining = Duration(
      milliseconds: session.createdAtMs + session.ttlS * 1000 - nowMs,
    );
    final locale = Localizations.localeOf(context).toString();

    return HandshakePersonTile(
      nodeId: session.peerNodeId,
      lastSeenMs: lastSeenMs,
      statusLines: [
        if (last != null) _preview(l10n, last),
        if (last != null) _timestamp(last.timestampMs, locale),
        if (remaining > Duration.zero) handshakeChatEndsLabel(l10n, remaining),
      ],
      onTap: () {
        AppLogging.sip(
          'HANDSHAKE_UI: opening conversation ${session.sessionTag}',
        );
        ref.read(hapticServiceProvider).trigger(HapticType.light);
        Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => SipDmScreen(sessionTag: session.sessionTag),
          ),
        );
      },
    );
  }

  static String _timestamp(int ms, String locale) {
    final sent = DateTime.fromMillisecondsSinceEpoch(ms);
    final now = DateTime.now();
    final sameDay =
        sent.year == now.year && sent.month == now.month && sent.day == now.day;
    return sameDay
        ? DateFormat.jm(locale).format(sent)
        : DateFormat.MMMd(locale).format(sent);
  }

  // Non-text entries carry no plaintext, so they get a label per content
  // type. The signal kind is read from offset 1 of the envelope rather than
  // running the codec, which keeps a truncated payload safe.
  static String _preview(AppLocalizations l10n, SipDmHistoryEntry entry) {
    switch (entry.contentType) {
      case SipDmContentType.text:
        return entry.text;
      case SipDmContentType.ink:
        return l10n.sipDmInkReplyPlaceholder;
      case SipDmContentType.signal:
        final payload = entry.payload;
        if (payload != null && payload.length > 1) {
          final kind = SipSignalKind.fromCode(payload[1]);
          if (kind == SipSignalKind.phrase) {
            return l10n.sipDmConversationPreviewPhrase;
          }
          if (kind == SipSignalKind.morse) {
            return l10n.sipDmConversationPreviewMorse;
          }
        }
        return l10n.sipDmSignalReplyPlaceholder;
      case SipDmContentType.play:
        return l10n.sipDmConversationPreviewGame;
    }
  }
}
