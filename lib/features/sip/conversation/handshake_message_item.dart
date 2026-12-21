// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)
// lint-allow: haptic-feedback - the reply quote tap delegates to the screen, which plays the haptic

// One timeline item of a Handshake conversation: a text, sketch, Morse or
// tune bubble with its reactions, or a game card. Bubbles use the native
// chat look (solid accent for yours, card colour for theirs, 18pt
// corners). A screen reader hears each bubble once, in the order sender,
// content, time, and reaches reply, react, copy and delete as custom
// actions as well as by long press. No delivery or encryption state is
// shown: no provider reports one yet.

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/theme.dart';
import '../../../core/utils/reduce_motion.dart';
import '../../../core/widgets/chat_bubble_text.dart';
import '../../../core/widgets/linkified_text.dart';
import '../../../core/widgets/swipe_to_reply.dart';
import '../../../core/widgets/tapback_widget.dart';
import '../../../l10n/app_localizations.dart';
import '../../../models/tapback.dart';
import '../../../providers/app_providers.dart';
import '../../../services/protocol/sip/sip_dm.dart';
import '../../../services/protocol/sip/sip_messages_dm.dart';
import '../play/sip_play_bubble.dart';
import '../signal/sip_signal_bubble.dart';
import '../sketch/sip_ink_bubble.dart';
import 'handshake_reply_quote.dart';

/// Time of day shown on a bubble; day separators carry the date.
String handshakeBubbleTime(BuildContext context, int timestampMs) {
  final sent = DateTime.fromMillisecondsSinceEpoch(timestampMs);
  return TimeOfDay.fromDateTime(sent).format(context);
}

/// "From Sam" or "You": the sender part of a bubble's spoken label.
String handshakeSenderLabel(
  AppLocalizations l10n,
  SipDmHistoryEntry entry,
  String peerName,
) {
  return entry.direction == SipDmDirection.outbound
      ? l10n.handshakeMessageFromYou
      : l10n.handshakeMessageFromName(peerName);
}

/// Actions a bubble offers by long press, swipe and screen reader.
class HandshakeMessageCallbacks {
  const HandshakeMessageCallbacks({
    required this.onReply,
    required this.onShowActions,
    required this.onCopy,
    required this.onDeleteForMe,
    required this.onReplyQuoteTap,
  });

  final ValueChanged<SipDmHistoryEntry> onReply;
  final ValueChanged<SipDmHistoryEntry> onShowActions;
  final ValueChanged<SipDmHistoryEntry> onCopy;
  final ValueChanged<SipDmHistoryEntry> onDeleteForMe;
  final ValueChanged<SipDmHistoryEntry> onReplyQuoteTap;
}

/// One item of the conversation timeline.
class HandshakeMessageItem extends ConsumerWidget {
  const HandshakeMessageItem({
    super.key,
    required this.entry,
    required this.sessionTag,
    required this.peerNodeId,
    required this.peerName,
    required this.callbacks,
    this.interactive = true,
    this.announce = false,
    this.isHighlighted = false,
    this.onGameDismissed,
  });

  final SipDmHistoryEntry entry;
  final int sessionTag;
  final int peerNodeId;
  final String peerName;
  final HandshakeMessageCallbacks callbacks;

  /// False while the keyboard is up: the first tap on the list only
  /// dismisses the keyboard, so nothing under the finger fires. Scrolling
  /// still works because only the item, not the list, ignores the tap.
  final bool interactive;

  /// The newest received message: a live region, so a screen reader
  /// announces it when it arrives.
  final bool announce;

  /// Briefly outlined after a reply quote pointing at it, or "Show game"
  /// for its game, was tapped.
  final bool isHighlighted;

  /// Called after a game card was withdrawn or dismissed.
  final VoidCallback? onGameDismissed;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final payload = entry.payload;
    final Widget child;
    if (entry.contentType == SipDmContentType.play && payload != null) {
      child = Semantics(
        liveRegion: announce,
        container: true,
        child: SipPlayBubble(
          sessionTag: sessionTag,
          peerNodeId: peerNodeId,
          entryPayload: payload,
          entryTimestampMs: entry.timestampMs,
          onDismiss: onGameDismissed,
          isHighlighted: isHighlighted,
        ),
      );
    } else {
      child = _BubbleRow(
        entry: entry,
        peerNodeId: peerNodeId,
        peerName: peerName,
        callbacks: callbacks,
        announce: announce,
        isHighlighted: isHighlighted,
      );
    }
    return AbsorbPointer(absorbing: !interactive, child: child);
  }
}

