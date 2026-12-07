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

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/constants.dart';
import '../../core/l10n/l10n_extension.dart';
import '../../core/logging.dart';
import '../../core/safety/lifecycle_mixin.dart';
import '../../core/theme.dart';
import '../../core/utils/reduce_motion.dart';
import '../../core/widgets/app_bar_overflow_menu.dart';
import '../../core/widgets/glass_scaffold.dart';
import '../../core/widgets/ico_help_system.dart';
import '../../core/widgets/section_header.dart';
import '../../providers/age_eligibility_provider.dart';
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
  const SipHubScreen({super.key});

  @override
  ConsumerState<SipHubScreen> createState() => _SipHubScreenState();
}

/// Auto-scan interval for background peer discovery.
const Duration _kAutoScanInterval = Duration(seconds: 60);

/// Overflow menu values.
enum _HubMenu { lookForPeople, autoScan, settings, diagnostics, harness, help }

class _SipHubScreenState extends ConsumerState<SipHubScreen>
    with SingleTickerProviderStateMixin, LifecycleSafeMixin<SipHubScreen> {
  bool _scanning = false;
  Timer? _autoScanTimer;
  Timer? _scanTimeoutTimer;
  int _scanStartEpoch = -1;
  String _lastLogSignature = '';

  // Rotates while a scan is in flight (manual or auto-scan tick), unless
  // reduced motion is on.
  late final AnimationController _radarController;

  @override
  void initState() {
    super.initState();
    _radarController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 3),
    );

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      // The user is looking at the people list, so the unseen-people
      // badge is cleared.
      ref.read(newMeshPeerCountProvider.notifier).clear();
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

  // Shows the first-visit Handshake onboarding over the screen, once. The
  // onboarding screen persists the "seen" flag itself before it pops.
  Future<void> _maybeShowHandshakeOnboarding() async {
    if (!mounted) return;
    final settings = await ref.read(settingsServiceProvider.future);
    if (!mounted) return;
    if (settings.handshakeOnboardingSeen) return;
    await Navigator.of(context).push<void>(
      PageRouteBuilder<void>(
        transitionDuration: const Duration(milliseconds: 450),
        pageBuilder: (_, _, _) => const HandshakeOnboardingScreen(),
        transitionsBuilder: (_, animation, _, child) =>
            FadeTransition(opacity: animation, child: child),
      ),
    );
  }

  @override
  void dispose() {
    _radarController.dispose();
    _autoScanTimer?.cancel();
    _scanTimeoutTimer?.cancel();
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
      if (mounted) _performScan(force: false);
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
    AppLogging.sip(
      'SIP_HUB: scan triggered, discovery=${discovery != null} force=$force',
    );
    if (discovery == null) return;

    final outbound = discovery.buildRollcallReq(force: force);
    if (outbound == null) return;

    final protocol = ref.read(protocolServiceProvider);
    protocol.sendSipPacket(outbound.encoded);
    AppLogging.sip(
      'SIP_HUB: ROLLCALL_REQ dispatched ${outbound.encoded.length}B',
    );
    setState(() => _scanning = true);
    if (!shouldReduceMotion(context)) _radarController.repeat();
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
    _radarController.stop();
    _radarController.reset();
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
      case _HubMenu.lookForPeople:
        _onLookForPeople();
      case _HubMenu.autoScan:
        _toggleAutoScan();
      case _HubMenu.settings:
        ref.read(hapticServiceProvider).trigger(HapticType.light);
        Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => const HandshakeSettingsScreen(),
          ),
        );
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
  }) {
    return PopupMenuItem<_HubMenu>(
      value: value,
      enabled: enabled,
      child: ListTile(
        leading: Icon(icon),
        title: Text(label),
        contentPadding: EdgeInsets.zero,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final connected = ref.watch(sipDiscoveryProvider) != null;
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
    final expired = ledger.expiredIncomingAtMs.keys
        .where((id) => !blockedSet.contains(id) && !pendingSet.contains(id))
        .toList(growable: false);
    final unconnectedPeers =
        peers
            .where(
              (p) =>
                  !sessionNodeIds.contains(p.nodeId) &&
                  !blockedSet.contains(p.nodeId) &&
                  !pendingSet.contains(p.nodeId) &&
                  !outgoingSet.contains(p.nodeId),
            )
            .toList()
          ..sort((a, b) => b.lastSeenMs.compareTo(a.lastSeenMs));
    final sharedServices = AppFeatureFlags.isMeshServicesEnabled
        ? ref.watch(meshExplorerServicesProvider)
        : const <MeshExplorerServiceInfo>[];
    final lastSeenByNode = {for (final p in peers) p.nodeId: p.lastSeenMs};

    final hasRequests =
        filteredPendingRequests.isNotEmpty ||
        outgoing.isNotEmpty ||
        expired.isNotEmpty;
    final isEmpty =
        !hasRequests &&
        filteredSessions.isEmpty &&
        unconnectedPeers.isEmpty &&
        sharedServices.isEmpty &&
        blockedNodeIds.isEmpty;

    final reduceMotion = shouldReduceMotion(context);

    // lint-allow: haptic-feedback - keyboard dismissal, not interactive action
    return HelpTourController(
      topicId: 'sip_hub_overview',
      stepKeys: const {},
      child: GestureDetector(
        onTap: () => FocusScope.of(context).unfocus(),
        child: GlassScaffold(
          title: l10n.sipHubTitle,
          actions: [
            IconButton(
              icon: AnimatedBuilder(
                animation: _radarController,
                builder: (context, child) => Transform.rotate(
                  angle: reduceMotion
                      ? 0
                      : _radarController.value * 2 * math.pi,
                  child: child,
                ),
                child: const Icon(Icons.radar),
              ),
              tooltip: _scanning
                  ? l10n.sipScanningIndicator
                  : l10n.sipDiscoveryScanButton,
              onPressed: (!connected || _scanning) ? null : _onLookForPeople,
            ),
            AppBarOverflowMenu<_HubMenu>(
              onSelected: _onMenu,
              itemBuilder: (context) => [
                _menuItem(
                  _HubMenu.lookForPeople,
                  Icons.person_search,
                  l10n.sipDiscoveryScanButton,
                  enabled: connected && !_scanning,
                ),
                _menuItem(
                  _HubMenu.autoScan,
                  autoScanEnabled ? Icons.sync : Icons.sync_disabled,
                  autoScanEnabled
                      ? l10n.handshakeMenuAutoScanOn
                      : l10n.handshakeMenuAutoScanOff,
                ),
                _menuItem(
                  _HubMenu.settings,
                  Icons.settings_outlined,
                  l10n.handshakeSettingsTitle,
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
          slivers: !connected
              ? [
                  const SliverFillRemaining(
                    hasScrollBody: false,
                    child: HandshakeEmptyState(
                      connected: false,
                      scanning: false,
                    ),
                  ),
                ]
              : isEmpty
              ? [
                  SliverFillRemaining(
                    hasScrollBody: false,
                    child: HandshakeEmptyState(
                      connected: true,
                      scanning: _scanning,
                      onLookForPeople: _onLookForPeople,
                    ),
                  ),
                ]
              : [
                  const SliverToBoxAdapter(
                    child: SizedBox(height: AppTheme.spacing8),
                  ),
                  if (hasRequests) ...[
                    _sectionHeader(
                      l10n.handshakeSectionRequests,
                      count:
                          filteredPendingRequests.length +
                          outgoing.length +
                          expired.length,
                    ),
                    _sectionList([
                      for (final id in filteredPendingRequests)
                        HandshakeIncomingRequestRow(
                          key: ValueKey(
                            'in-$id',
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
                          lastSeenMs: lastSeenByNode[session.peerNodeId],
                        ),
                    ]),
                  ],
                  if (unconnectedPeers.isNotEmpty) ...[
                    _sectionHeader(l10n.handshakeSectionPeopleNearby),
                    _sectionList([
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
    );
  }

  static bool _isOutgoingInFlight(SipHandshakeState? state) => switch (state) {
    SipHandshakeState.helloSent ||
    SipHandshakeState.challengeReceived ||
    SipHandshakeState.responseSent ||
    SipHandshakeState.accepted => true,
    _ => false,
  };

  Widget _sectionHeader(String title, {int? count}) {
    return SliverSemantics(
      header: true,
      sliver: SliverPersistentHeader(
        pinned: true,
        delegate: SectionHeaderDelegate(title: title, count: count),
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
      lastSeenMs: peer.lastSeenMs,
      onTap: onTap,
    );
  }
}
