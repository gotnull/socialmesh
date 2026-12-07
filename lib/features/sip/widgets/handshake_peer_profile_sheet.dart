// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

// The one profile for a Handshake person, opened from every list.
//
// Opening it transmits nothing. The only radio actions are the explicit
// buttons: Send Handshake request (through the request controller) and
// Accept (through HandshakeConsentActions).
//
// Layout, top to bottom, in every state: one status line (always the
// same style), one action, one explanation; then what you can do
// together and what they share; then a closing group with Block and
// Technical details.

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/navigation.dart';
import '../../../core/routing/notification_routes.dart';
import '../../../core/theme.dart';
import '../../../core/widgets/app_bottom_sheet.dart';
import '../../../core/widgets/expert_details_expander.dart';
import '../../../core/widgets/info_table.dart';
import '../../../core/widgets/platform_text_scale.dart';
import '../../../core/widgets/primary_gradient_button.dart';
import '../../../core/widgets/section_header.dart';
import '../../../l10n/app_localizations.dart';
import '../../../providers/age_eligibility_provider.dart';
import '../../../providers/app_providers.dart';
import '../../../providers/peer_safety_providers.dart';
import '../../../providers/sip_hub_services_providers.dart';
import '../../../providers/sip_providers.dart';
import '../../../services/haptic_service.dart';
import '../../../services/protocol/sip/sip_constants.dart';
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
      builder: (controller) => FullSystemTextScale(
        child: HandshakePeerProfileSheet(
          nodeId: nodeId,
          scrollController: controller,
        ),
      ),
    );
  }

  static const double _avatarSize = AppTheme.spacing60;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final name = ref.watch(handshakeDisplayNameProvider(nodeId));
    final lastHeardMs = ref.watch(handshakeLastHeardMsProvider(nodeId));
    final peer = _findPeer(ref.watch(sipDiscoveredPeersProvider));
    final view = ref.watch(handshakeRelationshipProvider(nodeId));
    final services = ref.watch(peerServicesFullProvider(nodeId));
    final outcomes = peer == null
        ? const <(String, IconData)>[]
        : _outcomes(l10n, peer);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(
            AppTheme.spacing16,
            0,
            AppTheme.spacing4,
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
                    const SizedBox(height: AppTheme.spacing4),
                    HandshakeLastHeardText(
                      lastSeenMs: lastHeardMs,
                      style: context.bodySmallStyle?.copyWith(
                        color: context.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              // A labelled way out that screen readers reach; the drag
              // handle and the area above the sheet are not enough.
              IconButton(
                icon: const Icon(Icons.close),
                tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
                onPressed: () {
                  ref.read(hapticServiceProvider).trigger(HapticType.light);
                  Navigator.of(context).maybePop();
                },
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
              _StatusLine(view: view),
              _PrimaryAction(nodeId: nodeId, view: view),
              if (outcomes.isNotEmpty) ...[
                const SizedBox(height: AppTheme.spacing24),
                SectionTitle(title: l10n.handshakeTogetherTitle),
                const SizedBox(height: AppTheme.spacing4),
                for (final outcome in outcomes)
                  _TogetherRow(
                    label: outcome.$1,
                    icon: outcome.$2,
                    onTap:
                        view.relationship == HandshakeRelationship.conversation
                        ? () => _openConversation(context, ref, nodeId)
                        : null,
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
              const SizedBox(height: AppTheme.spacing24),
              const Divider(height: 1),
              const SizedBox(height: AppTheme.spacing8),
              if (view.relationship != HandshakeRelationship.blocked)
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: HandshakeBlockButton(peerNodeId: nodeId),
                ),
              ExpertDetailsExpander(
                label: l10n.sipPeerDetailExpertToggle,
                // The list already insets its children.
                horizontalPadding: 0,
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
      if (peer.supportsDmInkV1)
        (l10n.handshakeCapabilitySketch, Icons.draw_outlined),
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

/// Opens the conversation with [nodeId] in place of the profile. Opened
/// from that conversation's title, the profile just closes, so the
/// conversation is never stacked twice.
void _openConversation(BuildContext context, WidgetRef ref, int nodeId) {
  final sessions = ref.read(sipActiveSessionsProvider);
  final navigator = Navigator.of(context);
  for (final session in sessions) {
    if (session.peerNodeId != nodeId) continue;
    ref.read(hapticServiceProvider).trigger(HapticType.light);
    navigator.pop();
    pushRouteUnlessOnTop(
      navigator,
      routeName: sipDmRouteName(session.sessionTag),
      builder: (_) => SipDmScreen(sessionTag: session.sessionTag),
    );
    return;
  }
}

/// The relationship in words, then the time that applies to it. The words
/// are a live region, so a change the user is waiting for (an answer, an
/// expiry) is announced; the time is not, so it never chatters.
class _StatusLine extends StatelessWidget {
  const _StatusLine({required this.view});

  final HandshakeRelationshipView view;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final label = handshakeRelationshipLabel(l10n, view);
    final timing = handshakeRequestTimingLabel(l10n, view);
    if (label == null && timing == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: AppTheme.spacing12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (label != null)
            Semantics(
              liveRegion: true,
              child: Text(
                label,
                style: context.bodyStyle?.copyWith(
                  color: context.textPrimary,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          if (timing != null)
            Text(
              timing,
              style: context.bodyStyle?.copyWith(color: context.textSecondary),
            ),
        ],
      ),
    );
  }
}

/// The primary action for the current relationship state, with one line
/// that explains it.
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
        return const SizedBox.shrink();
      case HandshakeRelationship.connecting:
        return _ActionWithHint(
          action: PrimaryGradientButton(
            label: l10n.handshakeOpenConversation,
            icon: Icons.chat_bubble_outline,
            enabled: false,
          ),
          hints: [l10n.handshakeConnectingHint],
        );
      case HandshakeRelationship.conversation:
        return PrimaryGradientButton(
          label: l10n.handshakeOpenConversation,
          icon: Icons.chat_bubble_outline,
          onPressed: () => _openConversation(context, ref, nodeId),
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
        return _ActionWithHint(
          action: HandshakeWithdrawButton(peerNodeId: nodeId),
          hints: [
            if (view.waitingForAirtime) l10n.handshakeWaitingForAirtimeHint,
            l10n.handshakeWithdrawHintWithWait(
              SipConstants.handshakeCooldownPerPeer.inMinutes,
            ),
          ],
        );
      case HandshakeRelationship.none:
      case HandshakeRelationship.requestExpired:
      case HandshakeRelationship.noAnswer:
      case HandshakeRelationship.declined:
      case HandshakeRelationship.declinedByYou:
      case HandshakeRelationship.withdrawn:
      case HandshakeRelationship.couldNotReach:
      case HandshakeRelationship.didNotFinish:
        return _SendRequestAction(nodeId: nodeId, view: view);
    }
  }
}

/// One action followed by its explanation lines.
class _ActionWithHint extends StatelessWidget {
  const _ActionWithHint({required this.action, required this.hints});

  final Widget action;
  final List<String> hints;

  @override
  Widget build(BuildContext context) {
    final hint = context.bodySmallStyle?.copyWith(color: context.textSecondary);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        action,
        for (final line in hints) ...[
          const SizedBox(height: AppTheme.spacing8),
          Text(line, style: hint),
        ],
      ],
    );
  }
}

/// Withdraw request: a secondary, neutral action. Local only.
class HandshakeWithdrawButton extends ConsumerWidget {
  const HandshakeWithdrawButton({super.key, required this.peerNodeId});

  final int peerNodeId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final name = ref.watch(handshakeDisplayNameProvider(peerNodeId));
    return OutlinedButton.icon(
      onPressed: () {
        ref.read(hapticServiceProvider).trigger(HapticType.light);
        ref.read(handshakeRequestControllerProvider).withdraw(peerNodeId);
      },
      icon: const Icon(Icons.undo),
      label: Text(
        l10n.handshakeWithdraw,
        semanticsLabel: l10n.handshakeWithdrawTo(name),
      ),
      style: OutlinedButton.styleFrom(
        foregroundColor: context.textPrimary,
        side: BorderSide(color: context.border),
        minimumSize: const Size.fromHeight(AppTheme.spacing48),
      ),
    );
  }
}

/// Send Handshake request, or the reason it is not available right now.
/// The button stays in place, disabled, while a reason applies.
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
    if (restricted) return Text(l10n.handshakeRestrictedReason, style: hint);
    if (!ref.watch(meshPrivacyDmAvailableProvider)) {
      return Text(l10n.handshakeRequestsTurnedOff, style: hint);
    }
    final connected = ref.watch(isLinkConnectedProvider);
    final knownBefore =
        ref
            .watch(peerSafetyManagerProvider)
            .value
            ?.firstContactSeenNodeIds
            .contains(nodeId) ??
        false;
    // The fairness reason is the real cause of the wait after a request
    // that failed or went unanswered; after the user's own withdraw or
    // decline the status line already says why.
    final userEnded =
        view.relationship == HandshakeRelationship.withdrawn ||
        view.relationship == HandshakeRelationship.declinedByYou;
    final hints = <String>[
      if (!connected)
        l10n.handshakeNotConnectedStatus
      else if (view.isCoolingDown) ...[
        handshakeCooldownLabel(l10n, view.cooldown),
        if (!userEnded) l10n.handshakeCooldownReason,
      ] else
        l10n.handshakeSendRequestHint,
      if (!knownBefore && view.relationship == HandshakeRelationship.none)
        l10n.handshakeBrandLine,
    ];
    return _ActionWithHint(
      action: PrimaryGradientButton(
        label: knownBefore ? l10n.handshakeStartNew : l10n.handshakeSendRequest,
        icon: Icons.handshake_outlined,
        enabled: connected && !view.isCoolingDown,
        onPressed: () => _send(context, ref),
      ),
      hints: hints,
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
    HandshakeSendOutcome.notConnected => l10n.handshakeNotConnectedStatus,
    HandshakeSendOutcome.coolingDown => l10n.handshakeCooldownReason,
    HandshakeSendOutcome.turnedOff => l10n.handshakeRequestsTurnedOff,
    HandshakeSendOutcome.notAllowed => l10n.handshakeSendNotAllowed,
    HandshakeSendOutcome.unavailable => l10n.handshakeSendUnavailable,
  };
}

/// One thing the two of you can do. Opens the conversation once one
/// exists; before that it is a plain line.
class _TogetherRow extends StatelessWidget {
  const _TogetherRow({required this.label, required this.icon, this.onTap});

  final String label;
  final IconData icon;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final row = ConstrainedBox(
      constraints: BoxConstraints(
        minHeight: onTap == null ? 0 : kMinInteractiveDimension,
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: AppTheme.spacing6),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ExcludeSemantics(
              child: Icon(
                icon,
                size: AppTheme.spacing18,
                color: context.accentColor,
              ),
            ),
            const SizedBox(width: AppTheme.spacing8),
            Expanded(
              child: Text(
                label,
                style: context.bodySecondaryStyle?.copyWith(
                  color: context.textPrimary,
                ),
              ),
            ),
            if (onTap != null)
              ExcludeSemantics(
                child: Icon(Icons.chevron_right, color: context.textTertiary),
              ),
          ],
        ),
      ),
    );
    if (onTap == null) return row;
    return MergeSemantics(
      child: Semantics(
        button: true,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(AppTheme.radius8),
          child: row,
        ),
      ),
    );
  }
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
