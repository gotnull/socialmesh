// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

// The Accept / Decline pair for an incoming Handshake request.
//
// Consent invariant: `acceptSipHandshake` is called from exactly one
// place in the app, `_onAccept` below, which runs only from the Accept
// button's onPressed. No list tap, tile tap or notification reaches it.
// Every surface that offers Accept (the Requests section and the peer
// profile) renders this widget, so both use one order and one gate.

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/logging.dart';
import '../../../core/theme.dart';
import '../../../core/widgets/primary_gradient_button.dart';
import '../../../providers/age_eligibility_provider.dart';
import '../../../providers/app_providers.dart';
import '../../../providers/peer_safety_providers.dart';
import '../../../providers/sip_providers.dart';
import '../../../services/haptic_service.dart';
import '../../../services/protocol/sip/sip_handshake.dart';
import '../../../utils/snackbar.dart';
import '../providers/handshake_people_providers.dart';
import '../providers/handshake_request_controller.dart';

/// Decline (left) and Accept (right) for [peerNodeId]'s pending request.
///
/// Renders nothing when the account's contact restrictions apply.
class HandshakeConsentActions extends ConsumerWidget {
  const HandshakeConsentActions({super.key, required this.peerNodeId});

  final int peerNodeId;

  /// Minimum height of each action, matching the 48dp target size.
  static const double _minActionHeight = AppTheme.spacing48;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final restricted = ref.watch(
      ageSafetyPolicyProvider.select((p) => p.shouldRestrictUnsolicitedContact),
    );
    if (restricted) return const SizedBox.shrink();

    return Row(
      children: [
        Expanded(
          child: OutlinedButton.icon(
            onPressed: () => _onDecline(ref),
            icon: const Icon(Icons.close),
            label: Text(l10n.sipHubDecline),
            style: OutlinedButton.styleFrom(
              minimumSize: const Size.fromHeight(_minActionHeight),
            ),
          ),
        ),
        const SizedBox(width: AppTheme.spacing8),
        Expanded(
          child: PrimaryGradientButton(
            label: l10n.sipHubAccept,
            icon: Icons.check,
            onPressed: () => _onAccept(context, ref),
          ),
        ),
      ],
    );
  }

  void _onDecline(WidgetRef ref) {
    ref.read(hapticServiceProvider).trigger(HapticType.light);
    ref.read(handshakeRequestControllerProvider).decline(peerNodeId);
  }

  void _onAccept(BuildContext context, WidgetRef ref) {
    final handshake = ref.read(sipHandshakeProvider);
    final state = handshake?.getState(peerNodeId);
    if (state != SipHandshakeState.pendingApproval) {
      // The request expired (or was withdrawn) between render and tap.
      ref.read(hapticServiceProvider).trigger(HapticType.warning);
      showInfoSnackBar(context, context.l10n.handshakeRequestExpiredFeedback);
      return;
    }
    AppLogging.sip(
      'HANDSHAKE_UI: Accept tapped for '
      'peer=0x${peerNodeId.toRadixString(16)}',
    );
    ref.read(hapticServiceProvider).trigger(HapticType.medium);
    ref.read(handshakeRequestLedgerProvider.notifier).markAnswered(peerNodeId);
    ref.read(protocolServiceProvider).acceptSipHandshake(peerNodeId);
    // First contact is marked only on this explicit tap; an inbound frame
    // alone never carries consent.
    ref
        .read(peerSafetyManagerProvider.notifier)
        .markFirstHandshake(peerNodeId, DateTime.now().millisecondsSinceEpoch);
  }
}
