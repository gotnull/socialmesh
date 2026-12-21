// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

// The Handshake screen: one place for people nearby who also use
// SocialMesh. Sections, in order: Requests, Conversations, People nearby,
// Shared nearby (mesh services flag), Your services (mesh services flag),
// Blocked. Empty sections are hidden.
//
// Tapping a person opens their profile and never transmits. Requests go
// out only from explicit buttons, through HandshakeRequestController.
// Scanning is airtime-aware: periodic ticks honour the discovery engine's
// soft gates and jitter, and only explicit taps force a send.
//
// The radio counts as connected only through isLinkConnectedProvider.
// Without a radio, every list stays readable and every send control is
// disabled, with a status line saying why.

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/constants.dart';
import '../../core/l10n/l10n_extension.dart';
import '../../core/logging.dart';
import '../../core/safety/lifecycle_mixin.dart';
import '../../core/theme.dart';
import '../../core/widgets/app_bar_overflow_menu.dart';
import '../../core/widgets/glass_scaffold.dart';
import '../../core/widgets/ico_help_system.dart';
import '../../core/widgets/list_detail_panes.dart';
import '../../core/widgets/platform_text_scale.dart';
import '../../core/widgets/section_header.dart';
import '../../providers/age_eligibility_provider.dart';
import '../../providers/app_lifecycle_provider.dart';
import '../../providers/app_providers.dart';
import '../../providers/help_providers.dart';
import '../../providers/mesh_explorer_providers.dart';
import '../../providers/peer_safety_providers.dart';
import '../../providers/sip_providers.dart';
import '../../services/haptic_service.dart';
import '../../services/protocol/sip/sip_discovery.dart';
import '../../services/protocol/sip/sip_handshake.dart';
import '../../utils/snackbar.dart';
import '../mrrp_harness/mrrp_harness_home_screen.dart';
import 'onboarding/handshake_onboarding_screen.dart';
import 'providers/handshake_people_providers.dart';
import 'screens/handshake_settings_screen.dart';
import 'widgets/handshake_blocked_section.dart';
import 'widgets/handshake_conversation_tile.dart';
import 'widgets/handshake_diagnostics_sheet.dart';
import 'widgets/handshake_empty_state.dart';
import 'widgets/handshake_peer_profile_sheet.dart';
import 'widgets/handshake_person_tile.dart';
import 'widgets/handshake_request_rows.dart';
import 'widgets/handshake_shared_nearby_section.dart';
import 'widgets/handshake_status_text.dart';
import 'widgets/sip_hub_your_services_section.dart';

/// The Handshake screen.
///
/// Reached from the drawer and from Handshake notifications; the route
/// usage in main.dart relies on this class name.
class SipHubScreen extends ConsumerStatefulWidget {
  const SipHubScreen({super.key, this.openedFromRequest = false});

  /// Opened by tapping a request notification. The first-visit
  /// introduction then waits for a later visit, so the request is answered
  /// before it lapses.
  final bool openedFromRequest;

  @override
  ConsumerState<SipHubScreen> createState() => _SipHubScreenState();
}

/// Auto-scan interval for background peer discovery.
const Duration _kAutoScanInterval = Duration(seconds: 60);

/// Overflow menu values. Look for people is the app bar action, so it is
/// not repeated here.
enum _HubMenu { autoScan, settings, howItWorks, diagnostics, harness, help }

