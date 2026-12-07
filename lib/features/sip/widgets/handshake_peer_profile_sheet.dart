// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

// The one profile for a Handshake person, opened from every list.
//
// Opening it transmits nothing. The only radio actions are the explicit
// buttons: Send Handshake request (through the request controller) and
// Accept (through HandshakeConsentActions).

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/theme.dart';
import '../../../core/widgets/app_bottom_sheet.dart';
import '../../../core/widgets/expert_details_expander.dart';
import '../../../core/widgets/info_table.dart';
import '../../../core/widgets/primary_gradient_button.dart';
import '../../../core/widgets/section_header.dart';
import '../../../l10n/app_localizations.dart';
import '../../../providers/age_eligibility_provider.dart';
import '../../../providers/peer_safety_providers.dart';
import '../../../providers/sip_hub_services_providers.dart';
import '../../../providers/sip_providers.dart';
import '../../../services/haptic_service.dart';
import '../../../services/protocol/sip/sip_discovery.dart';
import '../../../utils/snackbar.dart';
import '../models/service_presentation.dart';
import '../providers/handshake_people_providers.dart';
import '../providers/handshake_request_controller.dart';
import '../sip_dm_screen.dart';
import 'handshake_block_action.dart';
import 'handshake_consent_actions.dart';
import 'handshake_person_avatar.dart';
import 'handshake_status_text.dart';

/// Profile sheet for the person with node id [nodeId].
class HandshakePeerProfileSheet extends ConsumerWidget {
  const HandshakePeerProfileSheet({
    super.key,
    required this.nodeId,
    required this.scrollController,
  });

  final int nodeId;
  final ScrollController scrollController;

  /// Opens the profile. Reading state only; nothing is sent.
  static Future<void> show(BuildContext context, int nodeId) {
    return AppBottomSheet.showScrollable<void>(
      context: context,
      initialChildSize: 0.9,
      minChildSize: 0.5,
      maxChildSize: 0.95,
      builder: (controller) => HandshakePeerProfileSheet(
        nodeId: nodeId,
        scrollController: controller,
      ),
    );
  }