class _BubbleRow extends ConsumerWidget {
  const _BubbleRow({
    required this.entry,
    required this.peerNodeId,
    required this.peerName,
    required this.callbacks,
    required this.announce,
    required this.isHighlighted,
  });

  final SipDmHistoryEntry entry;
  final int peerNodeId;
  final String peerName;
  final HandshakeMessageCallbacks callbacks;
  final bool announce;
  final bool isHighlighted;

  /// Space kept free on the far side of a bubble, as in the native chat.
  static const double _farSideInset = AppTheme.spacing64;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final isOutbound = entry.direction == SipDmDirection.outbound;
    final sender = handshakeSenderLabel(l10n, entry, peerName);
    final time = handshakeBubbleTime(context, entry.timestampMs);
    final payload = entry.payload;
    final isText = entry.contentType == SipDmContentType.text;
    final quote = entry.replyToText;

    final Widget body;
    if (entry.contentType == SipDmContentType.ink && payload != null) {
      body = _withTime(
        context,
        isOutbound,
        time,
        SipInkBubble(
          payload: payload,
          isOutbound: isOutbound,
          senderLabel: sender,
          timeLabel: time,
        ),
      );
    } else if (entry.contentType == SipDmContentType.signal &&
        payload != null) {
      body = _withTime(
        context,
        isOutbound,
        time,
        SipSignalBubble(
          entryPayload: payload,
          isOutbound: isOutbound,
          senderLabel: sender,
          timeLabel: time,
        ),
      );
    } else {
      body = _TextBubble(
        entry: entry,
        isOutbound: isOutbound,
        time: time,
        onQuoteTap: quote == null
            ? null
            : () => callbacks.onReplyQuoteTap(entry),
      );
    }

    final reactions = _Reactions(
      entry: entry,
      peerNodeId: peerNodeId,
      peerName: peerName,
    );

    final customActions = <CustomSemanticsAction, VoidCallback>{
      CustomSemanticsAction(label: l10n.handshakeMessageActionReply): () =>
          callbacks.onReply(entry),
      CustomSemanticsAction(label: l10n.handshakeMessageActionReact): () =>
          callbacks.onShowActions(entry),
      if (isText)
        CustomSemanticsAction(label: l10n.handshakeMessageActionCopy): () =>
            callbacks.onCopy(entry),
      CustomSemanticsAction(
        label: l10n.handshakeMessageActionDeleteForMe,
      ): () =>
          callbacks.onDeleteForMe(entry),
      if (quote != null)
        CustomSemanticsAction(label: l10n.handshakeReplyQuoteJumpHint): () =>
            callbacks.onReplyQuoteTap(entry),
      // A text bubble is read as one label, which hides the tappable
      // links inside it, so each link is offered as an action instead.
      if (isText) ..._linkActions(context, l10n),
    };

    final bubble = SwipeToReply(
      onReply: () => callbacks.onReply(entry),
      onLongPress: () => callbacks.onShowActions(entry),
      child: _HighlightHalo(isHighlighted: isHighlighted, child: body),
    );

    // Text bubbles are read as one sentence built here. Sketch, Morse and
    // tune bubbles build their own sentence (they know their content) and
    // keep their own buttons, so they only gain the actions.
    final Widget spokenBubble = isText
        ? Semantics(
            container: true,
            liveRegion: announce,
            label: _textSemantics(l10n, sender, time),
            customSemanticsActions: customActions,
            excludeSemantics: true,
            child: bubble,
          )
        : Semantics(
            container: true,
            liveRegion: announce,
            customSemanticsActions: customActions,
            child: bubble,
          );

