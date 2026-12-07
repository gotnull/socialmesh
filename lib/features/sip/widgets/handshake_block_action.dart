// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

// Confirmed Block for a Handshake person, shared by the Requests section
// and the profile so both say the same thing and do the same thing.

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/theme.dart';
import '../../../core/widgets/app_bottom_sheet.dart';
import '../../../services/haptic_service.dart';
import '../providers/handshake_people_providers.dart';
import '../providers/handshake_request_controller.dart';

/// Asks the user to confirm, then blocks [peerNodeId]. Returns true when
/// the block was applied.
Future<bool> confirmHandshakeBlock(
  BuildContext context,
  WidgetRef ref,
  int peerNodeId,
) async {
  ref.read(hapticServiceProvider).trigger(HapticType.heavy);
  final controller = ref.read(handshakeRequestControllerProvider);
  final l10n = context.l10n;
  final confirmed = await AppBottomSheet.showConfirm(
    context: context,
    title: l10n.sipHubBlockConfirmTitle,
    message: l10n.sipHubBlockConfirmBody,
    confirmLabel: l10n.sipHubBlockConfirmAction,
    cancelLabel: l10n.sipHubBlockConfirmCancel,
    isDestructive: true,
  );
  if (confirmed != true) return false;
  await controller.block(peerNodeId);
  return true;
}

/// Secondary, destructive Block text button.
class HandshakeBlockButton extends ConsumerWidget {
  const HandshakeBlockButton({
    super.key,
    required this.peerNodeId,
    this.onBlocked,
  });

  final int peerNodeId;

  /// Called after a confirmed block.
  final VoidCallback? onBlocked;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final name = ref.watch(handshakeDisplayNameProvider(peerNodeId));
    return TextButton.icon(
      onPressed: () async {
        final blocked = await confirmHandshakeBlock(context, ref, peerNodeId);
        if (blocked) onBlocked?.call();
      },
      style: TextButton.styleFrom(
        foregroundColor: context.errorTextColor,
        minimumSize: const Size(0, kMinInteractiveDimension),
        // No horizontal padding so the icon lines up with the section's
        // other content; the minimum size keeps the 48dp target.
        padding: EdgeInsets.zero,
      ),
      icon: const Icon(Icons.block),
      label: Text(
        l10n.sipHubBlock,
        semanticsLabel: l10n.handshakeBlockPerson(name),
      ),
    );
  }
}
