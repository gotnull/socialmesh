// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

// One row per person on the Handshake screen. Tapping the row opens the
// person's profile; it never transmits. An optional trailing action
// (Withdraw, Dismiss, Unblock) sits outside the tappable region so screen
// readers reach it as its own button.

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
    this.statusLines = const [],
    this.lastSeenMs,
    this.onTap,
    this.trailing,
    this.child,
  });

  final int nodeId;

  /// State words shown under the name, in order (for example "Waiting for
  /// their answer", "45 s left").
  final List<String> statusLines;

  /// When the person was last heard, or null when unknown.
  final int? lastSeenMs;

  /// Opens the profile. Null makes the row passive.
  final VoidCallback? onTap;

  /// Optional action button beside the row.
  final Widget? trailing;

  /// Optional content under the row (for example consent actions).
  final Widget? child;

  static const double _avatarSize = AppTheme.spacing48;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final name = ref.watch(handshakeDisplayNameProvider(nodeId));
    final secondary = context.bodySmallStyle?.copyWith(
      color: context.textSecondary,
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
              Text(
                name,
                style: context.bodyStyle?.copyWith(
                  color: context.textPrimary,
                  fontWeight: FontWeight.w600,
                ),
              ),
              for (final line in statusLines) ...[
                const SizedBox(height: AppTheme.spacing2),
                Text(line, style: secondary),
              ],
              if (lastSeenMs != null) ...[
                const SizedBox(height: AppTheme.spacing2),
                HandshakeLastHeardText(
                  lastSeenMs: lastSeenMs!,
                  style: context.bodySmallStyle?.copyWith(
                    color: context.textTertiary,
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );

    final tappable = onTap == null
        ? Padding(
            padding: const EdgeInsets.all(AppTheme.spacing12),
            child: identity,
          )
        : MergeSemantics(
            child: Semantics(
              button: true,
              hint: context.l10n.handshakeOpenProfileHint,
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
                if (trailing != null)
                  Padding(
                    padding: const EdgeInsets.only(
                      top: AppTheme.spacing8,
                      right: AppTheme.spacing8,
                    ),
                    child: trailing!,
                  ),
              ],
            ),
            if (child != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppTheme.spacing12,
                  0,
                  AppTheme.spacing12,
                  AppTheme.spacing12,
                ),
                child: child!,
              ),
          ],
        ),
      ),
    );
  }
}
