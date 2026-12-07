// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

// Actions for one Handshake message: react, reply, copy, delete for me.
// Reactions are buttons with a selected state. Removing a reaction is not
// offered, because nothing can tell the other phone yet; choosing another
// reaction replaces it on both phones.

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/theme.dart';
import '../../../core/widgets/app_bottom_sheet.dart';
import '../../../services/haptic_service.dart';
import '../../../services/protocol/sip/sip_dm.dart';
import '../../../services/protocol/sip/sip_messages_dm.dart';

/// What the user picked in the message actions sheet.
sealed class HandshakeMessageAction {
  const HandshakeMessageAction();
}

class HandshakeReactAction extends HandshakeMessageAction {
  const HandshakeReactAction(this.emojiIndex);
  final int emojiIndex;
}

class HandshakeReplyAction extends HandshakeMessageAction {
  const HandshakeReplyAction();
}

class HandshakeCopyAction extends HandshakeMessageAction {
  const HandshakeCopyAction();
}

class HandshakeDeleteForMeAction extends HandshakeMessageAction {
  const HandshakeDeleteForMeAction();
}

const double _maxHeightFraction = 0.9;

/// Shows the actions for [entry]; resolves to the chosen action, or null
/// when the sheet is dismissed.
Future<HandshakeMessageAction?> showHandshakeMessageActions(
  BuildContext context,
  WidgetRef ref,
  SipDmHistoryEntry entry,
) {
  ref.read(hapticServiceProvider).trigger(HapticType.medium);
  return AppBottomSheet.show<HandshakeMessageAction>(
    context: context,
    // Scrolls at the largest text sizes instead of overflowing.
    maxHeightFraction: _maxHeightFraction,
    child: SingleChildScrollView(child: _HandshakeMessageActions(entry: entry)),
  );
}

class _HandshakeMessageActions extends ConsumerWidget {
  const _HandshakeMessageActions({required this.entry});

  final SipDmHistoryEntry entry;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final textTheme = Theme.of(context).textTheme;
    final current = entry.localReaction;
    void choose(HandshakeMessageAction action) {
      ref.read(hapticServiceProvider).trigger(HapticType.selection);
      Navigator.of(context).pop(action);
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceEvenly,
          spacing: AppTheme.spacing4,
          runSpacing: AppTheme.spacing4,
          children: [
            for (var i = 0; i < SipDmReactionEmojis.all.length; i++)
              _ReactionChoice(
                emoji: SipDmReactionEmojis.all[i],
                selected: current == i,
                // Choosing the current reaction again changes nothing, so
                // it is not a removal.
                onTap: current == i
                    ? () => Navigator.of(context).pop()
                    : () => choose(HandshakeReactAction(i)),
              ),
          ],
        ),
        if (current != null)
          Padding(
            padding: const EdgeInsets.only(top: AppTheme.spacing8),
            child: Text(
              l10n.handshakeReactionNoRemove,
              style: textTheme.bodySmall?.copyWith(
                color: context.textSecondary,
              ),
            ),
          ),
        const SizedBox(height: AppTheme.spacing8),
        Divider(height: 1, color: context.border),
        _ActionRow(
          icon: Icons.reply,
          label: l10n.handshakeMessageActionReply,
          onTap: () => choose(const HandshakeReplyAction()),
        ),
        if (entry.contentType == SipDmContentType.text)
          _ActionRow(
            icon: Icons.copy,
            label: l10n.handshakeMessageActionCopy,
            onTap: () => choose(const HandshakeCopyAction()),
          ),
        _ActionRow(
          icon: Icons.delete_outline,
          label: l10n.handshakeMessageActionDeleteForMe,
          destructive: true,
          onTap: () => choose(const HandshakeDeleteForMeAction()),
        ),
      ],
    );
  }
}

class _ReactionChoice extends StatelessWidget {
  const _ReactionChoice({
    required this.emoji,
    required this.selected,
    required this.onTap,
  });

  final String emoji;
  final bool selected;
  final VoidCallback onTap;

  static const double _emojiSize = 28;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: selected,
      label: context.l10n.handshakeReactWith(emoji),
      excludeSemantics: true,
      onTap: onTap,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppTheme.radius12),
        child: Container(
          constraints: const BoxConstraints(
            minWidth: kMinInteractiveDimension,
            minHeight: kMinInteractiveDimension,
          ),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(AppTheme.radius12),
            // The selected reaction is outlined as well as tinted, so it
            // does not rely on colour alone.
            border: selected
                ? Border.all(
                    color: context.accentColor,
                    width: AppTheme.spacing2,
                  )
                : null,
            color: selected
                ? context.accentColor.withValues(alpha: 0.2)
                : Colors.transparent,
          ),
          child: Text(emoji, style: const TextStyle(fontSize: _emojiSize)),
        ),
      ),
    );
  }
}

class _ActionRow extends StatelessWidget {
  const _ActionRow({
    required this.icon,
    required this.label,
    required this.onTap,
    this.destructive = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool destructive;

  @override
  Widget build(BuildContext context) {
    final colour = destructive ? context.errorTextColor : context.textPrimary;
    return ListTile(
      contentPadding: EdgeInsets.zero,
      minTileHeight: kMinInteractiveDimension,
      leading: Icon(icon, color: colour),
      title: Text(label, style: TextStyle(color: colour)),
      onTap: onTap,
    );
  }
}
