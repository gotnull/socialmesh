// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

// Rows for the Requests section: incoming requests (with time left and
// Accept / Decline), outgoing requests waiting for an answer, and
// incoming requests that expired before the user answered.

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/theme.dart';
import '../../../providers/app_providers.dart';
import '../../../services/haptic_service.dart';
import '../../../services/protocol/sip/sip_constants.dart';
import '../../../utils/snackbar.dart';
import '../providers/handshake_people_providers.dart';
import '../providers/handshake_request_controller.dart';
import 'handshake_block_action.dart';
import 'handshake_consent_actions.dart';
import 'handshake_peer_profile_sheet.dart';
import 'handshake_person_tile.dart';
import 'handshake_status_text.dart';

/// Someone asked to connect. Accept and Decline are the pair; Block is
/// secondary. The state and time left are announced when they change.
class HandshakeIncomingRequestRow extends ConsumerWidget {
  const HandshakeIncomingRequestRow({
    super.key,
    required this.peerNodeId,
    this.emphasiseAccept = true,
  });

  final int peerNodeId;

  /// False when several requests are listed (see [HandshakeConsentActions]).
  final bool emphasiseAccept;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final view = ref.watch(handshakeRelationshipProvider(peerNodeId));
    final timeLeft = handshakeRequestTimingLabel(l10n, view);
    return HandshakePersonTile(
      nodeId: peerNodeId,
      statusLines: [l10n.sipHandshakePendingLabel, ?timeLeft],
      liveStatus: true,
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
          HandshakeConsentActions(
            peerNodeId: peerNodeId,
            emphasiseAccept: emphasiseAccept,
          ),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: HandshakeBlockButton(peerNodeId: peerNodeId),
          ),
        ],
      ),
    );
  }
}

/// The user's request, waiting for the other person's answer, with
/// Withdraw and what withdrawing does. Also the row of a request either
/// side accepted, reading "Connecting" until the conversation exists.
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
    final hint = context.bodySmallStyle?.copyWith(color: context.textSecondary);
    return HandshakePersonTile(
      nodeId: peerNodeId,
      statusLines: [?state, ?timeLeft],
      liveStatus: true,
      onTap: () => HandshakePeerProfileSheet.show(context, peerNodeId),
      child: canWithdraw
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (view.waitingForAirtime) ...[
                  Text(l10n.handshakeWaitingForAirtimeHint, style: hint),
                  const SizedBox(height: AppTheme.spacing8),
                ],
                HandshakeWithdrawButton(peerNodeId: peerNodeId),
                const SizedBox(height: AppTheme.spacing8),
                Text(
                  l10n.handshakeWithdrawHintWithWait(
                    SipConstants.handshakeCooldownPerPeer.inMinutes,
                  ),
                  style: hint,
                ),
              ],
            )
          : null,
    );
  }
}

/// An incoming request that expired unanswered; stays until dismissed.
/// The user can send their own request from here.
class HandshakeExpiredRequestRow extends ConsumerWidget {
  const HandshakeExpiredRequestRow({super.key, required this.peerNodeId});

  final int peerNodeId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final name = ref.watch(handshakeDisplayNameProvider(peerNodeId));
    final connected = ref.watch(isLinkConnectedProvider);
    final view = ref.watch(handshakeRelationshipProvider(peerNodeId));
    final textButton = TextButton.styleFrom(
      foregroundColor: context.accentTextColor,
      minimumSize: const Size(0, kMinInteractiveDimension),
    );
    return HandshakePersonTile(
      nodeId: peerNodeId,
      statusLines: [
        l10n.handshakeStateRequestExpired,
        if (view.isCoolingDown) handshakeCooldownLabel(l10n, view.cooldown),
      ],
      onTap: () => HandshakePeerProfileSheet.show(context, peerNodeId),
      trailing: TextButton(
        onPressed: () {
          ref.read(hapticServiceProvider).trigger(HapticType.light);
          ref
              .read(handshakeRequestLedgerProvider.notifier)
              .dismissExpired(peerNodeId);
        },
        style: textButton,
        child: Text(
          l10n.handshakeDismiss,
          semanticsLabel: l10n.handshakeDismissFrom(name),
        ),
      ),
      child: Align(
        alignment: AlignmentDirectional.centerStart,
        child: TextButton.icon(
          onPressed: connected && !view.isCoolingDown
              ? () => _send(context, ref)
              : null,
          style: textButton.copyWith(
            padding: const WidgetStatePropertyAll(EdgeInsets.zero),
          ),
          icon: const Icon(Icons.handshake_outlined),
          label: Text(
            l10n.handshakeSendThemRequest,
            semanticsLabel: l10n.handshakeSendRequestTo(name),
          ),
        ),
      ),
    );
  }

  Future<void> _send(BuildContext context, WidgetRef ref) async {
    ref.read(hapticServiceProvider).trigger(HapticType.medium);
    final l10n = context.l10n;
    final outcome = await ref
        .read(handshakeRequestControllerProvider)
        .send(peerNodeId);
    if (!context.mounted) return;
    final message = handshakeSendOutcomeMessage(l10n, outcome);
    if (message != null) showInfoSnackBar(context, message);
  }
}
