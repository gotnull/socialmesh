// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

// Words for Handshake states. Every state is a short text label; icons and
// colour never carry a state on their own.

import 'dart:async';

import 'package:flutter/material.dart';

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
    HandshakeRelationship.requestSent => l10n.handshakeStateWaiting,
    HandshakeRelationship.connecting => l10n.handshakeStateConnecting,
    HandshakeRelationship.requestReceived => l10n.sipHandshakePendingLabel,
    HandshakeRelationship.requestExpired => l10n.handshakeStateRequestExpired,
    HandshakeRelationship.noAnswer => l10n.handshakeStateNoAnswer,
    HandshakeRelationship.declined => l10n.handshakeStateDeclined,
    HandshakeRelationship.couldNotReach => l10n.handshakeStateCouldNotReach,
    HandshakeRelationship.blocked => l10n.handshakeStateBlocked,
  };
}

/// "4 min left" / "45 s left", or null when [timeLeft] is unknown.
String? handshakeTimeLeftLabel(AppLocalizations l10n, Duration? timeLeft) {
  if (timeLeft == null) return null;
  final seconds = timeLeft.inSeconds;
  if (seconds >= Duration.secondsPerMinute) {
    return l10n.handshakeTimeLeftMinutes(
      (seconds / Duration.secondsPerMinute).ceil(),
    );
  }
  return l10n.handshakeTimeLeftSeconds(seconds < 1 ? 1 : seconds);
}

/// Timing line for a request row: the countdown while the sender is
/// waiting, then "Asked 3 min ago. They may have stopped waiting." once
/// their window has passed. Null when there is nothing to say.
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

/// "You can ask again in 2 min" / "... in 40 s".
String handshakeCooldownLabel(AppLocalizations l10n, Duration cooldown) {
  final seconds = cooldown.inSeconds;
  if (seconds >= Duration.secondsPerMinute) {
    return l10n.handshakeCooldownWaitMinutes(
      (seconds / Duration.secondsPerMinute).ceil(),
    );
  }
  return l10n.handshakeCooldownWaitSeconds(seconds < 1 ? 1 : seconds);
}

/// "Last heard 4 min ago", or "Not heard recently" past two hours.
String handshakeLastHeardLabel(
  AppLocalizations l10n,
  int lastSeenMs,
  int nowMs,
) {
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

/// "Chat ends in 23 h" / "Chat ends in 40 min".
String handshakeChatEndsLabel(AppLocalizations l10n, Duration remaining) {
  if (remaining.inHours >= 1) {
    return l10n.handshakeChatEndsInHours(remaining.inHours);
  }
  final minutes = remaining.inMinutes < 1 ? 1 : remaining.inMinutes;
  return l10n.handshakeChatEndsInMinutes(minutes);
}

/// A "Last heard" line that refreshes itself while on screen.
class HandshakeLastHeardText extends StatefulWidget {
  const HandshakeLastHeardText({
    super.key,
    required this.lastSeenMs,
    this.style,
  });

  final int lastSeenMs;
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
