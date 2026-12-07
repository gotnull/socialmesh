// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

// One row per person on the Handshake screen. Tapping the row opens the
// person's profile (or their conversation); it never transmits. An
// optional trailing action (Dismiss, Unblock) sits outside the tappable
// region so screen readers reach it as its own button.

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/theme.dart';
import '../providers/handshake_people_providers.dart';
import 'handshake_person_avatar.dart';
import 'handshake_status_text.dart';

/// Card row showing a person's sigil, name, state words and last heard.
class HandshakePersonTile extends ConsumerWidget {
  const HandshakePersonTile({
    super.key,
    required this.nodeId,
    this.timeLabel,
    this.preview,
    this.statusLines = const [],
    this.showLastHeard = false,
    this.unread = false,
    this.liveStatus = false,
    this.onTap,
    this.tapHint,
    this.trailing,
    this.child,
  });

  final int nodeId;

  /// Short time at the trailing end of the name line (when the newest
  /// message was sent).
  final String? timeLabel;

  /// Newest message, at most two lines; the full text is in the
  /// conversation.
  final String? preview;

  /// State words shown under the name, in order (for example "Waiting for
  /// their answer", "Less than a minute left").
  final List<String> statusLines;

  /// Adds "Last heard ..." from the freshest evidence this phone has.
  final bool showLastHeard;

  /// The newest message from them has not been opened.
  final bool unread;

  /// The row's words change because of something the user is waiting on
  /// (a request), so screen readers announce the change.
  final bool liveStatus;

  /// Opens the profile or conversation. Null makes the row passive.
  final VoidCallback? onTap;

  /// What a tap does, for screen readers. Defaults to opening the profile.
  final String? tapHint;

  /// Optional action button beside the row.
  final Widget? trailing;

  /// Optional content under the row (for example consent actions).
  final Widget? child;

  static const double _avatarSize = AppTheme.spacing48;

  /// Text scale above which the trailing action moves under the row, so
  /// the name and state keep the full width.
  static const double _stackTrailingAboveScale = 1.5;
  static const double _unreadDotSize = AppTheme.spacing8;
  static const int _previewMaxLines = 2;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final name = ref.watch(handshakeDisplayNameProvider(nodeId));
    final lastHeardMs = showLastHeard
        ? ref.watch(handshakeLastHeardMsProvider(nodeId))
        : null;
    final secondary = context.bodySmallStyle?.copyWith(
      color: context.textSecondary,
    );

    final nameText = Text(
      name,
      style: context.bodyStyle?.copyWith(
        color: context.textPrimary,
        fontWeight: unread ? FontWeight.w800 : FontWeight.w600,
      ),
    );

    final identity = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        HandshakePersonAvatar(nodeId: nodeId, size: _avatarSize),
        const SizedBox(width: AppTheme.spacing12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // A Wrap rather than a Row: the time sits at the trailing
              // edge when it fits and drops under the name at large text
              // sizes instead of squeezing it.
              if (timeLabel == null)
                nameText
              else
                Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  spacing: AppTheme.spacing8,
                  children: [
                    nameText,
                    Text(
                      timeLabel!,
                      style: context.bodySmallStyle?.copyWith(
                        color: unread
                            ? context.textPrimary
                            : context.textTertiary,
                        fontWeight: unread ? FontWeight.w700 : null,
                      ),
                    ),
                  ],
                ),
              if (preview != null) ...[
                const SizedBox(height: AppTheme.spacing2),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Text(
                        preview!,
                        maxLines: _previewMaxLines,
                        overflow: TextOverflow.ellipsis,
                        style: secondary?.copyWith(
                          color: unread ? context.textPrimary : null,
                        ),
                      ),
                    ),
                    if (unread) ...[
                      const SizedBox(width: AppTheme.spacing8),
                      Padding(
                        padding: const EdgeInsets.only(top: AppTheme.spacing4),
                        child: Semantics(
                          label: l10n.handshakeUnread,
                          child: Container(
                            width: _unreadDotSize,
                            height: _unreadDotSize,
                            decoration: BoxDecoration(
                              color: context.accentColor,
                              shape: BoxShape.circle,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ],
              for (final line in statusLines) ...[
                const SizedBox(height: AppTheme.spacing2),
                Text(line, style: secondary),
              ],
              if (showLastHeard) ...[
                const SizedBox(height: AppTheme.spacing2),
                HandshakeLastHeardText(
                  lastSeenMs: lastHeardMs,
                  style: context.bodySmallStyle?.copyWith(
                    color: context.textTertiary,
                  ),
                ),
              ],
            ],
          ),
        ),
        if (onTap != null && trailing == null) ...[
          const SizedBox(width: AppTheme.spacing8),
          ExcludeSemantics(
            child: Icon(Icons.chevron_right, color: context.textTertiary),
          ),
        ],
      ],
    );

    final tappable = onTap == null
        ? Semantics(
            liveRegion: liveStatus,
            child: Padding(
              padding: const EdgeInsets.all(AppTheme.spacing12),
              child: identity,
            ),
          )
        : MergeSemantics(
            child: Semantics(
              button: true,
              liveRegion: liveStatus,
              hint: tapHint ?? l10n.handshakeOpenProfileHint,
              child: InkWell(
                onTap: onTap,
                borderRadius: BorderRadius.circular(AppTheme.radius12),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(
                    minHeight: AppTheme.spacing48,
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(AppTheme.spacing12),
                    child: identity,
                  ),
                ),
              ),
            ),
          );

    final stackTrailing =
        trailing != null &&
        MediaQuery.textScalerOf(context).scale(1) > _stackTrailingAboveScale;
    final below = [
      if (stackTrailing)
        Align(alignment: AlignmentDirectional.centerStart, child: trailing),
      ?child,
    ];

    return Padding(
      padding: const EdgeInsets.only(bottom: AppTheme.spacing8),
      child: Material(
        color: context.card,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppTheme.radius12),
          side: BorderSide(color: context.border),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: tappable),
                if (trailing != null && !stackTrailing)
                  Padding(
                    padding: const EdgeInsets.only(
                      top: AppTheme.spacing8,
                      right: AppTheme.spacing8,
                    ),
                    child: trailing!,
                  ),
              ],
            ),
            if (below.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppTheme.spacing12,
                  0,
                  AppTheme.spacing12,
                  AppTheme.spacing12,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: below,
                ),
              ),
          ],
        ),
      ),
    );
  }
}