    return Padding(
      padding: EdgeInsets.only(
        bottom: AppTheme.spacing8,
        left: isOutbound ? _farSideInset : 0,
        right: isOutbound ? 0 : _farSideInset,
      ),
      child: Column(
        crossAxisAlignment: isOutbound
            ? CrossAxisAlignment.end
            : CrossAxisAlignment.start,
        children: [spokenBubble, reactions],
      ),
    );
  }

  /// One "Open" action per web link and coordinate pair in the message,
  /// doing what tapping it does.
  Map<CustomSemanticsAction, VoidCallback> _linkActions(
    BuildContext context,
    AppLocalizations l10n,
  ) {
    final body = SipDmManager.extractReplyBody(entry.text);
    final urls = detectUrls(body);
    return {
      for (final url in urls)
        CustomSemanticsAction(
          label: l10n.handshakeMessageActionOpenLink(url.url),
        ): () =>
            openLinkAfterConfirm(context, url.url),
      for (final c in detectCoordinates(body))
        if (!urls.any((u) => c.start < u.end && u.start < c.end))
          CustomSemanticsAction(
            // As written in the message, so it matches what was read.
            label: l10n.handshakeMessageActionOpenLink(
              body.substring(c.start, c.end),
            ),
          ): () =>
              showCoordinateLinkActions(context, c.latitude, c.longitude),
    };
  }

  String _textSemantics(AppLocalizations l10n, String sender, String time) {
    final body = SipDmManager.extractReplyBody(entry.text);
    final quote = entry.replyToText;
    final content = quote == null
        ? body
        : '${l10n.handshakeReplyQuoteSemantics(handshakeReplyQuoteDisplay(l10n, quote))}. $body';
    return l10n.handshakeMessageSemantics(sender, content, time);
  }

  Widget _withTime(
    BuildContext context,
    bool isOutbound,
    String time,
    Widget bubble,
  ) {
    return Column(
      crossAxisAlignment: isOutbound
          ? CrossAxisAlignment.end
          : CrossAxisAlignment.start,
      children: [
        bubble,
        const SizedBox(height: AppTheme.spacing2),
        // The bubble's own label already carries the time.
        ExcludeSemantics(
          child: Text(
            time,
            style: Theme.of(context).textTheme.bodySmall
                ?.copyWith(color: context.textSecondary),
          ),
        ),
      ],
    );
  }
}

class _TextBubble extends StatelessWidget {
  const _TextBubble({
    required this.entry,
    required this.isOutbound,
    required this.time,
    required this.onQuoteTap,
  });

  final SipDmHistoryEntry entry;
  final bool isOutbound;
  final String time;
  final VoidCallback? onQuoteTap;

  /// Bubble body size, shared with the native chat.
  static const double _bodySize = 14;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final textTheme = Theme.of(context).textTheme;
    final body = SipDmManager.extractReplyBody(entry.text);
    final quote = entry.replyToText;
    final onAccent = isOutbound;
    // On the accent fill every line, the time and the quote included, is
    // full white: the fill is the shade where white reaches 4.5:1, so a
    // dimmed white would not.
    final primary = onAccent ? SemanticColors.onAccent : context.textPrimary;
    final secondary = onAccent
        ? SemanticColors.onAccent
        : context.textSecondary;
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppTheme.spacing16,
        vertical: AppTheme.spacing10,
      ),
      decoration: BoxDecoration(
        color: isOutbound ? context.accentFillColor : context.card,
        borderRadius: BorderRadius.circular(AppTheme.radius18),
      ),
      child: Column(
        crossAxisAlignment: isOutbound
            ? CrossAxisAlignment.end
            : CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (quote != null) ...[
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: onQuoteTap,
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppTheme.spacing8,
                  vertical: AppTheme.spacing4,
                ),
                decoration: BoxDecoration(
                  border: Border(
                    left: BorderSide(
                      color: secondary,
                      width: AppTheme.spacing2,
                    ),
                  ),
                ),
                // Quotes wrap in full; the wire already shortened them.
                child: Text(
                  handshakeReplyQuoteDisplay(l10n, quote),
                  style: textTheme.bodySmall?.copyWith(
                    color: secondary,
                    fontStyle: FontStyle.italic,
                  ),
                ),
              ),
            ),
            const SizedBox(height: AppTheme.spacing6),
          ],
          LinkifiedText(
            text: body,
            style: chatBubbleBodyStyle(
              baseFontSize: chatBubbleFontSize(body, baseFontSize: _bodySize),
              color: primary,
            ),
            linkStyle: onAccent
                ? const TextStyle(
                    color: SemanticColors.onAccent,
                    decoration: TextDecoration.underline,
                    decorationColor: SemanticColors.onAccent,
                  )
                : TextStyle(
                    color: context.accentTextColor,
                    decoration: TextDecoration.underline,
                    decorationColor: context.accentTextColor,
                  ),
          ),
          const SizedBox(height: AppTheme.spacing2),
          Text(time, style: textTheme.bodySmall?.copyWith(color: secondary)),
        ],
      ),
    );
  }
}

/// Reactions under a bubble, using the native tapback chips.
class _Reactions extends ConsumerWidget {
  const _Reactions({
    required this.entry,
    required this.peerNodeId,
    required this.peerName,
  });

