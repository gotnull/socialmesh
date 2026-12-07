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
/// Renders nothing when the account's contact restrictions apply. Accept
/// needs a connected radio; Decline transmits nothing and always works.
class HandshakeConsentActions extends ConsumerWidget {
  const HandshakeConsentActions({
    super.key,
    required this.peerNodeId,
    this.emphasiseAccept = true,
  });

  final int peerNodeId;

  /// Gradient Accept. False when several requests are listed, so the list
  /// does not stack a primary button on every row.
  final bool emphasiseAccept;

  /// Minimum height of each action, matching the 48dp target size.
  static const double _minActionHeight = AppTheme.spacing48;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final restricted = ref.watch(
      ageSafetyPolicyProvider.select((p) => p.shouldRestrictUnsolicitedContact),
    );
    if (restricted) return const SizedBox.shrink();
    final connected = ref.watch(isLinkConnectedProvider);
    final name = ref.watch(handshakeDisplayNameProvider(peerNodeId));
    // The one Accept tap handler; both Accept styles use it.
    final onAccept = connected ? () => _onAccept(context, ref) : null;
    final outlined = OutlinedButton.styleFrom(
      foregroundColor: context.accentTextColor,
      minimumSize: const Size.fromHeight(_minActionHeight),
    );

    final decline = OutlinedButton.icon(
      onPressed: () => _onDecline(ref),
      icon: const Icon(Icons.close),
      label: Text(
        l10n.sipHubDecline,
        semanticsLabel: l10n.handshakeDeclineFrom(name),
      ),
      style: outlined.copyWith(
        foregroundColor: WidgetStatePropertyAll(context.textPrimary),
        side: WidgetStatePropertyAll(BorderSide(color: context.border)),
      ),
    );
    final accept = emphasiseAccept
        ? PrimaryGradientButton(
            label: l10n.sipHubAccept,
            semanticLabel: l10n.handshakeAcceptFrom(name),
            icon: Icons.check,
            onPressed: onAccept,
          )
        : OutlinedButton.icon(
            onPressed: onAccept,
            icon: const Icon(Icons.check),
            label: Text(
              l10n.sipHubAccept,
              semanticsLabel: l10n.handshakeAcceptFrom(name),
            ),
            style: outlined,
          );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Stacked at large text sizes, where two buttons side by side
        // would leave each label a few characters wide.
        if (MediaQuery.textScalerOf(context).scale(1) > _stackAboveScale) ...[
          accept,
          const SizedBox(height: AppTheme.spacing8),
          decline,
        ] else
          Row(
            children: [
              Expanded(child: decline),
              const SizedBox(width: AppTheme.spacing8),
              Expanded(child: accept),
            ],
          ),
        if (!connected) ...[
          const SizedBox(height: AppTheme.spacing8),
          Text(
            l10n.handshakeNotConnectedStatus,
            style: context.bodySmallStyle?.copyWith(
              color: context.textSecondary,
            ),
          ),
        ],
      ],
    );
  }

  /// Text scale above which Accept and Decline stack vertically.
  static const double _stackAboveScale = 1.5;

  void _onDecline(WidgetRef ref) {
    ref.read(hapticServiceProvider).trigger(HapticType.light);
    ref.read(handshakeRequestControllerProvider).decline(peerNodeId);
  }

  void _onAccept(BuildContext context, WidgetRef ref) {
    final handshake = ref.read(sipHandshakeProvider);
    final state = handshake?.getState(peerNodeId);
    if (state != SipHandshakeState.pendingApproval) {
      // The request expired (or was withdrawn) between render and tap.
      // The user can still ask them with their own request.
      ref.read(hapticServiceProvider).trigger(HapticType.warning);
      final l10n = context.l10n;
      final controller = ref.read(handshakeRequestControllerProvider);
      showActionSnackBar(
        context,
        l10n.handshakeRequestExpiredFeedback,
        actionLabel: l10n.handshakeSendThemRequest,
        onAction: () => controller.send(peerNodeId),
      );
      return;
    }
    AppLogging.sip(
      'HANDSHAKE_UI: Accept tapped for '
      'peer=0x${peerNodeId.toRadixString(16)}',
    );
    ref.read(hapticServiceProvider).trigger(HapticType.medium);
    ref.read(handshakeRequestLedgerProvider.notifier).markAccepted(peerNodeId);
    ref.read(protocolServiceProvider).acceptSipHandshake(peerNodeId);
    // First contact is marked only on this explicit tap; an inbound frame
    // alone never carries consent.
    ref
        .read(peerSafetyManagerProvider.notifier)
        .markFirstHandshake(peerNodeId, DateTime.now().millisecondsSinceEpoch);
  }
}
