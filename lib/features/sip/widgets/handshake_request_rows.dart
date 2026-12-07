// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

// Rows for the Requests section: incoming requests (with time left and
// Accept / Decline), outgoing requests waiting for an answer, and
// incoming requests that expired before the user answered.

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/theme.dart';
import '../../../services/haptic_service.dart';
import '../providers/handshake_people_providers.dart';
import '../providers/handshake_request_controller.dart';
import 'handshake_block_action.dart';
import 'handshake_consent_actions.dart';
import 'handshake_peer_profile_sheet.dart';
import 'handshake_person_tile.dart';
import 'handshake_status_text.dart';

/// Someone asked to connect. Accept and Decline are the pair; Block is
/// secondary.
class HandshakeIncomingRequestRow extends ConsumerWidget {
  const HandshakeIncomingRequestRow({super.key, required this.peerNodeId});

  final int peerNodeId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final view = ref.watch(handshakeRelationshipProvider(peerNodeId));
    final timeLeft = handshakeRequestTimingLabel(l10n, view);
    return HandshakePersonTile(
      nodeId: peerNodeId,
      statusLines: [l10n.sipHandshakePendingLabel, ?timeLeft],
      onTap: () => HandshakePeerProfileSheet.show(context, peerNodeId),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            l10n.sipHubConsentBody,
            style: context.bodySmallStyle?.copyWith(
              color: context.textSecondary,
            ),
          ),
          const SizedBox(height: AppTheme.spacing12),
          HandshakeConsentActions(peerNodeId: peerNodeId),
          Align(
            alignment: Alignment.centerLeft,
            child: HandshakeBlockButton(peerNodeId: peerNodeId),
          ),
        ],
      ),
    );
  }
}

/// The user's request, waiting for the other person's answer.
class HandshakeOutgoingRequestRow extends ConsumerWidget {
  const HandshakeOutgoingRequestRow({super.key, required this.peerNodeId});

  final int peerNodeId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final view = ref.watch(handshakeRelationshipProvider(peerNodeId));
    final state = handshakeRelationshipLabel(l10n, view);
    final timeLeft = handshakeRequestTimingLabel(l10n, view);
    final canWithdraw = view.relationship == HandshakeRelationship.requestSent;
    return HandshakePersonTile(
      nodeId: peerNodeId,
      statusLines: [?state, ?timeLeft],
      onTap: () => HandshakePeerProfileSheet.show(context, peerNodeId),
      trailing: canWithdraw
          ? TextButton(
              onPressed: () {
                ref.read(hapticServiceProvider).trigger(HapticType.light);
                ref
                    .read(handshakeRequestControllerProvider)
                    .withdraw(peerNodeId);
              },
              style: TextButton.styleFrom(
                minimumSize: const Size(0, kMinInteractiveDimension),
              ),
              child: Text(l10n.handshakeWithdraw),
            )
          : null,
    );
  }
}

/// An incoming request that expired unanswered; stays until dismissed.
class HandshakeExpiredRequestRow extends ConsumerWidget {
  const HandshakeExpiredRequestRow({super.key, required this.peerNodeId});

  final int peerNodeId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    return HandshakePersonTile(
      nodeId: peerNodeId,
      statusLines: [l10n.handshakeStateRequestExpired],
      onTap: () => HandshakePeerProfileSheet.show(context, peerNodeId),
      trailing: TextButton(
        onPressed: () {
          ref.read(hapticServiceProvider).trigger(HapticType.light);
          ref
              .read(handshakeRequestLedgerProvider.notifier)
              .dismissExpired(peerNodeId);
        },
        style: TextButton.styleFrom(
          minimumSize: const Size(0, kMinInteractiveDimension),
        ),
        child: Text(l10n.handshakeDismiss),
      ),
    );
  }
}