  final SipDmHistoryEntry entry;
  final int peerNodeId;
  final String peerName;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final mine = _emoji(entry.localReaction);
    final theirs = _emoji(entry.peerReaction);
    if (mine == null && theirs == null) return const SizedBox.shrink();
    final l10n = context.l10n;
    final myNodeNum = ref.watch(myNodeNumProvider) ?? 0;
    final messageId = '${entry.timestampMs}';
    final spoken = [
      if (mine != null) l10n.handshakeReactionMine(mine),
      if (theirs != null) l10n.handshakeReactionTheirs(peerName, theirs),
    ].join('. ');
    return Padding(
      padding: const EdgeInsets.only(top: AppTheme.spacing4),
      child: Semantics(
        label: spoken,
        excludeSemantics: true,
        child: TapbackDisplay(
          tapbacks: [
            if (mine != null)
              MessageTapback(
                messageId: messageId,
                fromNodeNum: myNodeNum,
                emoji: mine,
              ),
            if (theirs != null)
              MessageTapback(
                messageId: messageId,
                fromNodeNum: peerNodeId,
                emoji: theirs,
              ),
          ],
        ),
      ),
    );
  }

  static String? _emoji(int? index) {
    if (index == null) return null;
    if (index < 0 || index >= SipDmReactionEmojis.all.length) return null;
    return SipDmReactionEmojis.all[index];
  }
}

/// Outline that draws the eye to the message a reply quote points at.
/// Without reduced motion it blinks and shakes briefly; with reduced
/// motion it shows a steady outline for the same time.
class _HighlightHalo extends StatefulWidget {
  const _HighlightHalo({required this.isHighlighted, required this.child});

  final bool isHighlighted;
  final Widget child;

  @override
  State<_HighlightHalo> createState() => _HighlightHaloState();
}

class _HighlightHaloState extends State<_HighlightHalo>
    with SingleTickerProviderStateMixin {
  static const Duration _haloDuration = Duration(milliseconds: 1200);
  static const double _shakeWindow = 0.3;
  static const double _shakeAmplitude = AppTheme.spacing4;
  static const int _blinkPulses = 3;
  static const double _outlineWidth = 1.5;

  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: _haloDuration,
  );

  @override
  void initState() {
    super.initState();
    if (widget.isHighlighted) _controller.forward(from: 0);
  }

  @override
  void didUpdateWidget(covariant _HighlightHalo old) {
    super.didUpdateWidget(old);
    if (widget.isHighlighted && !old.isHighlighted) {
      _controller.forward(from: 0);
    } else if (!widget.isHighlighted && old.isHighlighted) {
      _controller
        ..stop()
        ..value = 0;
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final still = shouldReduceMotion(context);
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, child) {
        final t = _controller.value;
        final active = widget.isHighlighted;
        final shake = active && !still && t < _shakeWindow
            ? math.sin((t / _shakeWindow) * math.pi * 3) *
                  _shakeAmplitude *
                  (1 - t / _shakeWindow)
            : 0.0;
        final outline = !active
            ? 0.0
            : still
            ? 1.0
            : math.sin(t * math.pi * _blinkPulses).abs();
        return Transform.translate(
          offset: Offset(shake, 0),
          child: DecoratedBox(
            position: DecorationPosition.foreground,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(AppTheme.radius18),
              border: Border.all(
                color: context.accentColor.withValues(alpha: outline),
                width: _outlineWidth,
              ),
            ),
            child: child,
          ),
        );
      },
      child: widget.child,
    );
  }
}

/// Closing row of an ended or expired conversation. When the messages are
/// gone from this phone it says so, rather than showing an empty screen.
class HandshakeConversationEndedRow extends StatelessWidget {
  const HandshakeConversationEndedRow({
    super.key,
    required this.endedByYou,
    required this.historyGone,
  });

  final bool endedByYou;
  final bool historyGone;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final style = Theme.of(context).textTheme.bodyMedium
        ?.copyWith(color: context.textSecondary);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppTheme.spacing16),
      child: Semantics(
        liveRegion: true,
        child: Column(
          children: [
            Text(
              endedByYou
                  ? l10n.handshakeConversationEndedByYou
                  : l10n.handshakeConversationEnded,
              style: style,
              textAlign: TextAlign.center,
            ),
            if (historyGone)
              Text(
                l10n.handshakeConversationHistoryGone,
                style: style,
                textAlign: TextAlign.center,
              ),
          ],
        ),
      ),
    );
  }
}
