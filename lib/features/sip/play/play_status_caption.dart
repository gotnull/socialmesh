// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

// Game-agnostic status line for every game card. The caption is always
// words ("Your turn", "Waiting for Sam's move", "Sam won"); colour and
// the turn dot are secondary cues. A move the user submitted reads
// "Your move: sending" only while the router has it; nothing here says
// the other player received a move.

import 'package:flutter/material.dart';

import '../../../core/theme.dart';
import '../../../core/utils/reduce_motion.dart';
import '../../../l10n/app_localizations.dart';
import '../../../services/protocol/sip/play/sip_play_engine.dart';

/// Icon and tint for a finished game. Null for a game still in play.
class PlayOutcomeStyle {
  final Color color;
  final IconData icon;
  const PlayOutcomeStyle({required this.color, required this.icon});
}

/// Visual treatment for a finished game, or null while it is in play.
PlayOutcomeStyle? playOutcomeStyle(
  BuildContext context, {
  required SipPlayInstanceStatus status,
  required bool localWon,
}) {
  return switch (status) {
    SipPlayInstanceStatus.won when localWon => const PlayOutcomeStyle(
      color: AccentColors.green,
      icon: Icons.emoji_events_outlined,
    ),
    SipPlayInstanceStatus.won => PlayOutcomeStyle(
      color: SemanticColors.error,
      icon: Icons.sentiment_dissatisfied_outlined,
    ),
    SipPlayInstanceStatus.draw => PlayOutcomeStyle(
      color: context.accentColor,
      icon: Icons.handshake_outlined,
    ),
    SipPlayInstanceStatus.resignedByLocal ||
    SipPlayInstanceStatus.resignedByRemote => const PlayOutcomeStyle(
      color: AccentColors.yellow,
      icon: Icons.flag_outlined,
    ),
    SipPlayInstanceStatus.declinedByLocal ||
    SipPlayInstanceStatus.declinedByRemote => PlayOutcomeStyle(
      color: SemanticColors.error,
      icon: Icons.close_rounded,
    ),
    _ => null,
  };
}

/// The status caption for a game card.
String playStatusCaption(
  AppLocalizations l10n, {
  required SipPlayInstanceStatus status,
  required bool isLocalTurn,
  required bool localWon,
  required bool sending,
  required String peerName,
}) {
  if (sending) return l10n.handshakeGameYourMoveSending;
  return switch (status) {
    SipPlayInstanceStatus.won when localWon => l10n.sipPlayStatusYouWon,
    SipPlayInstanceStatus.won => l10n.handshakeGameTheyWon(peerName),
    SipPlayInstanceStatus.draw => l10n.sipPlayStatusDraw,
    SipPlayInstanceStatus.resignedByLocal => l10n.sipPlayStatusYouResigned,
    SipPlayInstanceStatus.resignedByRemote => l10n.handshakeGameTheyResigned(
      peerName,
    ),
    SipPlayInstanceStatus.declinedByLocal => l10n.sipPlayStatusYouDeclined,
    SipPlayInstanceStatus.declinedByRemote => l10n.handshakeGameTheyDeclined(
      peerName,
    ),
    _ when isLocalTurn => l10n.sipPlayStatusYourTurn,
    _ => l10n.handshakeGameWaitingForMove(peerName),
  };
}

/// Status caption with its cue: a turn dot while it is the user's turn,
/// an outcome icon when the game is over. The caption is a live region
/// when the turn passes to the user or the game ends, so a screen reader
/// announces it without moving focus.
class PlayStatusBanner extends StatelessWidget {
  const PlayStatusBanner({
    super.key,
    required this.caption,
    required this.isLocalTurn,
    required this.outcome,
  });

  final String caption;
  final bool isLocalTurn;
  final PlayOutcomeStyle? outcome;

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.bodyMedium;
    final outcome = this.outcome;
    final announce = isLocalTurn || outcome != null;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        if (outcome != null) ...[
          Icon(outcome.icon, color: outcome.color),
          const SizedBox(width: AppTheme.spacing8),
        ] else if (isLocalTurn) ...[
          PlayTurnPulseDot(color: context.accentColor),
          const SizedBox(width: AppTheme.spacing8),
        ],
        Expanded(
          child: Semantics(
            liveRegion: announce,
            child: Text(
              caption,
              style: style?.copyWith(
                fontWeight: FontWeight.w600,
                color: isLocalTurn
                    ? context.accentTextColor
                    : context.textPrimary,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Dot beside "Your turn". Pulses gently, and holds still when motion is
/// reduced. Decorative: the caption carries the meaning.
class PlayTurnPulseDot extends StatefulWidget {
  final Color color;
  final double size;

  const PlayTurnPulseDot({
    super.key,
    required this.color,
    this.size = AppTheme.spacing8,
  });

  @override
  State<PlayTurnPulseDot> createState() => _PlayTurnPulseDotState();
}

class _PlayTurnPulseDotState extends State<PlayTurnPulseDot>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctl;

  @override
  void initState() {
    super.initState();
    _ctl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1200),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (shouldReduceMotion(context)) {
      _ctl
        ..stop()
        ..value = 0;
    } else if (!_ctl.isAnimating) {
      _ctl.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _ctl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ExcludeSemantics(
      child: AnimatedBuilder(
        animation: _ctl,
        builder: (context, _) {
          final t = Curves.easeInOut.transform(_ctl.value);
          return SizedBox(
            width: widget.size + AppTheme.spacing6,
            height: widget.size + AppTheme.spacing6,
            child: Stack(
              alignment: Alignment.center,
              children: [
                Container(
                  width: widget.size + AppTheme.spacing4 * t,
                  height: widget.size + AppTheme.spacing4 * t,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: widget.color.withValues(alpha: 0.25 * (1.0 - t)),
                  ),
                ),
                Container(
                  width: widget.size,
                  height: widget.size,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: widget.color,
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}
