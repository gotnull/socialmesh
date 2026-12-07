// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

// Conversation title: the person's face and name, one button that opens
// their Handshake profile. No node id, no expiry and no connection or
// encryption wording: nothing here may infer a state that no provider
// reports.

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/theme.dart';
import '../../../services/haptic_service.dart';
import '../providers/handshake_people_providers.dart';
import '../widgets/handshake_peer_profile_sheet.dart';
import '../widgets/handshake_person_avatar.dart';

/// Title of a Handshake conversation.
class HandshakeConversationTitle extends ConsumerWidget {
  const HandshakeConversationTitle({
    super.key,
    required this.peerNodeId,
    this.connectionStateLabel,
  });

  final int peerNodeId;

  /// Connection state in words under the name (DESIGN 2.4). It stays null
  /// until the per-person secure session state is provided by the
  /// protocol layer; the conversation never infers it.
  final String? connectionStateLabel;

  static const double _avatarSize = AppTheme.spacing32;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final name = ref.watch(handshakeDisplayNameProvider(peerNodeId));
    final textTheme = Theme.of(context).textTheme;
    final label = connectionStateLabel;
    return Semantics(
      button: true,
      header: true,
      label: name,
      value: label,
      hint: l10n.handshakeOpenProfileHint,
      excludeSemantics: true,
      onTap: () => _openProfile(context, ref),
      child: InkWell(
        onTap: () => _openProfile(context, ref),
        borderRadius: BorderRadius.circular(AppTheme.radius8),
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            minHeight: kMinInteractiveDimension,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              HandshakePersonAvatar(nodeId: peerNodeId, size: _avatarSize),
              const SizedBox(width: AppTheme.spacing8),
              Flexible(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // A name is an identifier: one line, ellipsised, and
                    // the profile one tap away shows it in full.
                    Text(
                      name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.titleMedium?.copyWith(
                        color: context.textPrimary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (label != null)
                      Text(
                        label,
                        style: textTheme.bodySmall?.copyWith(
                          color: context.textSecondary,
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _openProfile(BuildContext context, WidgetRef ref) {
    ref.read(hapticServiceProvider).trigger(HapticType.light);
    HandshakePeerProfileSheet.show(context, peerNodeId);
  }
}
