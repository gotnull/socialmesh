// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

// One row per conversation, at most three lines: name with the time of
// the newest message, the message itself (yours start "You:"), then when
// the chat ends if that is within the hour, otherwise when the person was
// last heard. There is no "Connected" badge: a conversation says nothing
// about whether the person is in range now.

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/logging.dart';
import '../../../core/navigation.dart';
import '../../../core/routing/notification_routes.dart';
import '../../../l10n/app_localizations.dart';
import '../../../providers/sip_providers.dart';
import '../../../services/haptic_service.dart';
import '../../../services/protocol/sip/sip_dm.dart';
import '../../../services/protocol/sip/signal/sip_signal_constants.dart';
import '../providers/handshake_people_providers.dart';
import '../sip_dm_screen.dart';
import 'handshake_person_tile.dart';
import 'handshake_status_text.dart';

/// Conversation row. Tapping opens the conversation.
class HandshakeConversationTile extends ConsumerWidget {
  const HandshakeConversationTile({super.key, required this.session});

  final SipDmSession session;

  /// A chat closer to its end than this shows when it ends instead of when
  /// the person was last heard.
  static const Duration _showEndWithin = Duration(hours: 1);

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
    final endingSoon = remaining > Duration.zero && remaining < _showEndWithin;
    final readUpTo = ref.watch(
      handshakeConversationReadMarksProvider.select(
        (marks) => marks[session.sessionTag],
      ),
    );

    return HandshakePersonTile(
      nodeId: session.peerNodeId,
      timeLabel: last == null
          ? null
          : handshakeMessageTimeLabel(context, last.timestampMs),
      preview: last == null ? null : _preview(l10n, last),
      unread: handshakeConversationHasUnread(history, readUpTo),
      statusLines: [if (endingSoon) handshakeChatEndsLabel(l10n, remaining)],
      showLastHeard: !endingSoon,
      tapHint: l10n.handshakeOpenConversationHint,
      onTap: () {
        AppLogging.sip(
          'HANDSHAKE_UI: opening conversation ${session.sessionTag}',
        );
        ref.read(hapticServiceProvider).trigger(HapticType.light);
        pushRouteUnlessOnTop(
          Navigator.of(context),
          routeName: sipDmRouteName(session.sessionTag),
          builder: (_) => SipDmScreen(sessionTag: session.sessionTag),
        );
      },
    );
  }

  static String _preview(AppLocalizations l10n, SipDmHistoryEntry entry) {
    final content = _content(l10n, entry);
    return entry.direction == SipDmDirection.outbound
        ? l10n.handshakeMessagePreviewYou(content)
        : content;
  }

  // Non-text entries carry no plaintext, so they get a label per content
  // type. The signal kind is read from offset 1 of the envelope rather than
  // running the codec, which keeps a truncated payload safe.
  static String _content(AppLocalizations l10n, SipDmHistoryEntry entry) {
    switch (entry.contentType) {
      case SipDmContentType.text:
        return entry.text;
      case SipDmContentType.ink:
        return l10n.handshakeSketchContent;
      case SipDmContentType.signal:
        final payload = entry.payload;
        if (payload != null && payload.length > 1) {
          final kind = SipSignalKind.fromCode(payload[1]);
          if (kind == SipSignalKind.phrase) {
            return l10n.handshakeToolTune;
          }
          if (kind == SipSignalKind.morse) {
            return l10n.handshakeContentMorse;
          }
        }
        return l10n.handshakeContentMorseOrTune;
      case SipDmContentType.play:
        return l10n.handshakeContentGame;
    }
  }
}