class _SipHubScreenState extends ConsumerState<SipHubScreen>
    with LifecycleSafeMixin<SipHubScreen> {
  bool _scanning = false;
  Timer? _autoScanTimer;
  Timer? _scanTimeoutTimer;
  int _scanStartEpoch = -1;
  String _lastLogSignature = '';

  /// When the current scan started, for counting who answered it.
  int _scanStartedAtMs = 0;

  /// The current scan came from an explicit tap, so its result is told
  /// to the user. Automatic scans stay quiet.
  bool _reportScanResult = false;

  /// The hub is the screen in front and the app is in the foreground, as
  /// of the last build. Automatic scans and the unseen-people badge wait
  /// while anything covers it.
  bool _showing = true;

  /// Counts this screen as an open Handshake screen, so a newly found
  /// person is not also announced by notification.
  late final HandshakeScreensOpen _screensOpen;

  @override
  void initState() {
    super.initState();
    // Provider state cannot change while the tree builds or tears down.
    _screensOpen = ref.read(handshakeScreensOpenProvider.notifier);
    Future.microtask(_screensOpen.opened);

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _maybeShowHandshakeOnboarding();
    });

    // Restore persisted auto-scan state after the first frame so that
    // providers are available.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final autoScan = ref.read(sipAutoScanProvider);
      if (autoScan) {
        _startAutoScanTimer();
        // Screen-restore scan is not user-initiated, so force=false lets
        // the resume-suppression window do its job. The periodic timer
        // picks up within 60s.
        _performScan(force: false);
      }
    });
  }

  // Shows the first-visit introduction once, never over a pending request.
  // The introduction writes the seen flag itself on any exit.
  Future<void> _maybeShowHandshakeOnboarding() async {
    if (!mounted) return;
    final settings = await ref.read(settingsServiceProvider.future);
    if (!mounted) return;
    final offer = shouldOfferHandshakeOnboarding(
      seen: settings.handshakeOnboardingSeen,
      requestPending: ref.read(sipPendingHandshakeProvider).isNotEmpty,
      openedFromRequest: widget.openedFromRequest,
    );
    if (!offer) return;
    await HandshakeOnboardingScreen.open(context, ref, firstVisit: true);
  }

  @override
  void dispose() {
    _autoScanTimer?.cancel();
    _scanTimeoutTimer?.cancel();
    Future.microtask(_screensOpen.closed);
    super.dispose();
  }

  void _toggleAutoScan() {
    final l10n = context.l10n;
    ref.read(hapticServiceProvider).trigger(HapticType.light);
    final nowEnabled = !ref.read(sipAutoScanProvider);
    ref.read(sipAutoScanProvider.notifier).setEnabled(nowEnabled);
    if (nowEnabled) {
      // Turning on fires one user-initiated scan and arms the periodic
      // timer; later ticks use force=false.
      _performScan(force: true);
      _startAutoScanTimer();
      showSuccessSnackBar(context, l10n.sipAutoScanEnabled);
    } else {
      _autoScanTimer?.cancel();
      _autoScanTimer = null;
      showInfoSnackBar(context, l10n.sipAutoScanDisabled);
    }
  }

  void _startAutoScanTimer() {
    _autoScanTimer?.cancel();
    _autoScanTimer = Timer.periodic(_kAutoScanInterval, (_) {
      // Periodic ticks must not force: force bypasses the resume-
      // suppression window and the cooldown jitter, which exist to keep
      // automatic emissions airtime-clean and to stop a populated mesh of
      // auto-scanning devices sending their requests on the same instant.
      // A tick while the hub is covered or the app is in the background
      // is skipped; the saved preference and the timer stay.
      if (mounted && _showing) _performScan(force: false);
    });
  }

  void _onLookForPeople() {
    ref.read(hapticServiceProvider).trigger(HapticType.light);
    // Explicit taps bypass the cooldown and resume suppression so the
    // request goes out promptly. The hard byte budget still applies.
    _performScan(force: true);
  }

  void _performScan({required bool force}) {
    final discovery = ref.read(sipDiscoveryProvider);
    final connected = ref.read(isLinkConnectedProvider);
    AppLogging.sip(
      'SIP_HUB: scan triggered, discovery=${discovery != null} '
      'connected=$connected force=$force',
    );
    if (discovery == null || !connected) return;

    final outbound = discovery.buildRollcallReq(force: force);
    if (outbound == null) {
      // Held by the airtime budget. Only a tap is told; an automatic tick
      // simply tries again later.
      if (force) showInfoSnackBar(context, context.l10n.handshakeScanRadioBusy);
      return;
    }

    final protocol = ref.read(protocolServiceProvider);
    protocol.sendSipPacket(outbound.encoded);
    AppLogging.sip(
      'SIP_HUB: ROLLCALL_REQ dispatched ${outbound.encoded.length}B',
    );
    setState(() => _scanning = true);
    _scanStartedAtMs = DateTime.now().millisecondsSinceEpoch;
    _reportScanResult = force;
    // Record epoch at scan start; stop scanning when it bumps (peers arrive).
    _scanStartEpoch = ref.read(sipPeerCacheEpochProvider);
    // Follow the discovery engine's real scan window rather than a fixed
    // timeout, plus a grace period for the last replies to arrive.
    _scanTimeoutTimer?.cancel();
    _scanTimeoutTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      final d = ref.read(sipDiscoveryProvider);
      if (d == null || !d.isInScanWindow) {
        _scanTimeoutTimer?.cancel();
        Future.delayed(const Duration(seconds: 5), () {
          if (mounted && _scanning) _stopScan();
        });
      }
    });
  }

  void _stopScan() {
    if (!_scanning) return;
    setState(() => _scanning = false);
    if (!_reportScanResult) return;
    _reportScanResult = false;
    final l10n = context.l10n;
    final found = ref
        .read(sipDiscoveredPeersProvider)
        .where((p) => p.lastSeenMs >= _scanStartedAtMs)
        .length;
    showInfoSnackBar(
      context,
      found > 0 ? l10n.handshakeScanFound(found) : l10n.handshakeScanNoneFound,
    );
  }

  /// Called from build: stops the scan indicator once people arrive.
  void _checkScanComplete(int currentEpoch) {
    if (_scanning && currentEpoch > _scanStartEpoch) {
      _scanTimeoutTimer?.cancel();
      Future.delayed(const Duration(milliseconds: 500), () {
        if (mounted) _stopScan();
      });
    }
  }

  void _openProfile(int nodeId) {
    ref.read(hapticServiceProvider).trigger(HapticType.light);
    HandshakePeerProfileSheet.show(context, nodeId);
  }

  void _onMenu(_HubMenu value) {
    switch (value) {
      case _HubMenu.autoScan:
        _toggleAutoScan();
      case _HubMenu.settings:
        ref.read(hapticServiceProvider).trigger(HapticType.light);
        Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => const HandshakeSettingsScreen(),
          ),
        );
      case _HubMenu.howItWorks:
        ref.read(hapticServiceProvider).trigger(HapticType.light);
        unawaited(HandshakeOnboardingScreen.open(context, ref));
      case _HubMenu.diagnostics:
        ref.read(hapticServiceProvider).trigger(HapticType.light);
        HandshakeDiagnosticsSheet.show(context);
      case _HubMenu.harness:
        ref.read(hapticServiceProvider).trigger(HapticType.light);
        Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => const MrrpHarnessHomeScreen(),
          ),
        );
      case _HubMenu.help:
        ref.read(helpProvider.notifier).startTour('sip_hub_overview');
    }
  }

  PopupMenuItem<_HubMenu> _menuItem(
    _HubMenu value,
    IconData icon,
    String label, {
    bool enabled = true,
    String? semanticsLabel,
  }) {
    return PopupMenuItem<_HubMenu>(
      value: value,
      enabled: enabled,
      child: ListTile(
        leading: Icon(icon),
        title: Text(label, semanticsLabel: semanticsLabel),
        contentPadding: EdgeInsets.zero,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final available = ref.watch(sipDiscoveryProvider) != null;
    final connected = available && ref.watch(isLinkConnectedProvider);
    // Rebuilt when another screen or sheet covers or uncovers the hub and
    // when the app moves to or from the background.
    _showing = listScreenShowing(context) && ref.watch(appLifecycleProvider);
    // People found while the user is looking at the list are seen; those
    // found while it is covered stay unseen until it shows again.
    final unseen = ref.watch(newMeshPeerCountProvider);
    if (_showing && unseen > 0) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _showing) {
          ref.read(newMeshPeerCountProvider.notifier).clear();
        }
      });
    }
    final peers = ref.watch(sipDiscoveredPeersProvider);
    final sessions = ref.watch(sipActiveSessionsProvider);
    final peerEpoch = ref.watch(sipPeerCacheEpochProvider);
    final autoScanEnabled = ref.watch(sipAutoScanProvider);
    final pendingRequestNodeIds = ref.watch(sipPendingHandshakeProvider);
    final ledger = ref.watch(handshakeRequestLedgerProvider);
    ref.watch(sipHandshakeEpochProvider);
    final handshake = ref.watch(sipHandshakeProvider);

    if (_scanning) _checkScanComplete(peerEpoch);

    final sig =
        '${peers.length}|${sessions.length}|${pendingRequestNodeIds.length}'; // lint-allow: hardcoded-string
    if (sig != _lastLogSignature) {
      _lastLogSignature = sig;
      AppLogging.sip(
        'SIP_HUB: build - connected=$connected, peers=${peers.length}, '
        'sessions=${sessions.length}, '
        'pendingRequests=${pendingRequestNodeIds.length}', // lint-allow: hardcoded-string
      );
    }

    // Blocked people are hidden from every active list and appear only in
    // the collapsed Blocked section. Pure render filter: no protocol or
    // session state changes here.
    final blockedNodeIds = ref.watch(blockedPeerNodeIdsProvider);
    final blockedSet = blockedNodeIds.toSet();
    final restricted = ref.watch(
      ageSafetyPolicyProvider.select((p) => p.shouldRestrictUnsolicitedContact),
    );
    final filteredPendingRequests = restricted
        ? const <int>[]
        : pendingRequestNodeIds
              .where((id) => !blockedSet.contains(id))
              .toList(growable: false);
    final filteredSessions = sessions
        .where((s) => !blockedSet.contains(s.peerNodeId))
        .toList(growable: false);
    final sessionNodeIds = filteredSessions.map((s) => s.peerNodeId).toSet();
    final pendingSet = filteredPendingRequests.toSet();
    final outgoing = ledger.outgoingSentAtMs.keys
        .where(
          (id) =>
              !blockedSet.contains(id) &&
              !sessionNodeIds.contains(id) &&
              _isOutgoingInFlight(handshake?.getState(id)),
        )
        .toList(growable: false);
    final outgoingSet = outgoing.toSet();
    // Requests the user accepted that are still connecting keep their row
    // until the conversation exists or the connection fails.
    final accepted = ledger.acceptedAtMs.keys
        .where(
          (id) =>
              !blockedSet.contains(id) &&
              !sessionNodeIds.contains(id) &&
              !pendingSet.contains(id) &&
              !outgoingSet.contains(id),
        )
        .toList(growable: false);
    final acceptedSet = accepted.toSet();
    final expired = restricted
        ? const <int>[]
        : ledger.expiredIncomingAtMs.keys
              .where(
                (id) => !blockedSet.contains(id) && !pendingSet.contains(id),
              )
              .toList(growable: false);
    final unconnectedPeers =
        peers
            .where(
              (p) =>
                  !sessionNodeIds.contains(p.nodeId) &&
                  !blockedSet.contains(p.nodeId) &&
                  !pendingSet.contains(p.nodeId) &&
                  !outgoingSet.contains(p.nodeId) &&
                  !acceptedSet.contains(p.nodeId),
            )
            .toList()
          ..sort((a, b) => b.lastSeenMs.compareTo(a.lastSeenMs));
    final sharedServices = ref.watch(meshExplorerServicesProvider);

    final hasRequests =
        filteredPendingRequests.isNotEmpty ||
        accepted.isNotEmpty ||
        outgoing.isNotEmpty ||
        expired.isNotEmpty;
    final isEmpty =
        !hasRequests &&
        filteredSessions.isEmpty &&
        unconnectedPeers.isEmpty &&
        sharedServices.isEmpty &&
        blockedNodeIds.isEmpty;

    // Live requests only: an expired row is not something to answer.
    final actionableRequests = filteredPendingRequests.length + outgoing.length;
    // A status line above the lists: why sending is off, or that a look
    // for people is under way. Announced when it changes.
    final statusLine = !connected
        ? l10n.handshakeNotConnectedStatus
        : _scanning
        ? l10n.sipScanningIndicator
        : null;

    // lint-allow: haptic-feedback - keyboard dismissal, not interactive action
    return FullSystemTextScale(
      child: HelpTourController(
        topicId: 'sip_hub_overview',
        stepKeys: const {},
        child: GestureDetector(
          onTap: () => FocusScope.of(context).unfocus(),
          child: GlassScaffold(
            title: l10n.sipHubTitle,
            actions: [
              IconButton(
                icon: const Icon(Icons.person_search),
                tooltip: _scanning
                    ? l10n.sipScanningIndicator
                    : l10n.sipDiscoveryScanButton,
                onPressed: (!connected || _scanning) ? null : _onLookForPeople,
              ),
              AppBarOverflowMenu<_HubMenu>(
                onSelected: _onMenu,
                itemBuilder: (context) => [
                  // A short label so it stays on one line; the screen
                  // reader hears the full sentence.
                  _menuItem(
                    _HubMenu.autoScan,
                    autoScanEnabled ? Icons.sync : Icons.sync_disabled,
                    autoScanEnabled
                        ? l10n.handshakeMenuAutoLookOn
                        : l10n.handshakeMenuAutoLookOff,
                    semanticsLabel: autoScanEnabled
                        ? l10n.handshakeMenuAutoScanOn
                        : l10n.handshakeMenuAutoScanOff,
                  ),
                  _menuItem(
                    _HubMenu.settings,
                    Icons.settings_outlined,
                    l10n.handshakeSettingsTitle,
                  ),
                  _menuItem(
                    _HubMenu.howItWorks,
                    Icons.info_outline,
                    l10n.handshakeOnboardingReplayMenu,
                  ),
                  if (kDebugMode)
                    _menuItem(
                      _HubMenu.diagnostics,
                      Icons.analytics_outlined,
                      l10n.handshakeDiagnosticsTitle,
                    ),
                  if (AppFeatureFlags.isMrrpHarnessEnabled)
                    _menuItem(
                      _HubMenu.harness,
                      Icons.hub,
                      l10n.mrrpHarnessDrawerLabel,
                    ),
                  const PopupMenuDivider(),
                  _menuItem(_HubMenu.help, Icons.help_outline, l10n.sipHubHelp),
                ],
              ),
            ],
            slivers: isEmpty
                ? [
                    SliverFillRemaining(
                      hasScrollBody: false,
                      child: HandshakeEmptyState(
                        connected: connected,
                        scanning: _scanning,
                        onLookForPeople: _onLookForPeople,
                      ),
                    ),
                  ]
                : [
                    const SliverToBoxAdapter(
                      child: SizedBox(height: AppTheme.spacing8),
                    ),
                    if (statusLine != null)
                      SliverPadding(
                        padding: const EdgeInsets.fromLTRB(
                          AppTheme.spacing16,
                          0,
                          AppTheme.spacing16,
                          AppTheme.spacing8,
                        ),
                        sliver: SliverToBoxAdapter(
                          child: Semantics(
                            liveRegion: true,
                            child: Text(
                              statusLine,
                              style: context.bodyStyle?.copyWith(
                                color: context.textSecondary,
                              ),
                            ),
                          ),
                        ),
                      ),
                    if (hasRequests) ...[
                      _sectionHeader(
                        l10n.handshakeSectionRequests,
                        count: actionableRequests > 0
                            ? actionableRequests
                            : null,
                      ),
                      _sectionList([
                        for (final id in filteredPendingRequests)
                          HandshakeIncomingRequestRow(
                            key: ValueKey(
                              'in-$id',
                            ), // lint-allow: hardcoded-string
                            peerNodeId: id,
                            emphasiseAccept:
                                filteredPendingRequests.length == 1,
                          ),
                        // Where the request was: the same person, now
                        // reading "Connecting".
                        for (final id in accepted)
                          HandshakeOutgoingRequestRow(
                            key: ValueKey(
                              'acc-$id',
                            ), // lint-allow: hardcoded-string
                            peerNodeId: id,
                          ),
                        for (final id in outgoing)
                          HandshakeOutgoingRequestRow(
                            key: ValueKey(
                              'out-$id',
                            ), // lint-allow: hardcoded-string
                            peerNodeId: id,
                          ),
                        for (final id in expired)
                          HandshakeExpiredRequestRow(
                            key: ValueKey(
                              'exp-$id',
                            ), // lint-allow: hardcoded-string
                            peerNodeId: id,
                          ),
                      ]),
                    ],
                    if (filteredSessions.isNotEmpty) ...[
                      _sectionHeader(l10n.sipHubSectionConversations),
                      _sectionList([
                        for (final session in filteredSessions)
                          HandshakeConversationTile(
                            key: ValueKey(session.sessionTag),
                            session: session,
                          ),
                      ]),
                    ],
                    if (unconnectedPeers.isNotEmpty) ...[
                      _sectionHeader(l10n.handshakeSectionPeopleNearby),
                      _sectionList([
                        // Until there is a request or a conversation, say
                        // what a row leads to.
                        if (!hasRequests && filteredSessions.isEmpty)
                          Padding(
                            padding: const EdgeInsets.only(
                              bottom: AppTheme.spacing8,
                            ),
                            child: Text(
                              l10n.handshakePeopleNearbyHint,
                              style: context.bodySmallStyle?.copyWith(
                                color: context.textSecondary,
                              ),
                            ),
                          ),
                        for (final peer in unconnectedPeers)
                          _PersonNearbyTile(
                            key: ValueKey(peer.nodeId),
                            peer: peer,
                            onTap: () => _openProfile(peer.nodeId),
                          ),
                      ]),
                    ],
                    if (sharedServices.isNotEmpty) ...[
                      _sectionHeader(l10n.handshakeSectionSharedNearby),
                      _sectionList([
                        for (final service in sharedServices)
                          HandshakeSharedServiceCard(service: service),
                      ]),
                    ],
                    ...buildYourServicesSlivers(context, ref),
                    if (blockedNodeIds.isNotEmpty)
                      SliverPadding(
                        padding: const EdgeInsets.fromLTRB(
                          AppTheme.spacing16,
                          AppTheme.spacing12,
                          AppTheme.spacing16,
                          0,
                        ),
                        sliver: SliverToBoxAdapter(
                          child: HandshakeBlockedSection(
                            blockedPeerNodeIds: blockedNodeIds,
                          ),
                        ),
                      ),
                    SliverToBoxAdapter(
                      child: SizedBox(
                        height:
                            MediaQuery.of(context).padding.bottom +
                            AppTheme.spacing16,
                      ),
                    ),
                  ],
          ),
        ),
      ),
    );
  }

  static bool _isOutgoingInFlight(SipHandshakeState? state) => switch (state) {
    SipHandshakeState.helloSent ||
    SipHandshakeState.challengeReceived ||
    SipHandshakeState.responseSent ||
    SipHandshakeState.accepted => true,
    _ => false,
  };

  // Not pinned: a pinned header has a fixed height, and these must grow
  // and wrap at the largest text sizes.
  Widget _sectionHeader(String title, {int? count}) {
    return SliverToBoxAdapter(
      child: Semantics(
        header: true,
        child: SectionHeader(title: title, count: count),
      ),
    );
  }

  Widget _sectionList(List<Widget> children) {
    return SliverPadding(
      padding: const EdgeInsets.symmetric(horizontal: AppTheme.spacing16),
      sliver: SliverList.list(children: children),
    );
  }
}

/// A person heard nearby who also uses SocialMesh.
class _PersonNearbyTile extends ConsumerWidget {
  const _PersonNearbyTile({super.key, required this.peer, required this.onTap});

  final SipPeerCapability peer;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final view = ref.watch(handshakeRelationshipProvider(peer.nodeId));
    final state = handshakeRelationshipLabel(l10n, view);
    return HandshakePersonTile(
      nodeId: peer.nodeId,
      statusLines: [
        ?state,
        if (view.isCoolingDown) handshakeCooldownLabel(l10n, view.cooldown),
      ],
      showLastHeard: true,
      onTap: onTap,
    );
  }
}
