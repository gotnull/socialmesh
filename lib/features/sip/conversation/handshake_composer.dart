// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

// Composer of a Handshake conversation: an optional reply line, a
// "Not sent" line when the last send was refused, and the shared chat
// field with a labelled "+" that opens the tool tray. The size limit is
// shown as words only when the draft nears it; the reply quote counts
// towards it because it travels in the same message. When the
// conversation has ended, the composer gives way to one action that
// starts a new Handshake.

import 'dart:convert';

import 'package:flutter/material.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/theme.dart';
import '../../../core/widgets/bottom_action_bar.dart';
import '../../../core/widgets/chat_composer.dart';
import '../../../core/widgets/primary_gradient_button.dart';
import '../../../services/protocol/text_message_payload_budget.dart';
import '../widgets/handshake_send_feedback.dart';

/// Whether the tool tray can open.
enum HandshakeToolsState {
  /// The other person's app supports none of the tools.
  hidden,

  /// Their app's features are not known yet.
  checking,

  /// At least one tool is available.
  ready,
}

/// The reply being composed.
class HandshakeReplyDraft {
  const HandshakeReplyDraft({required this.heading, required this.quote});

  /// "Replying to Sam" or "Replying to your message".
  final String heading;

  /// The quoted text as the reader sees it.
  final String quote;
}

/// Measures [text] against [maxBytes] for the shared chat field.
TextMessagePayloadBudget handshakeTextBudget(String text, int maxBytes) {
  final bytes = utf8.encode(text).length;
  return TextMessagePayloadBudget(
    utf8Bytes: bytes,
    maxUtf8Bytes: maxBytes,
    encodedDataBytes: bytes,
    maxEncodedDataBytes: maxBytes,
    replyId: null,
    isEmoji: false,
  );
}

/// The composer bar.
class HandshakeComposer extends StatelessWidget {
  const HandshakeComposer({
    super.key,
    required this.controller,
    required this.focusNode,
    required this.maxBytes,
    required this.onSend,
    required this.toolsState,
    required this.onOpenTools,
    this.reply,
    this.onCancelReply,
    this.notSent,
    this.onRetry,
  });

  final TextEditingController controller;
  final FocusNode focusNode;

  /// Bytes left for typed text once any reply quote is counted.
  final int maxBytes;

  /// Null while a send is in flight, so a second tap cannot send twice.
  final VoidCallback? onSend;
  final HandshakeToolsState toolsState;
  final VoidCallback onOpenTools;
  final HandshakeReplyDraft? reply;
  final VoidCallback? onCancelReply;
  final HandshakeNotSentReason? notSent;
  final VoidCallback? onRetry;

  /// Field height limit in lines before it scrolls.
  static const int _maxLines = 4;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final draft = reply;
    final reason = notSent;
    return Container(
      decoration: BoxDecoration(
        color: context.card,
        border: Border(
          top: BorderSide(color: context.border.withValues(alpha: 0.3)),
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (draft != null)
            _ReplyPreview(draft: draft, onCancel: onCancelReply),
          if (reason != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(
                AppTheme.spacing16,
                AppTheme.spacing8,
                AppTheme.spacing16,
                0,
              ),
              child: HandshakeNotSentNotice(
                reason: reason,
                onRetry:
                    reason == HandshakeNotSentReason.blocked ||
                        reason == HandshakeNotSentReason.ended
                    ? null
                    : onRetry,
              ),
            ),
          Padding(
            padding: const EdgeInsets.all(AppTheme.spacing16),
            child: ChatComposer(
              controller: controller,
              focusNode: focusNode,
              onSend: onSend ?? () {},
              hintText: l10n.handshakeComposerHint,
              sendTooltip: l10n.handshakeComposerSend,
              maxLength: maxBytes,
              maxLines: _maxLines,
              budgetResolver: (text) => handshakeTextBudget(text, maxBytes),
              // Words only once the draft nears the limit; no byte count.
              budgetLabelBuilder: (context, budget) {
                final used = budget.utf8Bytes;
                final max = budget.maxUtf8Bytes;
                if (used < max * HandshakeFillMeter.nearlyFullFraction) {
                  return null;
                }
                return handshakeFillWords(context.l10n, used, max);
              },
              leading: toolsState == HandshakeToolsState.hidden
                  ? null
                  : _ToolsButton(
                      enabled: toolsState == HandshakeToolsState.ready,
                      onTap: onOpenTools,
                    ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ReplyPreview extends StatelessWidget {
  const _ReplyPreview({required this.draft, required this.onCancel});

  final HandshakeReplyDraft draft;
  final VoidCallback? onCancel;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final textTheme = Theme.of(context).textTheme;
    return Container(
      color: context.accentColor.withValues(alpha: 0.1),
      padding: const EdgeInsets.only(left: AppTheme.spacing16),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: AppTheme.spacing8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    draft.heading,
                    style: textTheme.labelMedium?.copyWith(
                      color: context.accentTextColor,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  // The quote wraps in full; the wire already shortened it.
                  Text(
                    draft.quote,
                    style: textTheme.bodySmall?.copyWith(
                      color: context.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
          ),
          IconButton(
            onPressed: onCancel,
            tooltip: l10n.handshakeCancelReply,
            icon: Icon(Icons.close, color: context.textSecondary),
          ),
        ],
      ),
    );
  }
}

/// The labelled "+" that opens the tool tray.
class _ToolsButton extends StatelessWidget {
  const _ToolsButton({required this.enabled, required this.onTap});

  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final label = enabled
        ? l10n.handshakeToolsButton
        : l10n.handshakeToolsChecking;
    // Its own node in both states: without a tap action a disabled button
    // would otherwise merge its label into the screen around it.
    return Semantics(
      container: true,
      button: true,
      enabled: enabled,
      label: label,
      excludeSemantics: true,
      onTap: enabled ? onTap : null,
      child: Tooltip(
        message: label,
        excludeFromSemantics: true,
        child: InkResponse(
          onTap: enabled ? onTap : null,
          radius: kMinInteractiveDimension / 2,
          child: Container(
            width: kMinInteractiveDimension,
            height: kMinInteractiveDimension,
            decoration: BoxDecoration(
              color: context.background,
              shape: BoxShape.circle,
            ),
            child: Icon(
              Icons.add,
              color: enabled ? context.accentColor : context.textTertiary,
            ),
          ),
        ),
      ),
    );
  }
}

/// Shown where the composer was once the conversation has ended: one
/// action that leads to a new Handshake request.
class HandshakeConversationEndedBar extends StatelessWidget {
  const HandshakeConversationEndedBar({super.key, required this.onStartNew});

  final VoidCallback? onStartNew;

  @override
  Widget build(BuildContext context) {
    return BottomActionBar(
      horizontalPadding: AppTheme.spacing16,
      child: Semantics(
        hint: context.l10n.handshakeOpenProfileHint,
        child: PrimaryGradientButton(
          label: context.l10n.handshakeStartNew,
          icon: Icons.handshake_outlined,
          onPressed: onStartNew,
        ),
      ),
    );
  }
}