  static const double _avatarSize = AppTheme.spacing60;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final name = ref.watch(handshakeDisplayNameProvider(nodeId));
    final peer = _findPeer(ref.watch(sipDiscoveredPeersProvider));
    final view = ref.watch(handshakeRelationshipProvider(nodeId));
    final services = ref.watch(peerServicesFullProvider(nodeId));
    final stateLabel = handshakeRelationshipLabel(l10n, view);
    final timeLeftLabel = handshakeRequestTimingLabel(l10n, view);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(
            AppTheme.spacing16,
            0,
            AppTheme.spacing16,
            AppTheme.spacing16,
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              HandshakePersonAvatar(nodeId: nodeId, size: _avatarSize),
              const SizedBox(width: AppTheme.spacing16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Semantics(
                      header: true,
                      child: Text(
                        name,
                        style: context.titleStyle?.copyWith(
                          color: context.textPrimary,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    if (peer != null) ...[
                      const SizedBox(height: AppTheme.spacing4),
                      HandshakeLastHeardText(
                        lastSeenMs: peer.lastSeenMs,
                        style: context.bodySmallStyle?.copyWith(
                          color: context.textSecondary,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: ListView(
            controller: scrollController,
            padding: const EdgeInsets.all(AppTheme.spacing16),
            children: [
              if (stateLabel != null || timeLeftLabel != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: AppTheme.spacing12),
                  child: Wrap(
                    spacing: AppTheme.spacing8,
                    runSpacing: AppTheme.spacing4,
                    children: [
                      if (stateLabel != null)
                        Text(
                          stateLabel,
                          style: context.bodyStyle?.copyWith(
                            color: context.textPrimary,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      if (timeLeftLabel != null)
                        Text(
                          timeLeftLabel,
                          style: context.bodyStyle?.copyWith(
                            color: context.textSecondary,
                          ),
                        ),
                    ],
                  ),
                ),
              _PrimaryAction(nodeId: nodeId, view: view),
              if (peer != null && _outcomes(l10n, peer).isNotEmpty) ...[
                const SizedBox(height: AppTheme.spacing24),
                SectionTitle(title: l10n.handshakeTogetherTitle),
                const SizedBox(height: AppTheme.spacing8),
                Wrap(
                  spacing: AppTheme.spacing16,
                  runSpacing: AppTheme.spacing8,
                  children: [
                    for (final outcome in _outcomes(l10n, peer))
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          ExcludeSemantics(
                            child: Icon(
                              outcome.$2,
                              size: AppTheme.spacing18,
                              color: context.accentColor,
                            ),
                          ),
                          const SizedBox(width: AppTheme.spacing6),
                          Text(
                            outcome.$1,
                            style: context.bodySecondaryStyle?.copyWith(
                              color: context.textPrimary,
                            ),
                          ),
                        ],
                      ),
                  ],
                ),
              ],
              if (services.isNotEmpty) ...[
                const SizedBox(height: AppTheme.spacing24),
                SectionTitle(title: l10n.handshakeSharedByThemTitle),
                const SizedBox(height: AppTheme.spacing8),
                for (final service in services)
                  _SharedServiceRow(
                    presentation: ServicePresentationCatalog.forServiceId(
                      service.descriptor.serviceId,
                      l10n,
                    ),
                  ),
              ],
              if (view.relationship != HandshakeRelationship.blocked) ...[
                const SizedBox(height: AppTheme.spacing16),
                Align(
                  alignment: Alignment.centerLeft,
                  child: HandshakeBlockButton(peerNodeId: nodeId),
                ),
              ],
              const SizedBox(height: AppTheme.spacing8),
              ExpertDetailsExpander(
                label: l10n.sipPeerDetailExpertToggle,
                expandedBuilder: (context) => InfoTable(
                  rows: [
                    InfoTableRow(
                      label: l10n.handshakeTechNodeId,
                      value:
                          '!${nodeId.toRadixString(16).toUpperCase().padLeft(8, '0')}', // lint-allow: hardcoded-string
                    ),
                    if (peer != null) ...[
                      InfoTableRow(
                        label: l10n.sipPeerDetailDeviceClass,
                        value: _deviceClassName(l10n, peer.deviceClass),
                      ),
                      InfoTableRow(
                        label: l10n.handshakeTechCapabilityBits,
                        value: '0x${peer.features.toRadixString(16)}', // lint-allow: hardcoded-string
                      ),
                      InfoTableRow(
                        label: l10n.handshakeTechPacketSizeHint,
                        value:
                            '${peer.mtuHint}', // lint-allow: hardcoded-string
                      ),
                    ],
                    if (services.isNotEmpty)
                      InfoTableRow(
                        label: l10n.handshakeTechServiceIds,
                        value: services
                            .map(
                              (s) =>
                                  '0x${s.descriptor.serviceId.toRadixString(16).padLeft(8, '0')}', // lint-allow: hardcoded-string
                            )
                            .join('\n'),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  SipPeerCapability? _findPeer(List<SipPeerCapability> peers) {
    for (final p in peers) {
      if (p.nodeId == nodeId) return p;
    }
    return null;
  }

  /// Plain outcomes from the person's advertised capability bits.
  static List<(String, IconData)> _outcomes(
    AppLocalizations l10n,
    SipPeerCapability peer,
  ) {
    return [
      if (peer.supportsSip1)
        (l10n.handshakeCapabilityChat, Icons.chat_bubble_outline),
      if (peer.supportsDmInkV1) (l10n.handshakeCapabilitySketch, Icons.draw),
      if (peer.supportsDmPlayV1)
        (l10n.handshakeCapabilityGames, Icons.sports_esports_outlined),
      if (peer.supportsDmSignalV1)
        (l10n.handshakeCapabilityMorseTunes, Icons.music_note_outlined),
    ];
  }

  static String _deviceClassName(AppLocalizations l10n, int code) {
    return switch (code) {
      0 => l10n.sipPeerDetailDeviceUnknown,
      1 => l10n.sipPeerDetailDevicePhone,
      2 => l10n.sipPeerDetailDeviceTablet,
      3 => l10n.sipPeerDetailDeviceDesktop,
      _ => l10n.sipPeerDetailDeviceType(code),
    };
  }
}

/// The primary action for the current relationship state.
class _PrimaryAction extends ConsumerWidget {
  const _PrimaryAction({required this.nodeId, required this.view});

  final int nodeId;
  final HandshakeRelationshipView view;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final hint = context.bodySmallStyle?.copyWith(color: context.textSecondary);

    switch (view.relationship) {
      case HandshakeRelationship.blocked:
      case HandshakeRelationship.connecting:
        return const SizedBox.shrink();
      case HandshakeRelationship.conversation:
        return PrimaryGradientButton(
          label: l10n.handshakeOpenConversation,
          icon: Icons.chat_bubble_outline,
          onPressed: () => _openConversation(context, ref),
        );
      case HandshakeRelationship.requestReceived:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(l10n.sipHubConsentBody, style: hint),
            const SizedBox(height: AppTheme.spacing12),
            HandshakeConsentActions(peerNodeId: nodeId),
          ],
        );
      case HandshakeRelationship.requestSent:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            OutlinedButton.icon(
              onPressed: () {
                ref.read(hapticServiceProvider).trigger(HapticType.light);
                ref.read(handshakeRequestControllerProvider).withdraw(nodeId);
              },
              icon: const Icon(Icons.undo),
              label: Text(l10n.handshakeWithdraw),
              style: OutlinedButton.styleFrom(
                minimumSize: const Size.fromHeight(AppTheme.spacing48),
              ),
            ),
            const SizedBox(height: AppTheme.spacing8),
            Text(l10n.handshakeWithdrawHint, style: hint),
          ],
        );
      case HandshakeRelationship.none:
      case HandshakeRelationship.requestExpired:
      case HandshakeRelationship.noAnswer:
      case HandshakeRelationship.declined:
      case HandshakeRelationship.couldNotReach:
        return _SendRequestAction(nodeId: nodeId, view: view);
    }
  }

  void _openConversation(BuildContext context, WidgetRef ref) {
    final sessions = ref.read(sipActiveSessionsProvider);
    final navigator = Navigator.of(context);
    for (final session in sessions) {
      if (session.peerNodeId != nodeId) continue;
      ref.read(hapticServiceProvider).trigger(HapticType.light);
      navigator.pop();
      navigator.push(
        MaterialPageRoute<void>(
          builder: (_) => SipDmScreen(sessionTag: session.sessionTag),
        ),
      );
      return;
    }
  }
}

/// Send Handshake request, or the reason it is not available right now.
class _SendRequestAction extends ConsumerWidget {
  const _SendRequestAction({required this.nodeId, required this.view});

  final int nodeId;
  final HandshakeRelationshipView view;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final hint = context.bodySmallStyle?.copyWith(color: context.textSecondary);
    final restricted = ref.watch(
      ageSafetyPolicyProvider.select((p) => p.shouldRestrictUnsolicitedContact),
    );
    if (restricted) return const SizedBox.shrink();
    if (!ref.watch(meshPrivacyDmAvailableProvider)) {
      return Text(l10n.handshakeRequestsTurnedOff, style: hint);
    }
    if (view.isCoolingDown) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            handshakeCooldownLabel(l10n, view.cooldown),
            style: context.bodyStyle?.copyWith(color: context.textPrimary),
          ),
          const SizedBox(height: AppTheme.spacing4),
          Text(l10n.handshakeCooldownReason, style: hint),
        ],
      );
    }
    final knownBefore =
        ref
            .watch(peerSafetyManagerProvider)
            .value
            ?.firstContactSeenNodeIds
            .contains(nodeId) ??
        false;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PrimaryGradientButton(
          label: knownBefore
              ? l10n.handshakeStartNew
              : l10n.handshakeSendRequest,
          icon: Icons.handshake_outlined,
          onPressed: () => _send(context, ref),
        ),
        const SizedBox(height: AppTheme.spacing8),
        Text(l10n.handshakeSendRequestHint, style: hint),
      ],
    );
  }

  Future<void> _send(BuildContext context, WidgetRef ref) async {
    ref.read(hapticServiceProvider).trigger(HapticType.medium);
    final l10n = context.l10n;
    final outcome = await ref
        .read(handshakeRequestControllerProvider)
        .send(nodeId);
    if (!context.mounted) return;
    final message = handshakeSendOutcomeMessage(l10n, outcome);
    if (message != null) showInfoSnackBar(context, message);
  }
}

/// Feedback for a send outcome, or null when the on-screen state already
/// says what happened.
String? handshakeSendOutcomeMessage(
  AppLocalizations l10n,
  HandshakeSendOutcome outcome,
) {
  return switch (outcome) {
    HandshakeSendOutcome.sent => null,
    HandshakeSendOutcome.inProgress => null,
    HandshakeSendOutcome.alreadyConnected => null,
    HandshakeSendOutcome.awaitingYourAnswer => null,
    HandshakeSendOutcome.radioBusy => l10n.handshakeSendRadioBusy,
    HandshakeSendOutcome.coolingDown => l10n.handshakeCooldownReason,
    HandshakeSendOutcome.turnedOff => l10n.handshakeRequestsTurnedOff,
    HandshakeSendOutcome.notAllowed => l10n.handshakeSendNotAllowed,
    HandshakeSendOutcome.unavailable => l10n.handshakeSendUnavailable,
  };
}

/// A service the person shares, by catalogued name only.
class _SharedServiceRow extends StatelessWidget {
  const _SharedServiceRow({required this.presentation});

  final ServicePresentation presentation;

  @override
  Widget build(BuildContext context) {
    return MergeSemantics(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: AppTheme.spacing8),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ExcludeSemantics(
              child: Icon(presentation.icon, color: context.accentColor),
            ),
            const SizedBox(width: AppTheme.spacing12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    presentation.title,
                    style: context.bodyStyle?.copyWith(
                      color: context.textPrimary,
                    ),
                  ),
                  Text(
                    presentation.subtitle,
                    style: context.bodySmallStyle?.copyWith(
                      color: context.textTertiary,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
