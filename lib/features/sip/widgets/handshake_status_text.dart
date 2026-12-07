// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

// Words for Handshake states. Every state is a short text label in full
// words (screen readers read abbreviations letter by letter); icons and
// colour never carry a state on their own.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../l10n/app_localizations.dart';
import '../providers/handshake_people_providers.dart';

/// Past this, a person is "Not heard recently" rather than given a time.
const Duration kHandshakeNotHeardRecentlyAfter = Duration(hours: 2);

/// Label for [view]'s relationship, or null when there is nothing to say.
String? handshakeRelationshipLabel(
  AppLocalizations l10n,
  HandshakeRelationshipView view,
) {
  return switch (view.relationship) {
    HandshakeRelationship.none => null,
    HandshakeRelationship.conversation => null,
    HandshakeRelationship.requestSent =>
      view.waitingForAirtime
          ? l10n.handshakeStateWaitingForAirtime
          : l10n.handshakeStateWaiting,
    HandshakeRelationship.connecting => l10n.handshakeStateConnecting,
    HandshakeRelationship.requestReceived => l10n.sipHandshakePendingLabel,
    HandshakeRelationship.requestExpired => l10n.handshakeStateRequestExpired,
    HandshakeRelationship.noAnswer => l10n.handshakeStateNoAnswer,
    HandshakeRelationship.declined => l10n.handshakeStateDeclined,
    HandshakeRelationship.declinedByYou => l10n.handshakeStateDeclinedByYou,
    HandshakeRelationship.withdrawn => l10n.handshakeStateWithdrawn,
    HandshakeRelationship.couldNotReach => l10n.handshakeStateCouldNotReach,
    HandshakeRelationship.didNotFinish => l10n.handshakeStateDidNotFinish,
    HandshakeRelationship.blocked => l10n.handshakeStateBlocked,
  };
}

/// "4 minutes left" / "Less than a minute left", or null when [timeLeft]
/// is unknown. Whole minutes rounded down, so it never promises time that
/// may not exist, and the line does not tick every second.
String? handshakeTimeLeftLabel(AppLocalizations l10n, Duration? timeLeft) {
  if (timeLeft == null) return null;
  if (timeLeft.inMinutes >= 1) {
    return l10n.handshakeTimeLeftMinutes(timeLeft.inMinutes);
  }
  return l10n.handshakeTimeLeftUnderAMinute;
}

/// Timing line for a request row: the time left while the sender is
/// waiting, then "Asked 3 minutes ago. They may have stopped waiting."
/// once their window has passed. Null when there is nothing to say.
String? handshakeRequestTimingLabel(
  AppLocalizations l10n,
  HandshakeRelationshipView view,
) {
  final askedAgo = view.askedAgo;
  if (askedAgo != null) {
    final minutes = askedAgo.inMinutes < 1 ? 1 : askedAgo.inMinutes;
    return l10n.handshakeRequestMayHaveStoppedWaiting(minutes);
  }
  return handshakeTimeLeftLabel(l10n, view.timeLeft);
}

/// "You can ask again in 2 minutes" / "... in less than a minute". Whole
/// minutes rounded up, so the wait is never understated.
String handshakeCooldownLabel(AppLocalizations l10n, Duration cooldown) {
  if (cooldown.inSeconds > Duration.secondsPerMinute) {
    return l10n.handshakeCooldownWaitMinutes(
      (cooldown.inSeconds / Duration.secondsPerMinute).ceil(),
    );
  }
  return l10n.handshakeCooldownWaitUnderAMinute;
}

/// "Last heard 4 minutes ago", or "Not heard recently" past two hours or
/// when nothing has been heard ([lastSeenMs] null).
String handshakeLastHeardLabel(
  AppLocalizations l10n,
  int? lastSeenMs,
  int nowMs,
) {
  if (lastSeenMs == null) return l10n.handshakeNotHeardRecently;
  final elapsed = Duration(milliseconds: nowMs - lastSeenMs);
  if (elapsed > kHandshakeNotHeardRecentlyAfter) {
    return l10n.handshakeNotHeardRecently;
  }
  if (elapsed.inMinutes < 1) return l10n.handshakeLastHeardJustNow;
  if (elapsed.inHours < 1) {
    return l10n.handshakeLastHeardMinutes(elapsed.inMinutes);
  }
  return l10n.handshakeLastHeardHours(elapsed.inHours);
}

/// "Chat ends in 23 hours" / "Chat ends in 40 minutes". The one wording
/// for a conversation's lifetime on every Handshake surface.
String handshakeChatEndsLabel(AppLocalizations l10n, Duration remaining) {
  if (remaining.inHours >= 1) {
    return l10n.handshakeChatEndsInHours(remaining.inHours);
  }
  final minutes = remaining.inMinutes < 1 ? 1 : remaining.inMinutes;
  return l10n.handshakeChatEndsInMinutes(minutes);
}

/// When a message was sent: the time of day for today, following the
/// platform's 12 or 24-hour setting, otherwise the date. The one format
/// for message times on every Handshake surface.
String handshakeMessageTimeLabel(BuildContext context, int timestampMs) {
  final sent = DateTime.fromMillisecondsSinceEpoch(timestampMs);
  final now = DateTime.now();
  final sameDay =
      sent.year == now.year && sent.month == now.month && sent.day == now.day;
  if (sameDay) return TimeOfDay.fromDateTime(sent).format(context);
  final locale = Localizations.localeOf(context).toString();
  return DateFormat.MMMd(locale).format(sent);
}

/// A "Last heard" line that refreshes itself while on screen.
class HandshakeLastHeardText extends StatefulWidget {
  const HandshakeLastHeardText({
    super.key,
    required this.lastSeenMs,
    this.style,
  });

  /// When the person was last heard, or null when never.
  final int? lastSeenMs;
  final TextStyle? style;

  @override
  State<HandshakeLastHeardText> createState() => _HandshakeLastHeardTextState();
}

class _HandshakeLastHeardTextState extends State<HandshakeLastHeardText> {
  static const Duration _refreshEvery = Duration(seconds: 30);
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(_refreshEvery, (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Text(
      handshakeLastHeardLabel(
        context.l10n,
        widget.lastSeenMs,
        DateTime.now().millisecondsSinceEpoch,
      ),
      style: widget.style,
    );
  }
}
