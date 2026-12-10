// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

// NodeDex Detail Screen - full node profile view.
//
// Displays the complete NodeDex profile for a single discovered node:
// - Large sigil display with procedural identity
// - Inferred personality trait with confidence
// - Discovery statistics (first seen, last seen, encounters, range)
// - Encounter history timeline
// - Region map (regions where this node has been observed)
// - Social tag selector
// - User note editor
// - Co-seen nodes (constellation connections)
//
// This screen is read-only for derived data (sigil, trait, stats)
// and editable for user-owned data (social tag, note).

import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../utils/time_format.dart';
import '../../../utils/timestamp_validation.dart';

import '../../../providers/accessibility_providers.dart';

import '../../../core/constants.dart';
import '../../../core/logging.dart';
import '../../../core/routing/notification_routes.dart';
import '../../../utils/snackbar.dart';
import '../../../core/l10n/l10n_extension.dart';
import '../../../core/safety/lifecycle_mixin.dart';
import '../../../core/theme.dart';
import '../../../core/widgets/app_bar_overflow_menu.dart';
import '../../../core/widgets/app_bottom_sheet.dart';
import '../../../core/widgets/info_table.dart';

import '../../../core/widgets/glass_scaffold.dart';
import '../../../core/widgets/ico_help_system.dart';
import '../../../core/widgets/status_banner.dart';
import '../../../models/mesh_models.dart';
import '../../../core/units/distance_format.dart';
import '../../../providers/app_providers.dart';

import '../../nodeboard/widgets/nodeboard_node_card.dart';
import '../../nodes/node_display_name_resolver.dart';
import '../../pet/widgets/pet_companion_card.dart';

import '../../../services/protocol/sip/mrrp_types.dart';

import '../models/nodedex_entry.dart';
import '../models/sigil_evolution.dart';
import '../node_constellation/node_constellation_screen.dart';
import '../providers/node_groups_provider.dart';
import '../providers/nodedex_providers.dart';
import '../services/patina_score.dart';

import '../services/trait_engine.dart';
import '../services/trust_score.dart';
import '../widgets/coseen_network_card.dart';
import '../widgets/edge_detail_sheet.dart';
import '../widgets/animated_sigil_container.dart';
import '../widgets/field_note_widget.dart';
import '../widgets/identity_overlay_painter.dart';
import '../widgets/observation_timeline.dart';
import '../widgets/node_activity_timeline.dart';
import '../widgets/node_groups_card.dart';
import '../widgets/node_summary_card.dart';
import '../widgets/patina_stamp.dart';
import '../widgets/radio_compatibility_card.dart';
import '../../../core/widgets/section_header.dart';
import '../widgets/nodedex_card.dart';
import '../widgets/section_info_button.dart';
import '../widgets/node_note_edit_sheet.dart';
import '../widgets/sigil_card_sheet.dart';
import '../widgets/sigil_painter.dart';
import '../widgets/reticulum_activity_badge.dart';
import '../widgets/trait_badge.dart';
import '../widgets/trust_indicator.dart';

/// Detail screen for a single NodeDex entry.
///
/// Shows the complete profile of a discovered node including its
/// procedural identity, inferred trait, encounter history, and
/// user-assigned metadata.
/// The full-screen route for [nodeNum]'s NodeDex page, tagged so the detail
/// pane beside the NodeDex list never shows the same node underneath.
Route<void> nodeDexDetailRoute(int nodeNum) => MaterialPageRoute<void>(
  settings: RouteSettings(name: nodeDexDetailRouteName(nodeNum)),
  builder: (_) => NodeDexDetailScreen(nodeNum: nodeNum),
);

class NodeDexDetailScreen extends ConsumerStatefulWidget {
  /// The node number to display.
  final int nodeNum;

  /// True when shown in the detail pane beside the NodeDex list rather than
  /// as its own route: no back button, which would close NodeDex itself.
  final bool inPane;

  const NodeDexDetailScreen({
    super.key,
    required this.nodeNum,
    this.inPane = false,
  });

  @override
  ConsumerState<NodeDexDetailScreen> createState() =>
      _NodeDexDetailScreenState();
}

class _NodeDexDetailScreenState extends ConsumerState<NodeDexDetailScreen>
    with LifecycleSafeMixin<NodeDexDetailScreen> {
  // Tracks whether the self-presentation log has already fired for this screen
  // instance so the message only surfaces once per open, not on every rebuild.
  bool _loggedSelfPresentation = false;

  @override
  void initState() {
    super.initState();
    AppLogging.nodeDex(
      'Detail screen opened for node ${widget.nodeNum} '
      '(!${widget.nodeNum.toRadixString(16).toUpperCase()})',
    );
  }

  @override
  void dispose() {
    AppLogging.nodeDex('Detail screen disposed for node ${widget.nodeNum}');
    super.dispose();
  }

  Future<void> _forgetNode(String displayName) async {
    final l10n = context.l10n;
    final notifier = ref.read(nodeDexProvider.notifier);
    final confirmed = await AppBottomSheet.showDeletionConfirm(
      context: context,
      title: l10n.nodedexForgetTitle(displayName),
      intro: l10n.nodedexForgetIntro,
      deletesTitle: l10n.settingsDeletionDeletesHeading,
      deletes: [
        l10n.nodedexForgetDeletesHistory,
        l10n.nodedexForgetDeletesPresence,
        l10n.nodedexForgetDeletesYours,
      ],
      keepsTitle: l10n.settingsDeletionKeepsHeading,
      keeps: [l10n.nodedexForgetKeeps],
      confirmLabel: l10n.nodedexForgetConfirm,
      cancelLabel: l10n.commonCancel,
    );
    if (confirmed != true || !mounted) return;
    try {
      await notifier.forgetNode(widget.nodeNum);
      ref.invalidate(nodeGroupsProvider);
      if (!mounted) return;
      showSuccessSnackBar(context, l10n.nodedexForgetDone);
      safeNavigatorPop();
    } catch (e) {
      AppLogging.nodeDex('Forget node ${widget.nodeNum} failed: $e');
      if (!mounted) return;
      showErrorSnackBar(context, l10n.nodedexForgetFailed);
    }
  }

  @override
  Widget build(BuildContext context) {
    final entry = ref.watch(nodeDexEntryProvider(widget.nodeNum));
    final nodes = ref.watch(nodesProvider);
    final node = nodes[widget.nodeNum];
    final recentCoSeenLinks = ref.watch(
      nodeDexRecentCoSeenLinksProvider(widget.nodeNum),
    );
    final traitResult = ref.watch(nodeDexTraitProvider(widget.nodeNum));
    final disclosure = ref.watch(nodeDexDisclosureProvider(widget.nodeNum));
    final patinaResult = ref.watch(nodeDexPatinaProvider(widget.nodeNum));
    final scoredTraits = ref.watch(nodeDexScoredTraitsProvider(widget.nodeNum));
    final reduceMotion = ref.watch(reduceMotionEnabledProvider);
    final summary = ref.watch(nodeSummaryProvider(widget.nodeNum));
    // Single source of truth for "is this the user's local node?". Drives the
    // self-presentation branch (no archetype, no field note, renamed/hidden
    // discovery rows) so remote-peer copy never appears for the user's own
    // device. Never compare nodeNum to myNodeNum inline elsewhere - consume
    // this provider.
    final isSelf = ref.watch(nodeDexIsSelfProvider(widget.nodeNum));
    if (isSelf && !_loggedSelfPresentation) {
      _loggedSelfPresentation = true;
      AppLogging.nodeDex(
        'Self presentation selected for node ${widget.nodeNum} '
        '(source: nodeDexIsSelfProvider)',
      );
    }
    if (entry == null) {
      return GlassScaffold.body(
        title: context.l10n.nodedexTitle,
        automaticallyImplyLeading: !widget.inPane,
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.hexagon_outlined,
                size: 56,
                color: context.textTertiary.withValues(alpha: 0.4),
              ),
              const SizedBox(height: AppTheme.spacing16),
              Text(
                context.l10n.nodedexDetailNotFoundTitle,
                style: TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w600,
                  color: context.textSecondary,
                ),
              ),
              const SizedBox(height: AppTheme.spacing8),
              Text(
                context.l10n.nodedexDetailNotFoundSubtitle,
                style: TextStyle(fontSize: 13, color: context.textTertiary),
              ),
            ],
          ),
        ),
      );
    }

    final displayName =
        entry.localNickname ??
        node?.displayName ??
        entry.lastKnownName ??
        NodeDisplayNameResolver.defaultName(entry.nodeNum);
    final hexId =
        '!${entry.nodeNum.toRadixString(16).toUpperCase().padLeft(4, '0')}';

    return GestureDetector(
      onTap: () => FocusScope.of(context).unfocus(),
      child: HelpTourController(
        topicId: 'nodedex_detail',
        stepKeys: const {},
        child: GlassScaffold(
          title: displayName,
          automaticallyImplyLeading: !widget.inPane,
          actions: [
            // Per-node Constellation view is gated behind a feature
            // flag while the UX is iterating; default-off hides the
            // icon so the feature is unreachable in production builds.
            // Set `NODEDEX_CONSTELLATION_ENABLED=true` in `.env` to
            // re-expose it.
            if (AppFeatureFlags.isNodeDexConstellationEnabled)
              IconButton(
                icon: Icon(
                  Icons.scatter_plot_outlined,
                  size: 20,
                  color: context.accentColor,
                ),
                tooltip: context.l10n.nodedexConstellationOpenTooltip,
                onPressed: () {
                  HapticFeedback.selectionClick();
                  AppLogging.nodeDex(
                    'Constellation: app-bar action tapped for node '
                    '${widget.nodeNum}',
                  );
                  Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) =>
                          NodeConstellationScreen(nodeNum: widget.nodeNum),
                    ),
                  );
                },
              ),
            IconButton(
              icon: Icon(
                Icons.style_outlined,
                size: 20,
                color: context.accentColor,
              ),
              tooltip: context.l10n.nodedexShareSigilCard,
              onPressed: () {
                AppLogging.nodeDex(
                  'Sigil card sheet opened for node ${widget.nodeNum}',
                );
                showSigilCardSheet(
                  context: context,
                  entry: entry,
                  traitResult: traitResult,
                  node: node,
                );
              },
            ),

            IcoHelpAppBarButton(topicId: 'nodedex_detail'),
            if (!isSelf)
              AppBarOverflowMenu<String>(
                onSelected: (value) {
                  if (value == 'forget') _forgetNode(displayName);
                },
                itemBuilder: (context) => [
                  PopupMenuItem(
                    value: 'forget',
                    child: ListTile(
                      leading: Icon(
                        Icons.delete_outline,
                        color: AppTheme.errorRed,
                      ),
                      title: Text(context.l10n.nodedexForgetNodeMenu),
                      contentPadding: EdgeInsets.zero,
                      visualDensity: VisualDensity.compact,
                    ),
                  ),
                ],
              ),
          ],
          slivers: [
            // Sigil hero section with identity overlay
            SliverToBoxAdapter(
              child: _DetailEntrance(
                index: 0,
                reduceMotion: reduceMotion,
                child: IdentityOverlay(
                  nodeNum: entry.nodeNum,
                  density: disclosure.showOverlay
                      ? disclosure.overlayDensity
                      : 0,
                  pointCount: 20,
                  child: _SigilHeroSection(
                    entry: entry,
                    node: node,
                    displayName: displayName,
                    hexId: hexId,
                    traitResult: traitResult,
                    patinaResult: disclosure.showPatinaStamp
                        ? patinaResult
                        : null,
                    evolution: SigilEvolution.fromPatina(
                      patinaResult.score,
                      trait: traitResult.primary,
                    ),
                  ),
                ),
              ),
            ),

            // Auto summary card - computed encounter insights.
            // Skipped for self: encounter-driven copy ("Most active in the
            // night", "Spotted on N of the last M days") implies third-party
            // observation and is misleading for the user's own device.
            if (!isSelf)
              SliverToBoxAdapter(
                child: _DetailEntrance(
                  index: 1,
                  reduceMotion: reduceMotion,
                  child: NodeDexCard(
                    title: context.l10n.nodedexSummaryCardTitle,
                    icon: Icons.auto_awesome_outlined,
                    helpKey: 'auto_summary',
                    child: NodeSummaryCard(
                      summary: summary,
                      accentColor:
                          entry.sigil?.primaryColor ?? context.accentColor,
                    ),
                  ),
                ),
              ),

            // NodeBoard bridge - shows the node's personal BBS if it has one.
            // Feature-flag gated; NodeBoardNodeCard itself renders nothing when
            // the node has no associated board, so this is safe to always mount.
            if (AppFeatureFlags.isNodeBoardEnabled)
              SliverToBoxAdapter(
                child: _DetailEntrance(
                  index: 2,
                  reduceMotion: reduceMotion,
                  child: NodeBoardNodeCard(nodeId: hexId),
                ),
              ),

            // Pet companion card - local companion when viewing own node,
            // cached peer observation otherwise. The info sheet copy and
            // empty-state copy both branch on this distinction; see
            // PetCompanionContent + helpNodeDexSectionPetCompanion{Self,Remote}.
            if (AppFeatureFlags.isPetEnabled)
              SliverToBoxAdapter(
                child: _DetailEntrance(
                  index: 2,
                  reduceMotion: reduceMotion,
                  child: NodeDexCard(
                    title: context.l10n.petCompanionSectionTitle,
                    icon: Icons.egg_alt_outlined,
                    helpKey: isSelf
                        ? 'pet_companion_self'
                        : 'pet_companion_remote',
                    child: PetCompanionContent(nodeNum: entry.nodeNum),
                  ),
                ),
              ),

            // Co-seen network card - animated avatar cluster with social context
            if (recentCoSeenLinks.isNotEmpty)
              SliverToBoxAdapter(
                child: _DetailEntrance(
                  index: 2,
                  reduceMotion: reduceMotion,
                  child: CoSeenNetworkCard(
                    nodeNum: entry.nodeNum,
                    onTap: () => _showCoSeenSheet(context, entry),
                  ),
                ),
              ),

            // Trait card - replaced by a self-device card for the user's own
            // node (no archetype/Ghost/Familiar/etc. for self).
            if (isSelf)
              SliverToBoxAdapter(
                child: _DetailEntrance(
                  index: 2,
                  reduceMotion: reduceMotion,
                  child: const _SelfDeviceCard(),
                ),
              )
            else if (disclosure.showPrimaryTrait)
              SliverToBoxAdapter(
                child: _DetailEntrance(
                  index: 2,
                  reduceMotion: reduceMotion,
                  child: _TraitCard(traitResult: traitResult),
                ),
              ),

            // Trait evidence bullets - skipped for self (no archetype to back).
            if (!isSelf &&
                disclosure.showTraitEvidence &&
                scoredTraits.isNotEmpty)
              SliverToBoxAdapter(
                child: _DetailEntrance(
                  index: 3,
                  reduceMotion: reduceMotion,
                  child: NodeDexCard(
                    title: context.l10n.nodedexTraitEvidenceTitle,
                    icon: Icons.fact_check_outlined,
                    helpKey: 'trait_evidence',
                    child: TraitEvidenceList(
                      observations: scoredTraits.first.evidence
                          .map((e) => e.observation)
                          .toList(),
                      accentColor:
                          entry.sigil?.primaryColor ?? context.accentColor,
                      visible: disclosure.showTraitEvidence,
                      padded: false,
                    ),
                  ),
                ),
              ),

            // Field note - skipped for self (uses third-party-observation copy
            // like "spotted on N of the last M days" that is misleading for
            // the user's own device).
            if (!isSelf && disclosure.showFieldNote)
              SliverToBoxAdapter(
                child: _DetailEntrance(
                  index: 4,
                  reduceMotion: reduceMotion,
                  child: FieldNoteWidget(
                    entry: entry,
                    trait: traitResult.primary,
                    accentColor:
                        entry.sigil?.primaryColor ?? context.accentColor,
                    units: ref.watch(measurementUnitsProvider),
                    expanded: true,
                    visible: disclosure.showFieldNote,
                  ),
                ),
              ),

            // Observation timeline strip - encounter-density visual, skipped
            // for self (self never accumulates encounters; see the !isOwnNode
            // guard in NodeDexNotifier._handleNodesUpdate).
            if (!isSelf && disclosure.showTimeline)
              SliverToBoxAdapter(
                child: _DetailEntrance(
                  index: 5,
                  reduceMotion: reduceMotion,
                  child: NodeDexCard(
                    title: context.l10n.nodedexObservationTimelineTitle,
                    icon: Icons.timeline,
                    helpKey: 'observation_timeline',
                    child: ObservationTimeline(
                      entry: entry,
                      accentColor:
                          entry.sigil?.primaryColor ?? context.accentColor,
                      showDensityMarkers: true,
                      showEncounterCount: true,
                    ),
                  ),
                ),
              ),

            // Reticulum (port-76) activity for this node, if any.
            if (AppFeatureFlags.isReticulumTunnelEnabled)
              SliverToBoxAdapter(
                child: ReticulumActivityDetail(nodeNum: widget.nodeNum),
              ),

            // All scored traits list (progressive: only at Tier 3+).
            // Skipped for self - same reason as the primary trait card.
            if (!isSelf && disclosure.showAllTraits && scoredTraits.length > 1)
              SliverToBoxAdapter(
                child: _DetailEntrance(
                  index: 6,
                  reduceMotion: reduceMotion,
                  child: NodeDexCard(
                    title: context.l10n.nodedexAdditionalTraits,
                    icon: Icons.bubble_chart_outlined,
                    helpKey: 'additional_traits',
                    child: _ScoredTraitsList(
                      scoredTraits: scoredTraits,
                      showEvidence: disclosure.showTraitEvidence,
                    ),
                  ),
                ),
              ),

            // Identity-rotated banner - surfaces when a firmware reset
            // (factory wipe or pubkey rotation) was detected for this
            // node_num. The pre-rotation stats are archived to
            // nodedex_identity_history and accessible via the "View
            // history" action on the banner.
            if (entry.identityChangeCount > 0)
              SliverToBoxAdapter(
                child: _DetailEntrance(
                  index: 7,
                  reduceMotion: reduceMotion,
                  child: _IdentityChangedBanner(
                    entry: entry,
                    nodeNum: widget.nodeNum,
                  ),
                ),
              ),

            // Discovery stats
            SliverToBoxAdapter(
              child: _DetailEntrance(
                index: 7,
                reduceMotion: reduceMotion,
                child: _DiscoveryStatsCard(
                  entry: entry,
                  node: node,
                  isSelf: isSelf,
                ),
              ),
            ),

            // Radio compatibility (hidden for self via the widget itself).
            // Sits between Discovery and Signal Records so the user reads
            // "what was observed" before "what the signal looked like".
            SliverToBoxAdapter(
              child: _DetailEntrance(
                index: 8,
                reduceMotion: reduceMotion,
                child: RadioCompatibilityCard(nodeNum: widget.nodeNum),
              ),
            ),

            // Signal records
            SliverToBoxAdapter(
              child: _DetailEntrance(
                index: 9,
                reduceMotion: reduceMotion,
                child: _SignalRecordsCard(entry: entry),
              ),
            ),

            // Device info (from live MeshNode data) - placed near signal records
            if (node != null)
              SliverToBoxAdapter(
                child: _DetailEntrance(
                  index: 9,
                  reduceMotion: reduceMotion,
                  child: _DeviceInfoCard(node: node),
                ),
              ),

            // MRRP services (from SERVICE_ADVERT)
            if (entry.mrrpServiceIds != null &&
                entry.mrrpServiceIds!.isNotEmpty)
              SliverToBoxAdapter(
                child: _DetailEntrance(
                  index: 10,
                  reduceMotion: reduceMotion,
                  child: _MrrpServicesCard(entry: entry),
                ),
              ),

            // Classification + Note - rendered as full-width rows in
            // one InfoTable so both share a single card outline and
            // form one cohesive identity block.
            SliverToBoxAdapter(
              child: _DetailEntrance(
                index: 11,
                reduceMotion: reduceMotion,
                child: _ClassificationAndNoteCard(
                  entry: entry,
                  onEditTag: () => _showTagSelector(context, entry),
                  onEditNote: () {
                    AppLogging.nodeDex(
                      'Note editor opened for node ${widget.nodeNum} '
                      '(hasNote=${entry.userNote != null})',
                    );
                    NodeNoteEditSheet.show(
                      context: context,
                      nodeNum: widget.nodeNum,
                      initialNote: entry.userNote,
                    );
                  },
                ),
              ),
            ),

            // Node groups (user-defined organisation).
            SliverToBoxAdapter(
              child: _DetailEntrance(
                index: 12,
                reduceMotion: reduceMotion,
                child: NodeGroupsCard(
                  nodeNum: widget.nodeNum,
                  nodeName: entry.localNickname ?? entry.lastKnownName,
                ),
              ),
            ),

            // Broadcast region history (where the remote node has broadcast
            // its own position from).
            if (entry.seenRegions.isNotEmpty)
              SliverToBoxAdapter(
                child: _DetailEntrance(
                  index: 13,
                  reduceMotion: reduceMotion,
                  child: _RegionListCard(
                    regions: entry.seenRegions,
                    title: context.l10n.nodedexBroadcastRegionsLabel,
                    icon: Icons.public_outlined,
                    rowIcon: Icons.pin_drop_outlined,
                    helpKey: 'regions',
                  ),
                ),
              ),

            // Observed-from regions (where the local radio was when the
            // remote was encountered).
            if (entry.observedFromRegions.isNotEmpty)
              SliverToBoxAdapter(
                child: _DetailEntrance(
                  index: 14,
                  reduceMotion: reduceMotion,
                  child: _RegionListCard(
                    regions: entry.observedFromRegions,
                    title: context.l10n.nodedexObservedFromRegionsLabel,
                    icon: Icons.my_location_outlined,
                    rowIcon: Icons.my_location,
                    helpKey: 'regions',
                  ),
                ),
              ),

            // Encounter activity - pinned header + body
            if (entry.encounters.isNotEmpty) ...[
              SliverPadding(
                padding: const EdgeInsets.only(top: 4),
                sliver: SliverPersistentHeader(
                  pinned: true,
                  delegate: _NodeDexStickyHeaderDelegate(
                    title: context.l10n.nodedexEncounterActivityTitle,
                    icon: Icons.insights,
                    helpKey: 'encounters',
                  ),
                ),
              ),
              SliverToBoxAdapter(
                child: _DetailEntrance(
                  index: 14,
                  reduceMotion: reduceMotion,
                  child: _EncounterActivityCard(entry: entry),
                ),
              ),
            ],

            // Co-seen nodes - pinned header + body
            if (recentCoSeenLinks.isNotEmpty) ...[
              SliverPadding(
                padding: const EdgeInsets.only(top: 4),
                sliver: SliverPersistentHeader(
                  pinned: true,
                  delegate: _NodeDexStickyHeaderDelegate(
                    title: context.l10n.nodedexCoSeenLinksTitle,
                    icon: Icons.auto_awesome,
                    helpKey: 'coseen',
                  ),
                ),
              ),
              SliverToBoxAdapter(
                child: _DetailEntrance(
                  index: 15,
                  reduceMotion: reduceMotion,
                  child: _CoSeenNodesBody(entry: entry),
                ),
              ),
            ],

            // Node activity timeline - unified chronological feed
            SliverPadding(
              padding: const EdgeInsets.only(top: 4),
              sliver: SliverPersistentHeader(
                pinned: true,
                delegate: _NodeDexStickyHeaderDelegate(
                  title: context.l10n.nodedexActivityTimelineTitle,
                  icon: Icons.timeline,
                  helpKey: 'activity_timeline',
                ),
              ),
            ),
            SliverToBoxAdapter(
              child: _DetailEntrance(
                index: 16,
                reduceMotion: reduceMotion,
                child: _StickyCardBody(
                  child: NodeActivityTimeline(
                    nodeNum: widget.nodeNum,
                    accentColor:
                        entry.sigil?.primaryColor ?? context.accentColor,
                  ),
                ),
              ),
            ),

            // Bottom padding
            SliverToBoxAdapter(
              child: SizedBox(
                height: MediaQuery.of(context).padding.bottom + 24,
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _showTagSelector(BuildContext context, NodeDexEntry entry) {
    AppLogging.nodeDex(
      'Tag selector opened for node ${widget.nodeNum}, '
      'current tag: ${entry.socialTag?.name ?? 'none'}',
    );
    final notifier = ref.read(nodeDexProvider.notifier);
    final nodeNum = widget.nodeNum;
    final navigator = Navigator.of(context);

    AppBottomSheet.show<void>(
      context: context,
      child: SocialTagSelector(
        currentTag: entry.socialTag,
        onTagSelected: (tag) {
          AppLogging.nodeDex(
            'Tag selected for node $nodeNum: ${tag?.name ?? 'cleared'}',
          );
          // Update state BEFORE pop so the detail screen rebuilds immediately
          // while the sheet animates away.
          notifier.setSocialTag(nodeNum, tag);
          navigator.pop();
        },
      ),
    );
  }

  void _showCoSeenSheet(BuildContext context, NodeDexEntry entry) {
    final nodes = ref.read(nodesProvider);
    final recentCoSeenLinks = ref.read(
      nodeDexRecentCoSeenLinksProvider(entry.nodeNum),
    );
    final dateFormat = AppTimeFormat.fullDate(context);
    final navigator = Navigator.of(context);

    AppBottomSheet.showScrollable<void>(
      context: context,
      title: context.l10n.nodedexCoSeenLinksTitle,
      initialChildSize: 0.5,
      minChildSize: 0.3,
      maxChildSize: 0.7,
      builder: (scrollController) => ListView(
        controller: scrollController,
        padding: const EdgeInsets.symmetric(horizontal: AppTheme.spacing24),
        children: [
          Text(
            context.l10n.nodedexCoSeenDescription,
            style: TextStyle(fontSize: 13, color: context.textTertiary),
          ),
          const SizedBox(height: AppTheme.spacing16),
          ...recentCoSeenLinks.map((coSeen) {
            final relationship = coSeen.relationship;
            final coSeenNode = nodes[coSeen.otherNodeNum];
            final coSeenEntry = ref.read(
              nodeDexEntryProvider(coSeen.otherNodeNum),
            );
            final name =
                coSeenEntry?.localNickname ??
                coSeenNode?.displayName ??
                coSeenEntry?.lastKnownName ??
                NodeDisplayNameResolver.defaultName(coSeen.otherNodeNum);

            return Padding(
              padding: const EdgeInsets.only(bottom: 2),
              child: Material(
                color: Colors.transparent,
                child: InkWell(
                  onTap: () {
                    HapticFeedback.selectionClick();
                    navigator.pop();
                    navigator.push(nodeDexDetailRoute(coSeen.otherNodeNum));
                  },
                  borderRadius: BorderRadius.circular(AppTheme.radius10),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      vertical: 6,
                      horizontal: 4,
                    ),
                    child: Row(
                      children: [
                        SigilAvatar(
                          sigil: coSeenEntry?.sigil,
                          nodeNum: coSeen.otherNodeNum,
                          size: 36,
                        ),
                        const SizedBox(width: AppTheme.spacing10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                name,
                                style: TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w500,
                                  color: context.textPrimary,
                                ),
                              ),
                              const SizedBox(height: AppTheme.spacing2),
                              Row(
                                children: [
                                  Icon(
                                    Icons.schedule,
                                    size: 10,
                                    color: context.textTertiary,
                                  ),
                                  const SizedBox(width: AppTheme.spacing3),
                                  Text(
                                    dateFormat.format(relationship.lastSeen),
                                    style: TextStyle(
                                      fontSize: 11,
                                      color: context.textTertiary,
                                    ),
                                  ),
                                  if (relationship.messageCount > 0) ...[
                                    const SizedBox(width: AppTheme.spacing8),
                                    Icon(
                                      Icons.chat_bubble_outline,
                                      size: 10,
                                      color: context.textTertiary,
                                    ),
                                    const SizedBox(width: AppTheme.spacing3),
                                    Text(
                                      context.formatCount(
                                        relationship.messageCount,
                                      ),
                                      style: TextStyle(
                                        fontSize: 11,
                                        color: context.textTertiary,
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ],
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: context.accentColor.withValues(alpha: 0.1),
                            borderRadius: BorderRadius.circular(
                              AppTheme.radius10,
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.visibility_outlined,
                                size: 10,
                                color: context.accentColor,
                              ),
                              const SizedBox(width: AppTheme.spacing3),
                              Text(
                                context.formatCount(relationship.count),
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                  color: context.accentColor,
                                  fontFamily: AppTheme.fontFamily,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: AppTheme.spacing4),
                        Icon(
                          Icons.chevron_right,
                          size: 16,
                          color: context.textTertiary.withValues(alpha: 0.4),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            );
          }),
        ],
      ),
    );
  }
}

// =============================================================================
// Sigil Hero Section
// =============================================================================

/// Displays the full ranked trait list with optional evidence.
///
/// Shown only at Tier 3+ disclosure. Each trait shows its name,
/// confidence, and (if enabled) the evidence bullets explaining
/// why the score was assigned.
class _ScoredTraitsList extends StatelessWidget {
  final List<ScoredTrait> scoredTraits;
  final bool showEvidence;

  const _ScoredTraitsList({
    required this.scoredTraits,
    required this.showEvidence,
  });

  @override
  Widget build(BuildContext context) {
    // Skip the first trait (already shown in the primary TraitCard).
    final remaining = scoredTraits.length > 1
        ? scoredTraits.sublist(1)
        : <ScoredTrait>[];

    if (remaining.isEmpty) return const SizedBox.shrink();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: remaining.map((scored) {
            final pct = (scored.confidence * 100).round();
            return Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(
                color: scored.trait.color.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(AppTheme.radius8),
                border: Border.all(
                  color: scored.trait.color.withValues(alpha: 0.15),
                  width: 0.5,
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    scored.trait.displayLabel(context.l10n),
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: scored.trait.color.withValues(alpha: 0.8),
                    ),
                  ),
                  const SizedBox(width: AppTheme.spacing4),
                  Text(
                    '$pct%',
                    style: TextStyle(
                      fontSize: 10,
                      fontFamily: AppTheme.fontFamily,
                      color: scored.trait.color.withValues(alpha: 0.5),
                    ),
                  ),
                ],
              ),
            );
          }).toList(),
        ),
        if (showEvidence) ...[
          const SizedBox(height: AppTheme.spacing8),
          ...remaining
              .where((s) => s.evidence.isNotEmpty && s.confidence >= 0.2)
              .take(3)
              .expand(
                (s) => s.evidence
                    .take(2)
                    .map(
                      (e) => Padding(
                        padding: const EdgeInsets.only(bottom: 3),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Padding(
                              padding: const EdgeInsets.only(top: 5),
                              child: Container(
                                width: 3,
                                height: 3,
                                decoration: BoxDecoration(
                                  color: s.trait.color.withValues(alpha: 0.3),
                                  shape: BoxShape.circle,
                                ),
                              ),
                            ),
                            const SizedBox(width: AppTheme.spacing6),
                            Expanded(
                              child: Text(
                                '${s.trait.displayLabel(context.l10n)}: ${e.observation}',
                                style: TextStyle(
                                  fontSize: 10,
                                  color: context.textTertiary,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
              ),
        ],
      ],
    );
  }
}

class _SigilHeroSection extends ConsumerStatefulWidget {
  final NodeDexEntry entry;
  final MeshNode? node;
  final String displayName;
  final String hexId;
  final TraitResult traitResult;
  final PatinaResult? patinaResult;
  final SigilEvolution? evolution;

  const _SigilHeroSection({
    required this.entry,
    required this.node,
    required this.displayName,
    required this.hexId,
    required this.traitResult,
    this.patinaResult,
    this.evolution,
  });

  @override
  ConsumerState<_SigilHeroSection> createState() => _SigilHeroSectionState();
}

class _SigilHeroSectionState extends ConsumerState<_SigilHeroSection> {
  bool _editingNickname = false;
  late final TextEditingController _nicknameController;

  @override
  void initState() {
    super.initState();
    _nicknameController = TextEditingController(
      text: widget.entry.localNickname ?? '',
    );
  }

  @override
  void didUpdateWidget(covariant _SigilHeroSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_editingNickname &&
        oldWidget.entry.localNickname != widget.entry.localNickname) {
      _nicknameController.text = widget.entry.localNickname ?? '';
    }
  }

  @override
  void dispose() {
    _nicknameController.dispose();
    super.dispose();
  }

  void _startEditing() {
    setState(() {
      _editingNickname = true;
      _nicknameController.text = widget.entry.localNickname ?? '';
    });
  }

  void _saveNickname() {
    final trimmed = _nicknameController.text.trim();
    ref
        .read(nodeDexProvider.notifier)
        .setLocalNickname(
          widget.entry.nodeNum,
          trimmed.isEmpty ? null : trimmed,
        );
    HapticFeedback.lightImpact();
    setState(() => _editingNickname = false);
  }

  void _cancelEditing() {
    setState(() {
      _editingNickname = false;
      _nicknameController.text = widget.entry.localNickname ?? '';
    });
  }

  @override
  Widget build(BuildContext context) {
    final isOnline = _isOnline(widget.node);

    return Container(
      margin: const EdgeInsets.fromLTRB(AppTheme.spacing16, 8, 16, 8),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            context.card,
            (widget.entry.sigil?.primaryColor ?? context.accentColor)
                .withValues(alpha: 0.04),
          ],
        ),
        borderRadius: BorderRadius.circular(AppTheme.radius20),
        border: Border.all(
          color: context.border.withValues(alpha: 0.2),
          width: 0.5,
        ),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(AppTheme.radius20),
        child: Stack(
          children: [
            Padding(
              padding: const EdgeInsets.all(AppTheme.spacing24),
              child: Column(
                children: [
                  // Sigil display
                  Stack(
                    alignment: Alignment.center,
                    children: [
                      AnimatedSigilContainer(
                        sigil: widget.entry.sigil,
                        nodeNum: widget.entry.nodeNum,
                        size: 120,
                        mode: isOnline
                            ? SigilAnimationMode.full
                            : SigilAnimationMode.ambientOnly,
                        showGlow: isOnline,
                        showTracer: isOnline,
                        trait: widget.traitResult.primary,
                        evolution: widget.evolution,
                      ),
                      if (isOnline)
                        Positioned(
                          bottom: 4,
                          right: 4,
                          child: Container(
                            width: 16,
                            height: 16,
                            decoration: BoxDecoration(
                              color: AccentColors.green,
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: context.card,
                                width: 2.5,
                              ),
                              boxShadow: [
                                BoxShadow(
                                  color: AccentColors.green.withValues(
                                    alpha: 0.5,
                                  ),
                                  blurRadius: 6,
                                  spreadRadius: 1,
                                ),
                              ],
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: AppTheme.spacing16),

                  // Name
                  Text(
                    widget.displayName,
                    style: TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.w700,
                      color: context.textPrimary,
                    ),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: AppTheme.spacing4),

                  // Inline nickname editor
                  _buildNicknameRow(context),
                  const SizedBox(height: AppTheme.spacing4),

                  // Hex ID
                  Text(
                    widget.hexId,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                      color: context.textTertiary,
                      fontFamily: AppTheme.fontFamily,
                      letterSpacing: 1.0,
                    ),
                  ),
                  const SizedBox(height: AppTheme.spacing12),

                  // Role badge (if known)
                  if (widget.node?.role != null &&
                      widget.node!.role!.isNotEmpty)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: context.textTertiary.withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(AppTheme.radius12),
                      ),
                      child: Text(
                        widget.node!.role!,
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: context.textSecondary,
                          letterSpacing: 0.5,
                        ),
                      ),
                    ),

                  // Trust indicator (shown at disclosure tier 1+)
                  Builder(
                    builder: (context) {
                      final trustResult = ref.watch(
                        nodeDexTrustProvider(widget.entry.nodeNum),
                      );
                      final disclosure = ref.watch(
                        nodeDexDisclosureProvider(widget.entry.nodeNum),
                      );
                      if (disclosure.showPrimaryTrait &&
                          trustResult.level != TrustLevel.unknown) {
                        return Padding(
                          padding: const EdgeInsets.only(top: 10),
                          child: TrustIndicator(
                            level: trustResult.level,
                            size: TrustIndicatorSize.standard,
                          ),
                        );
                      }
                      return const SizedBox.shrink();
                    },
                  ),

                  // Patina stamp (shown when disclosure permits)
                  if (widget.patinaResult != null) ...[
                    const SizedBox(height: AppTheme.spacing12),
                    PatinaStamp(
                      result: widget.patinaResult!,
                      accentColor:
                          widget.entry.sigil?.primaryColor ??
                          AppTheme.textTertiary,
                    ),
                  ],

                  // Color palette
                  const SizedBox(height: AppTheme.spacing16),
                  _ColorPalette(entry: widget.entry),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildNicknameRow(BuildContext context) {
    if (_editingNickname) {
      return Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          SizedBox(
            width: 180,
            child: TextField(
              controller: _nicknameController,
              maxLength: 40,
              autofocus: true,
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 13, color: context.textSecondary),
              decoration: InputDecoration(
                isDense: true,
                counterText: '',
                hintText: context.l10n.nodedexNicknameHint,
                hintStyle: TextStyle(
                  fontSize: 13,
                  color: context.textTertiary.withValues(alpha: 0.6),
                ),
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 8,
                  vertical: 6,
                ),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(AppTheme.radius8),
                  borderSide: BorderSide(
                    color: context.border.withValues(alpha: 0.3),
                  ),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(AppTheme.radius8),
                  borderSide: BorderSide(
                    color: context.border.withValues(alpha: 0.3),
                  ),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(AppTheme.radius8),
                  borderSide: BorderSide(color: context.accentColor),
                ),
              ),
              onSubmitted: (_) => _saveNickname(),
            ),
          ),
          const SizedBox(width: AppTheme.spacing6),
          _CharCounter(controller: _nicknameController, max: 40),
          const SizedBox(width: AppTheme.spacing6),
          GestureDetector(
            onTap: _saveNickname,
            child: Icon(
              Icons.check_circle_outline,
              size: 20,
              color: context.accentColor,
            ),
          ),
          const SizedBox(width: AppTheme.spacing4),
          GestureDetector(
            onTap: _cancelEditing,
            child: Icon(
              Icons.cancel_outlined,
              size: 20,
              color: context.textTertiary,
            ),
          ),
        ],
      );
    }

    // Display mode: show nickname or "Set nickname" placeholder
    final hasNickname = widget.entry.localNickname != null;
    return GestureDetector(
      onTap: _startEditing,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.edit_outlined,
            size: 12,
            color: context.textTertiary.withValues(alpha: 0.5),
          ),
          const SizedBox(width: AppTheme.spacing4),
          Text(
            hasNickname
                ? widget.entry.localNickname!
                : context.l10n.nodedexSetNickname,
            style: TextStyle(
              fontSize: 12,
              fontStyle: hasNickname ? FontStyle.normal : FontStyle.italic,
              color: hasNickname
                  ? context.textSecondary
                  : context.textTertiary.withValues(alpha: 0.6),
            ),
          ),
        ],
      ),
    );
  }

  bool _isOnline(MeshNode? node) {
    if (node == null) return false;
    final lastHeard = node.lastHeard;
    if (lastHeard == null) return false;
    return DateTime.now().difference(lastHeard).inMinutes < 30;
  }
}

/// Displays the sigil's 3-color palette as small circles.
class _ColorPalette extends StatelessWidget {
  final NodeDexEntry entry;

  const _ColorPalette({required this.entry});

  @override
  Widget build(BuildContext context) {
    final sigil = entry.sigil;
    if (sigil == null) return const SizedBox.shrink();

    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        _PaletteDot(
          color: sigil.primaryColor,
          label: context.l10n.nodedexPaletteColorPrimary,
        ),
        const SizedBox(width: AppTheme.spacing12),
        _PaletteDot(
          color: sigil.secondaryColor,
          label: context.l10n.nodedexPaletteColorSecondary,
        ),
        const SizedBox(width: AppTheme.spacing12),
        _PaletteDot(
          color: sigil.tertiaryColor,
          label: context.l10n.nodedexPaletteColorTertiary,
        ),
      ],
    );
  }
}

class _PaletteDot extends StatelessWidget {
  final Color color;
  final String label;

  const _PaletteDot({required this.color, required this.label});

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: label,
      child: Container(
        width: 20,
        height: 20,
        decoration: BoxDecoration(
          color: color,
          shape: BoxShape.circle,
          border: Border.all(color: context.background, width: 2),
          boxShadow: [
            BoxShadow(
              color: color.withValues(alpha: 0.3),
              blurRadius: 6,
              spreadRadius: 1,
            ),
          ],
        ),
      ),
    );
  }
}

// =============================================================================
// Trait Card
// =============================================================================

class _TraitCard extends StatelessWidget {
  final TraitResult traitResult;

  const _TraitCard({required this.traitResult});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      child: TraitBadge.fromResult(
        result: traitResult,
        size: TraitBadgeSize.expanded,
        showConfidence: true,
        infoButton: const SectionInfoButton(helpKey: 'trait'),
      ),
    );
  }
}

// =============================================================================
// Self Device Card - replaces _TraitCard for the user's own connected node
// =============================================================================

class _SelfDeviceCard extends StatelessWidget {
  const _SelfDeviceCard();

  @override
  Widget build(BuildContext context) {
    return NodeDexCard(
      title: context.l10n.nodedexSelfDeviceTitle,
      icon: Icons.smartphone_outlined,
      helpKey: 'pet_companion_self',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            context.l10n.nodedexSelfDeviceSubtitle,
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w600,
              color: context.textPrimary,
            ),
          ),
          const SizedBox(height: AppTheme.spacing8),
          Text(
            context.l10n.nodedexSelfDeviceSummary,
            style: TextStyle(
              fontSize: 13,
              color: context.textSecondary,
              height: 1.4,
            ),
          ),
        ],
      ),
    );
  }
}

// =============================================================================
// Discovery Stats Card
// =============================================================================

class _DiscoveryStatsCard extends ConsumerWidget {
  final NodeDexEntry entry;
  final MeshNode? node;
  // When true, the card shows a self-aware variant:
  //  - First Discovered and Known For rows are hidden (mesh-observation
  //    framings that don't map cleanly to the user's own radio).
  //  - Encounters and Messages rows are hidden (self never accumulates
  //    remote-peer encounters and a self-row message count would be
  //    every message ever authored or received, not a per-peer metric).
  //  - The "Last encounter" row is relabelled "Last sync" since the value
  //    reflects the local connection's last update, not a remote-peer
  //    encounter.
  //  - "First used" and "Last used" rows are added when the corresponding
  //    fields are set; hidden when null (no em-dash placeholder - see
  //    docs/.. and the plan rationale: empty would feel broken on entries
  //    that were self before the feature shipped).
  final bool isSelf;

  const _DiscoveryStatsCard({
    required this.entry,
    required this.node,
    this.isSelf = false,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final dateFormat = AppTimeFormat.fullDate(context);
    final timeFormat = AppTimeFormat.timeOnly(context);
    final firstSeen = dateFormat.format(entry.firstSeen);
    final lastSeen = dateFormat.format(entry.lastSeen);
    final lastSeenTime = timeFormat.format(entry.lastSeen);
    final ageDays = entry.age.inDays;
    final ageLabel = ageDays == 0
        ? context.l10n.nodedexKnownForHoursAgo(entry.age.inHours)
        : ageDays == 1
        ? context.l10n.nodedexKnownForOneDayAgo
        : context.l10n.nodedexKnownForDaysAgo(ageDays);

    // Canonical "last received any packet" timestamp from the live
    // MeshNode model. Distinct from `entry.lastSeen` which is the
    // NodeDex encounter tracker's record of the last time presence
    // transitioned to active - encounter only updates on transition,
    // so it can lag the radio's last_heard by hours or days.
    final liveLastHeard = node?.lastHeard;
    final liveLastHeardLabel =
        liveLastHeard != null && TimestampValidation.isPlausible(liveLastHeard)
        ? context.l10n.nodedexLastSeenAtTime(
            dateFormat.format(liveLastHeard),
            timeFormat.format(liveLastHeard),
          )
        : null;

    // Self-mode connection-identity rows. Hidden when null so entries that
    // were self before this feature shipped never show empty placeholders.
    final firstUsed = entry.firstUsedAt;
    final lastUsed = entry.lastUsedAt;
    final firstUsedLabel = firstUsed != null
        ? context.l10n.nodedexLastSeenAtTime(
            dateFormat.format(firstUsed),
            timeFormat.format(firstUsed),
          )
        : null;
    final lastUsedLabel = lastUsed != null
        ? context.l10n.nodedexLastSeenAtTime(
            dateFormat.format(lastUsed),
            timeFormat.format(lastUsed),
          )
        : null;

    return NodeDexCard(
      title: context.l10n.nodedexDiscoveryTitle,
      icon: Icons.explore_outlined,
      helpKey: 'discovery',
      child: Column(
        children: [
          // First Discovered hidden for self: it's a mesh-observation
          // framing ("when did this entry first appear in the mesh from
          // this phone's POV"), not a connection-identity timestamp. Use
          // First used for the connection-identity equivalent.
          if (!isSelf)
            _InfoRow(
              label: context.l10n.nodedexFirstDiscovered,
              value: firstSeen,
              icon: Icons.calendar_today_outlined,
            ),
          // Self-mode: First used. Connection-identity stamp from
          // myNodeNumProvider, hidden when null.
          if (isSelf && firstUsedLabel != null)
            _InfoRow(
              label: context.l10n.nodedexFirstUsedLabel,
              value: firstUsedLabel,
              icon: Icons.login_outlined,
            ),
          // Self-mode: Last used. Most-recent connection-identity stamp.
          // Distinct from "Last sync" (live-radio lastHeard) by design;
          // both rows are valid simultaneously.
          if (isSelf && lastUsedLabel != null)
            _InfoRow(
              label: context.l10n.nodedexLastUsedLabel,
              value: lastUsedLabel,
              icon: Icons.history_outlined,
            ),
          if (liveLastHeardLabel != null)
            _InfoRow(
              label: context.l10n.nodedexLastHeard,
              value: liveLastHeardLabel,
              icon: Icons.access_time,
            ),
          _InfoRow(
            label: isSelf
                ? context.l10n.nodedexSelfLastSyncLabel
                : context.l10n.nodedexLastSeen,
            value: context.l10n.nodedexLastSeenAtTime(lastSeen, lastSeenTime),
            icon: Icons.schedule,
          ),
          // Known For hidden for self: same mesh-observation framing as
          // First Discovered.
          if (!isSelf)
            _InfoRow(
              label: context.l10n.nodedexKnownFor,
              value: ageLabel,
              icon: Icons.timelapse_outlined,
            ),
          // Encounters row hidden for self: self never accumulates
          // remote-peer encounters (see NodeDexNotifier._handleNodesUpdate
          // !isOwnNode guard).
          if (!isSelf)
            _InfoRow(
              label: context.l10n.nodedexEncountersLabel,
              value: context.formatCount(entry.encounterCount),
              icon: Icons.repeat,
            ),
          if (entry.maxDistanceSeen != null)
            _InfoRow(
              label: context.l10n.nodedexMaxRangeLabel,
              value: _formatDistance(
                context,
                entry.maxDistanceSeen!,
                ref.watch(measurementUnitsProvider),
              ),
              icon: Icons.straighten,
            ),
          // Derived all-time message count for this node, matching the
          // activity timeline's filter: any message where from == nodeNum
          // OR to == nodeNum, excluding tapback emoji reactions. The
          // persisted entry.messageCount only counts inbound (and dedups
          // within a 5min window in app_providers), so it under-reports
          // outbound DMs and channel rebroadcasts that the timeline shows.
          if (!isSelf) _MessagesInfoRow(nodeNum: entry.nodeNum),
          _InfoRow(
            label: context.l10n.nodedexBroadcastRegionsLabel,
            value: context.formatCount(entry.regionCount),
            icon: Icons.public_outlined,
          ),
          _InfoRow(
            label: context.l10n.nodedexObservedFromRegionsLabel,
            value: context.formatCount(entry.observedFromRegionCount),
            icon: Icons.my_location_outlined,
          ),
          _InfoRow(
            label: context.l10n.nodedexPositionsLabel,
            value: context.formatCount(entry.distinctPositionCount),
            icon: Icons.pin_drop_outlined,
          ),
          // Radio preset and frequency offset rows previously lived here.
          // They moved to _RadioCompatibilityCard so the surface that
          // matters (preset comparison + reachability) gets its own card.
        ],
      ),
    );
  }

  String _formatDistance(
    BuildContext context,
    double meters,
    MeasurementUnits units,
  ) => formatDistanceMeters(meters, units, context.l10n);
}

// =============================================================================
// Signal Records Card
// =============================================================================

class _SignalRecordsCard extends StatelessWidget {
  final NodeDexEntry entry;

  const _SignalRecordsCard({required this.entry});

  @override
  Widget build(BuildContext context) {
    final hasSignalData = entry.bestSnr != null || entry.bestRssi != null;
    if (!hasSignalData) return const SizedBox.shrink();

    return NodeDexCard(
      title: context.l10n.nodedexSignalRecordsTitle,
      icon: Icons.signal_cellular_alt,
      helpKey: 'signal',
      child: Column(
        children: [
          if (entry.bestSnr != null)
            _InfoRow(
              label: context.l10n.nodedexBestSnr,
              value: context.l10n.nodedexSnrDbValue(entry.bestSnr!.toString()),
              icon: Icons.trending_up,
              valueColor: _snrColor(entry.bestSnr!),
            ),
          if (entry.bestRssi != null)
            _InfoRow(
              label: context.l10n.nodedexBestRssi,
              value: context.l10n.nodedexRssiDbmValue(
                entry.bestRssi!.toString(),
              ),
              icon: Icons.cell_tower,
              valueColor: _rssiColor(entry.bestRssi!),
            ),
        ],
      ),
    );
  }

  Color _snrColor(int snr) {
    if (snr >= 10) return AccentColors.green;
    if (snr >= 0) return AccentColors.yellow;
    if (snr >= -10) return AccentColors.orange;
    return AccentColors.red;
  }

  Color _rssiColor(int rssi) {
    if (rssi >= -80) return AccentColors.green;
    if (rssi >= -100) return AccentColors.yellow;
    if (rssi >= -115) return AccentColors.orange;
    return AccentColors.red;
  }
}

// =============================================================================
// Social Tag Card
// =============================================================================

/// Combined Classification + Note card. Mirrors the exact InfoTable
/// structure from Node Details (classification = 2-column row with
/// SocialTagBadge / "+ Classify" chip in the value cell, note =
/// full-width row below). Passes [InfoTable.showBorder] = false so
/// the outer border is dropped - NodeDex detail's sliver column
/// already provides ambient padding between sections.
class _ClassificationAndNoteCard extends StatelessWidget {
  final NodeDexEntry entry;
  final VoidCallback onEditTag;
  final VoidCallback onEditNote;

  const _ClassificationAndNoteCard({
    required this.entry,
    required this.onEditTag,
    required this.onEditNote,
  });

  @override
  Widget build(BuildContext context) {
    final tag = entry.socialTag;
    final hasNote = entry.userNote != null && entry.userNote!.trim().isNotEmpty;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      child: InfoTable(
        rows: [
          InfoTableRow(
            icon: Icons.label_outline,
            label: context.l10n.nodedexClassificationTitle,
            value: tag != null
                ? tag.name
                : context.l10n.nodeDetailNodeDexNotClassified,
            valueWidget: tag != null
                ? SocialTagBadge(tag: tag)
                : _ClassifyActionChip(
                    label: context.l10n.nodeDetailNodeDexClassifyCta,
                  ),
            onTap: onEditTag,
          ),
          InfoTableRow(
            icon: Icons.edit_note,
            label: context.l10n.nodedexNoteTitle,
            value: entry.userNote ?? '',
            helpSheetBuilder: (ctx) =>
                const NodeDexHelpSheetBody(helpKey: 'note'),
            // Pencil sits on the header row when a note already
            // exists. The empty state shows a discoverable
            // "+ Add note" chip in the body instead.
            headerTrailing: hasNote
                ? _NotePencilButton(onTap: onEditNote)
                : null,
            fullWidthContent: hasNote
                ? Text(
                    entry.userNote!,
                    style: TextStyle(
                      fontSize: 14,
                      color: context.textPrimary,
                      height: 1.5,
                    ),
                  )
                : _NoteEmptyState(onAddTap: onEditNote),
          ),
        ],
      ),
    );
  }
}

/// Compact "+ Classify" chip rendered in the classification row's
/// value cell when no tag is set. Mirrors the chip used on Node
/// Details so both screens read identically.
class _ClassifyActionChip extends StatelessWidget {
  final String label;

  const _ClassifyActionChip({required this.label});

  @override
  Widget build(BuildContext context) {
    final color = context.accentColor;
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppTheme.spacing10,
        vertical: AppTheme.spacing5,
      ),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(AppTheme.radius14),
        border: Border.all(color: color.withValues(alpha: 0.25), width: 0.5),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.add, size: 13, color: color),
          const SizedBox(width: AppTheme.spacing5),
          Text(
            label,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: color,
            ),
          ),
        ],
      ),
    );
  }
}

/// Small inline pencil button rendered on the Note title row when a
/// note is present. 28x28 tap target, faintly accent-tinted
/// background so it reads as an affordance without competing with
/// the body prose.
class _NotePencilButton extends StatelessWidget {
  final VoidCallback onTap;
  const _NotePencilButton({required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: context.l10n.nodedexNoteEdit,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {
          HapticFeedback.selectionClick();
          onTap();
        },
        child: Container(
          width: 28,
          height: 28,
          decoration: BoxDecoration(
            color: context.accentColor.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(AppTheme.radius8),
          ),
          child: Icon(
            Icons.edit_outlined,
            size: 16,
            color: context.accentColor,
          ),
        ),
      ),
    );
  }
}

/// Empty-state chip rendered in the body when no note exists.
/// Mirrors the "+ Classify" affordance on the classification row so
/// the two empty states read as siblings instead of competing
/// primitives.
class _NoteEmptyState extends StatelessWidget {
  final VoidCallback onAddTap;
  const _NoteEmptyState({required this.onAddTap});

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.centerLeft,
      child: Semantics(
        button: true,
        label: context.l10n.nodedexNoteAdd,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () {
            HapticFeedback.selectionClick();
            onAddTap();
          },
          child: Container(
            padding: const EdgeInsets.symmetric(
              horizontal: AppTheme.spacing12,
              vertical: AppTheme.spacing6,
            ),
            decoration: BoxDecoration(
              color: context.accentColor.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(AppTheme.radius12),
              border: Border.all(
                color: context.accentColor.withValues(alpha: 0.4),
                width: 1,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.add, size: 14, color: context.accentColor),
                const SizedBox(width: AppTheme.spacing6),
                Text(
                  context.l10n.nodedexNoteAdd,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: context.accentColor,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _CharCounter extends StatelessWidget {
  final TextEditingController controller;
  final int max;

  const _CharCounter({required this.controller, required this.max});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final used = controller.text.characters.length;
        final near = used >= max - 10;
        return Text(
          '$used / $max',
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w500,
            color: near ? AccentColors.orange : context.textTertiary,
            fontFamily: AppTheme.fontFamily,
          ),
        );
      },
    );
  }
}

// =============================================================================
// Region History Card
// =============================================================================

class _RegionListCard extends StatelessWidget {
  final List<SeenRegion> regions;
  final String title;
  final IconData icon;
  final IconData rowIcon;
  final String helpKey;

  const _RegionListCard({
    required this.regions,
    required this.title,
    required this.icon,
    required this.rowIcon,
    required this.helpKey,
  });

  @override
  Widget build(BuildContext context) {
    final sorted = List<SeenRegion>.from(regions)
      ..sort((a, b) => b.lastSeen.compareTo(a.lastSeen));
    final dateFormat = AppTimeFormat.monthDay(context);

    return NodeDexCard(
      title: title,
      icon: icon,
      helpKey: helpKey,
      child: Column(
        children: [
          for (var i = 0; i < sorted.length; i++) ...[
            if (i > 0) const SizedBox(height: AppTheme.spacing8),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 28,
                  height: 28,
                  decoration: BoxDecoration(
                    color: context.accentColor.withValues(alpha: 0.1),
                    shape: BoxShape.circle,
                  ),
                  child: Icon(rowIcon, size: 14, color: context.accentColor),
                ),
                const SizedBox(width: AppTheme.spacing12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        sorted[i].label,
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: context.textPrimary,
                        ),
                      ),
                      const SizedBox(height: AppTheme.spacing2),
                      Text(
                        '${context.l10n.nodedexRegionEncounterCount(sorted[i].encounterCount)} '
                        '\u00B7 ${dateFormat.format(sorted[i].firstSeen)} \u2013 ${dateFormat.format(sorted[i].lastSeen)}', // lint-allow: hardcoded-string
                        style: TextStyle(
                          fontSize: 11,
                          color: context.textTertiary,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

// =============================================================================
// Encounter Activity Card - visual encounter chart + compact recent list
// =============================================================================

/// Encounter activity visualization card.
///
/// Shows a bar chart of encounter frequency bucketed by day, with bars
/// colored by average signal quality. Below the chart, a paginated list
/// of recent encounters with signal metrics and optional calendar filter.
class _EncounterActivityCard extends StatefulWidget {
  final NodeDexEntry entry;

  const _EncounterActivityCard({required this.entry});

  @override
  State<_EncounterActivityCard> createState() => _EncounterActivityCardState();
}

class _EncounterActivityCardState extends State<_EncounterActivityCard> {
  int _currentPage = 0;
  DateTime? _selectedDate;

  @override
  void didUpdateWidget(covariant _EncounterActivityCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Reset page if data changed and current page is out of range.
    final filtered = _filteredEncounters;
    final pageSize = NodeDexConfig.encounterPageSize;
    final totalPages = (filtered.length / pageSize).ceil();
    if (_currentPage >= totalPages && totalPages > 0) {
      _currentPage = totalPages - 1;
    }
  }

  List<EncounterRecord> get _filteredEncounters {
    final all = widget.entry.encounters.reversed.toList();
    if (_selectedDate == null) return all;
    return all.where((e) {
      return e.timestamp.year == _selectedDate!.year &&
          e.timestamp.month == _selectedDate!.month &&
          e.timestamp.day == _selectedDate!.day;
    }).toList();
  }

  Set<DateTime> get _encounterDates {
    final dates = <DateTime>{};
    for (final enc in widget.entry.encounters) {
      dates.add(
        DateTime(enc.timestamp.year, enc.timestamp.month, enc.timestamp.day),
      );
    }
    return dates;
  }

  Future<void> _showCalendarPicker() async {
    final encounters = widget.entry.encounters;
    if (encounters.isEmpty) return;

    final earliest = encounters
        .map((e) => e.timestamp)
        .reduce((a, b) => a.isBefore(b) ? a : b);
    final latest = encounters
        .map((e) => e.timestamp)
        .reduce((a, b) => a.isAfter(b) ? a : b);

    final picked = await showDatePicker(
      context: context,
      initialDate: _selectedDate ?? latest,
      firstDate: DateTime(earliest.year, earliest.month, earliest.day),
      lastDate: DateTime(latest.year, latest.month, latest.day),
      helpText: context.l10n.nodedexFilterByDateHelp,
      builder: (context, child) {
        return Theme(
          data: Theme.of(context).copyWith(
            colorScheme: Theme.of(context).colorScheme
                .copyWith(surface: context.background),
          ),
          child: child!,
        );
      },
    );

    if (!mounted) return;

    if (picked != null) {
      // Check if any encounters exist on this date.
      final hasEncounters = _encounterDates.contains(picked);
      setState(() {
        _selectedDate = picked;
        _currentPage = 0;
        if (!hasEncounters) {
          // Keep the filter set - user will see "No encounters on this date"
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final allEncounters = widget.entry.encounters.reversed.toList();
    final encounters = _filteredEncounters;
    final dateFormat = AppTimeFormat.dateAndTime(context);
    final pageSize = NodeDexConfig.encounterPageSize;
    final totalPages = (encounters.length / pageSize).ceil();

    // Clamp current page to valid range.
    var page = _currentPage;
    if (page >= totalPages && totalPages > 0) {
      page = totalPages - 1;
    }

    final startIndex = page * pageSize;
    final endIndex = encounters.isEmpty
        ? 0
        : (startIndex + pageSize).clamp(0, encounters.length);
    final pageItems = encounters.isEmpty
        ? <EncounterRecord>[]
        : encounters.sublist(startIndex, endIndex);

    return _StickyCardBody(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Activity bar chart (always shows all encounters, not filtered)
          _EncounterBarChart(
            encounters: allEncounters,
            selectedDate: _selectedDate,
            onDayTapped: (day) {
              setState(() {
                if (_selectedDate == day) {
                  _selectedDate = null; // Toggle off
                } else {
                  _selectedDate = day;
                }
                _currentPage = 0;
              });
            },
          ),

          const SizedBox(height: AppTheme.spacing16),

          // Signal sparkline (if any encounters have SNR data)
          if (allEncounters.any((e) => e.snr != null)) ...[
            _SignalSparkline(encounters: allEncounters),
            const SizedBox(height: AppTheme.spacing16),
          ],

          Row(
            children: [
              Icon(Icons.history, size: 12, color: context.textTertiary),
              const SizedBox(width: AppTheme.spacing4),
              Flexible(
                child: Text(
                  _selectedDate != null
                      ? AppTimeFormat.fullDate(context)
                            .format(_selectedDate!)
                            .toUpperCase()
                      : context.l10n.nodedexRecentLabel,
                  maxLines: 1,
                  softWrap: false,
                  overflow: TextOverflow.fade,
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                    color: _selectedDate != null
                        ? context.accentColor
                        : context.textTertiary,
                    letterSpacing: 0.8,
                  ),
                ),
              ),
              const SizedBox(width: AppTheme.spacing4),
              const SectionInfoButton(helpKey: 'encounters'),
            ],
          ),
          const SizedBox(height: AppTheme.spacing4),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              if (_selectedDate != null) ...[
                GestureDetector(
                  onTap: () {
                    setState(() {
                      _selectedDate = null;
                      _currentPage = 0;
                    });
                  },
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: context.accentColor.withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(AppTheme.radius6),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.close, size: 10, color: context.accentColor),
                        const SizedBox(width: AppTheme.spacing2),
                        Text(
                          context.l10n.nodedexClearFilter,
                          style: TextStyle(
                            fontSize: 9,
                            fontWeight: FontWeight.w600,
                            color: context.accentColor,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: AppTheme.spacing8),
              ],
              if (encounters.isNotEmpty) ...[
                Text(
                  context.l10n.nodedexEncounterCountLabel(encounters.length),
                  style: TextStyle(fontSize: 9, color: context.textTertiary),
                ),
                const SizedBox(width: AppTheme.spacing8),
              ],
              GestureDetector(
                onTap: _showCalendarPicker,
                child: Container(
                  padding: const EdgeInsets.all(AppTheme.spacing4),
                  decoration: BoxDecoration(
                    color: _selectedDate != null
                        ? context.accentColor.withValues(alpha: 0.1)
                        : Colors.transparent,
                    borderRadius: BorderRadius.circular(AppTheme.radius6),
                  ),
                  child: Icon(
                    Icons.calendar_month,
                    size: 14,
                    color: _selectedDate != null
                        ? context.accentColor
                        : context.textTertiary,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppTheme.spacing6),

          // Paginated encounter list
          if (pageItems.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Center(
                child: Text(
                  _selectedDate != null
                      ? context.l10n.nodedexNoEncountersOnDate
                      : context.l10n.nodedexNoEncountersRecorded,
                  style: TextStyle(
                    fontSize: 11,
                    color: context.textTertiary,
                    fontStyle: FontStyle.italic,
                  ),
                ),
              ),
            )
          else
            ...pageItems.map(
              (enc) =>
                  _CompactEncounterRow(encounter: enc, dateFormat: dateFormat),
            ),

          // Pagination footer
          if (totalPages > 1) ...[
            const SizedBox(height: AppTheme.spacing12),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                _PaginationButton(
                  icon: Icons.chevron_left,
                  enabled: page > 0,
                  onTap: () => setState(() => _currentPage = page - 1),
                ),
                const SizedBox(width: AppTheme.spacing12),
                Text(
                  '${page + 1} / $totalPages',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: context.textSecondary,
                    fontFamily: AppTheme.fontFamily,
                  ),
                ),
                const SizedBox(width: AppTheme.spacing12),
                _PaginationButton(
                  icon: Icons.chevron_right,
                  enabled: page < totalPages - 1,
                  onTap: () => setState(() => _currentPage = page + 1),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// Bar chart showing encounter frequency bucketed by day.
///
/// Each bar represents one day. Bar height = number of encounters that day.
/// Bar color encodes average signal quality (SNR) for that day's encounters:
///   green = strong signal, amber = moderate, red = weak, accent = no data.
class _EncounterBarChart extends StatelessWidget {
  final List<EncounterRecord> encounters;
  final DateTime? selectedDate;
  final ValueChanged<DateTime>? onDayTapped;

  const _EncounterBarChart({
    required this.encounters,
    this.selectedDate,
    this.onDayTapped,
  });

  @override
  Widget build(BuildContext context) {
    if (encounters.isEmpty) return const SizedBox.shrink();

    // Bucket encounters by day.
    final buckets = <DateTime, List<EncounterRecord>>{};
    for (final enc in encounters) {
      final day = DateTime(
        enc.timestamp.year,
        enc.timestamp.month,
        enc.timestamp.day,
      );
      buckets.putIfAbsent(day, () => []).add(enc);
    }

    // Sort days chronologically.
    final sortedDays = buckets.keys.toList()..sort();

    // Single-day: show a summary bubble instead of a lonely bar.
    if (sortedDays.length == 1) {
      return _SingleDaySummary(
        day: sortedDays.first,
        encounters: buckets[sortedDays.first]!,
      );
    }

    // Fill gaps - include days with zero encounters so the chart shows
    // the full timeline without misleading compressed gaps.
    final allDays = <DateTime>[];
    var current = sortedDays.first;
    final last = sortedDays.last;
    while (!current.isAfter(last)) {
      allDays.add(current);
      current = current.add(const Duration(days: 1));
    }

    // Cap to last 60 days for readability.
    final displayDays = allDays.length > 60
        ? allDays.sublist(allDays.length - 60)
        : allDays;

    // Find max count for normalization.
    int maxCount = 1;
    for (final day in displayDays) {
      final count = buckets[day]?.length ?? 0;
      if (count > maxCount) maxCount = count;
    }

    final barChartHeight = 80.0;
    final dayFormat = AppTimeFormat.monthDay(context);

    // Label positions - show first, last, and middle.
    final labelIndices = <int>{};
    labelIndices.addAll([0, displayDays.length - 1]);
    if (displayDays.length > 4) {
      labelIndices.add(displayDays.length ~/ 2);
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Chart
        SizedBox(
          height: barChartHeight,
          child: displayDays.length <= 7
              // Few days: center fixed-width bars so they don't stretch
              // into a solid wall of color.
              ? Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    for (int i = 0; i < displayDays.length; i++) ...[
                      GestureDetector(
                        onTap:
                            onDayTapped != null &&
                                (buckets[displayDays[i]]?.isNotEmpty ?? false)
                            ? () => onDayTapped!(displayDays[i])
                            : null,
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(
                            maxWidth: 32,
                            minWidth: 16,
                          ),
                          child: _ActivityBar(
                            count: buckets[displayDays[i]]?.length ?? 0,
                            maxCount: maxCount,
                            maxHeight: barChartHeight,
                            color: _barColor(context, buckets[displayDays[i]]),
                            highlighted: selectedDate == displayDays[i],
                          ),
                        ),
                      ),
                      if (i < displayDays.length - 1)
                        const SizedBox(width: AppTheme.spacing6),
                    ],
                  ],
                )
              // Many days: expand to fill width as before.
              : Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    for (int i = 0; i < displayDays.length; i++) ...[
                      Expanded(
                        child: GestureDetector(
                          onTap:
                              onDayTapped != null &&
                                  (buckets[displayDays[i]]?.isNotEmpty ?? false)
                              ? () => onDayTapped!(displayDays[i])
                              : null,
                          child: _ActivityBar(
                            count: buckets[displayDays[i]]?.length ?? 0,
                            maxCount: maxCount,
                            maxHeight: barChartHeight,
                            color: _barColor(context, buckets[displayDays[i]]),
                            highlighted: selectedDate == displayDays[i],
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
        ),

        const SizedBox(height: AppTheme.spacing4),

        // Date labels
        SizedBox(
          height: 14,
          child: Stack(
            children: [
              for (final idx in labelIndices)
                Positioned(
                  left:
                      (idx / (displayDays.length - 1)) *
                      (MediaQuery.of(context).size.width - 100) *
                      0.85,
                  child: Text(
                    dayFormat.format(displayDays[idx]),
                    style: TextStyle(
                      fontSize: 9,
                      color: context.textTertiary,
                      fontFamily: AppTheme.fontFamily,
                    ),
                  ),
                ),
            ],
          ),
        ),

        // Legend
        const SizedBox(height: AppTheme.spacing6),
        Row(
          children: [
            _LegendDot(
              color: _signalColor(context, 'good'),
              label: context.l10n.nodedexLegendStrong,
            ),
            const SizedBox(width: AppTheme.spacing10),
            _LegendDot(
              color: _signalColor(context, 'mid'),
              label: context.l10n.nodedexLegendFair,
            ),
            const SizedBox(width: AppTheme.spacing10),
            _LegendDot(
              color: _signalColor(context, 'weak'),
              label: context.l10n.nodedexLegendWeak,
            ),
            const SizedBox(width: AppTheme.spacing10),
            _LegendDot(
              color: context.accentColor.withValues(alpha: 0.5),
              label: context.l10n.nodedexLegendNoData,
            ),
          ],
        ),
      ],
    );
  }

  Color _barColor(BuildContext context, List<EncounterRecord>? dayEncounters) {
    if (dayEncounters == null || dayEncounters.isEmpty) {
      return context.accentColor.withValues(alpha: 0.15);
    }

    // Average SNR for the day.
    final snrValues = dayEncounters
        .where((e) => e.snr != null)
        .map((e) => e.snr!)
        .toList();

    if (snrValues.isEmpty) {
      return context.accentColor.withValues(alpha: 0.5);
    }

    final avgSnr = snrValues.reduce((a, b) => a + b) / snrValues.length;

    if (avgSnr >= 5) return _signalColor(context, 'good');
    if (avgSnr >= -5) return _signalColor(context, 'mid');
    return _signalColor(context, 'weak');
  }

  static Color _signalColor(BuildContext context, String level) {
    switch (level) {
      case 'good':
        return AppTheme.successGreen; // green
      case 'mid':
        return AppTheme.warningYellow; // amber
      case 'weak':
        return AppTheme.errorRed;
      default:
        return context.accentColor;
    }
  }
}

/// Summary bubble shown when all encounters fall on a single day.
///
/// Replaces the lonely single-bar chart with a centered, informative
/// display showing the count, date, and signal quality breakdown.
class _SingleDaySummary extends StatelessWidget {
  final DateTime day;
  final List<EncounterRecord> encounters;

  const _SingleDaySummary({required this.day, required this.encounters});

  @override
  Widget build(BuildContext context) {
    final dayFormat = AppTimeFormat.weekdayDate(context, withYear: false);
    final count = encounters.length;

    // Signal quality breakdown.
    int strong = 0;
    int fair = 0;
    int weak = 0;
    int noData = 0;
    for (final enc in encounters) {
      if (enc.snr == null) {
        noData++;
      } else if (enc.snr! >= 5) {
        strong++;
      } else if (enc.snr! >= -5) {
        fair++;
      } else {
        weak++;
      }
    }

    return Container(
      padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 20),
      decoration: BoxDecoration(
        color: context.accentColor.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(AppTheme.radius12),
        border: Border.all(color: context.accentColor.withValues(alpha: 0.12)),
      ),
      child: Column(
        children: [
          // Large count
          Text(
            context.formatCount(count),
            style: TextStyle(
              fontSize: 32,
              fontWeight: FontWeight.w700,
              color: context.accentColor,
              fontFamily: AppTheme.fontFamily,
              height: 1,
            ),
          ),
          const SizedBox(height: AppTheme.spacing4),
          Text(
            context.l10n.nodedexEncountersLabel,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w500,
              color: context.textSecondary,
            ),
          ),
          const SizedBox(height: AppTheme.spacing2),
          Text(
            dayFormat.format(day),
            style: TextStyle(
              fontSize: 11,
              color: context.textTertiary,
              fontFamily: AppTheme.fontFamily,
            ),
          ),
          const SizedBox(height: AppTheme.spacing12),
          // Signal quality breakdown bar
          ClipRRect(
            borderRadius: BorderRadius.circular(AppTheme.radius3),
            child: SizedBox(
              height: 6,
              child: Row(
                children: [
                  if (strong > 0)
                    Expanded(
                      flex: strong,
                      child: Container(color: AppTheme.successGreen),
                    ),
                  if (fair > 0)
                    Expanded(
                      flex: fair,
                      child: Container(color: AppTheme.warningYellow),
                    ),
                  if (weak > 0)
                    Expanded(
                      flex: weak,
                      child: Container(color: AppTheme.errorRed),
                    ),
                  if (noData > 0)
                    Expanded(
                      flex: noData,
                      child: Container(
                        color: context.accentColor.withValues(alpha: 0.3),
                      ),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: AppTheme.spacing8),
          // Legend row
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (strong > 0) ...[
                _LegendDot(
                  color: AppTheme.successGreen,
                  label: '$strong',
                ), // lint-allow: hardcoded-string
                const SizedBox(width: AppTheme.spacing10),
              ],
              if (fair > 0) ...[
                _LegendDot(
                  color: AppTheme.warningYellow,
                  label: '$fair',
                ), // lint-allow: hardcoded-string
                const SizedBox(width: AppTheme.spacing10),
              ],
              if (weak > 0) ...[
                _LegendDot(
                  color: AppTheme.errorRed,
                  label: '$weak',
                ), // lint-allow: hardcoded-string
                const SizedBox(width: AppTheme.spacing10),
              ],
              if (noData > 0)
                _LegendDot(
                  color: context.accentColor.withValues(alpha: 0.3),
                  label: '$noData', // lint-allow: hardcoded-string
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Single bar in the activity chart.
class _ActivityBar extends StatelessWidget {
  final int count;
  final int maxCount;
  final double maxHeight;
  final Color color;
  final bool highlighted;

  const _ActivityBar({
    required this.count,
    required this.maxCount,
    required this.maxHeight,
    required this.color,
    this.highlighted = false,
  });

  @override
  Widget build(BuildContext context) {
    final fraction = count / maxCount;
    // Minimum visible height for non-zero days.
    final barHeight = count > 0
        ? math.max(3.0, fraction * (maxHeight - 4))
        : 0.0;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 0.5),
      child: Tooltip(
        message: context.l10n.nodedexEncounterCountLabel(count),
        child: Container(
          height: barHeight,
          decoration: BoxDecoration(
            color: color,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(2)),
            border: highlighted
                ? Border.all(color: context.accentColor, width: 1.5)
                : null,
          ),
        ),
      ),
    );
  }
}

/// Legend dot + label for the bar chart.
class _LegendDot extends StatelessWidget {
  final Color color;
  final String label;

  const _LegendDot({required this.color, required this.label});

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 6,
          height: 6,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: AppTheme.spacing3),
        Text(label, style: TextStyle(fontSize: 9, color: context.textTertiary)),
      ],
    );
  }
}

/// Mini sparkline showing SNR trend over the most recent encounters.
class _SignalSparkline extends StatelessWidget {
  final List<EncounterRecord> encounters;

  const _SignalSparkline({required this.encounters});

  @override
  Widget build(BuildContext context) {
    // Take last 30 encounters with SNR, chronological order.
    final withSnr = encounters
        .where((e) => e.snr != null)
        .toList()
        .reversed
        .take(30)
        .toList();

    if (withSnr.length < 2) return const SizedBox.shrink();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(
              Icons.signal_cellular_alt,
              size: 12,
              color: context.textTertiary,
            ),
            const SizedBox(width: AppTheme.spacing4),
            Text(
              context.l10n.nodedexSnrTrend,
              style: TextStyle(
                fontSize: 10,
                fontWeight: FontWeight.w700,
                color: context.textTertiary,
                letterSpacing: 0.8,
              ),
            ),
            const Spacer(),
            Text(
              context.l10n.nodedexLastReadings(withSnr.length),
              style: TextStyle(fontSize: 9, color: context.textTertiary),
            ),
          ],
        ),
        const SizedBox(height: AppTheme.spacing6),
        SizedBox(
          height: 40,
          child: CustomPaint(
            size: const Size(double.infinity, 40),
            painter: _SparklinePainter(
              values: withSnr.map((e) => e.snr!.toDouble()).toList(),
              lineColor: context.accentColor,
              fillColor: context.accentColor.withValues(alpha: 0.1),
            ),
          ),
        ),
      ],
    );
  }
}

/// CustomPainter for the SNR sparkline.
class _SparklinePainter extends CustomPainter {
  final List<double> values;
  final Color lineColor;
  final Color fillColor;

  _SparklinePainter({
    required this.values,
    required this.lineColor,
    required this.fillColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (values.length < 2) return;

    final minVal = values.reduce(math.min);
    final maxVal = values.reduce(math.max);
    final range = maxVal - minVal;
    final effectiveRange = range < 1 ? 1.0 : range;

    final linePaint = Paint()
      ..color = lineColor
      ..strokeWidth = 1.5
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;

    final fillPaint = Paint()
      ..color = fillColor
      ..style = PaintingStyle.fill;

    final path = Path();
    final fillPath = Path();

    for (int i = 0; i < values.length; i++) {
      final x = (i / (values.length - 1)) * size.width;
      final normalized = (values[i] - minVal) / effectiveRange;
      final y = size.height - (normalized * (size.height - 4)) - 2;

      if (i == 0) {
        path.moveTo(x, y);
        fillPath.moveTo(x, size.height);
        fillPath.lineTo(x, y);
      } else {
        path.lineTo(x, y);
        fillPath.lineTo(x, y);
      }
    }

    // Close fill path along the bottom.
    fillPath.lineTo(size.width, size.height);
    fillPath.close();

    canvas.drawPath(fillPath, fillPaint);
    canvas.drawPath(path, linePaint);

    // Draw dot on the most recent value (last point).
    final lastX = size.width;
    final lastNorm = (values.last - minVal) / effectiveRange;
    final lastY = size.height - (lastNorm * (size.height - 4)) - 2;
    canvas.drawCircle(Offset(lastX, lastY), 3, Paint()..color = lineColor);
  }

  @override
  bool shouldRepaint(covariant _SparklinePainter oldDelegate) {
    return values != oldDelegate.values || lineColor != oldDelegate.lineColor;
  }
}

/// Compact row for a recent encounter - one line with date and metrics.
class _CompactEncounterRow extends StatelessWidget {
  final EncounterRecord encounter;
  final DateFormat dateFormat;

  const _CompactEncounterRow({
    required this.encounter,
    required this.dateFormat,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Row(
        children: [
          // Colored signal dot
          Container(
            width: 6,
            height: 6,
            decoration: BoxDecoration(
              color: _dotColor(context),
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: AppTheme.spacing8),
          // Date
          Text(
            dateFormat.format(encounter.timestamp),
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w500,
              color: context.textPrimary,
              fontFamily: AppTheme.fontFamily,
            ),
          ),
          const Spacer(),
          // Metrics
          if (encounter.snr != null)
            _CompactMetric(
              label: context.l10n.nodedexSnrLabel,
              value: '${encounter.snr}',
              context: context,
            ),
          if (encounter.rssi != null) ...[
            const SizedBox(width: AppTheme.spacing8),
            _CompactMetric(
              label: context.l10n.nodedexRssiLabel,
              value: '${encounter.rssi}',
              context: context,
            ),
          ],
          if (encounter.distanceMeters != null) ...[
            const SizedBox(width: AppTheme.spacing8),
            _CompactMetric(
              label: context.l10n.nodedexRngLabel,
              value: _shortDist(context, encounter.distanceMeters!),
              context: context,
            ),
          ],
        ],
      ),
    );
  }

  Color _dotColor(BuildContext context) {
    if (encounter.snr == null) {
      return context.textTertiary.withValues(alpha: 0.4);
    }
    if (encounter.snr! >= 5) return AppTheme.successGreen;
    if (encounter.snr! >= -5) return AppTheme.warningYellow;
    return AppTheme.errorRed;
  }

  String _shortDist(BuildContext context, double meters) {
    if (meters >= 1000) {
      return context.l10n.nodedexDistanceKilometers(
        (meters / 1000).toStringAsFixed(1),
      );
    }
    return context.l10n.nodedexDistanceMeters(meters.round().toString());
  }
}

/// Tiny inline metric for compact encounter rows.
class _CompactMetric extends StatelessWidget {
  final String label;
  final String value;
  final BuildContext context;

  const _CompactMetric({
    required this.label,
    required this.value,
    required this.context,
  });

  @override
  Widget build(BuildContext _) {
    return Text.rich(
      TextSpan(
        children: [
          TextSpan(
            text: '$label ', // lint-allow: hardcoded-string
            style: TextStyle(fontSize: 9, color: context.textTertiary),
          ),
          TextSpan(
            text: value,
            style: TextStyle(
              fontSize: 9,
              fontWeight: FontWeight.w600,
              color: context.textSecondary,
              fontFamily: AppTheme.fontFamily,
            ),
          ),
        ],
      ),
    );
  }
}

// =============================================================================
// Co-seen Nodes Card
// =============================================================================

/// Body content for constellation links, used below the pinned header.
///
/// Pagination is self-contained - controls render at the bottom of the list.
class _CoSeenNodesBody extends ConsumerStatefulWidget {
  final NodeDexEntry entry;

  const _CoSeenNodesBody({required this.entry});

  @override
  ConsumerState<_CoSeenNodesBody> createState() => _CoSeenNodesBodyState();
}

class _CoSeenNodesBodyState extends ConsumerState<_CoSeenNodesBody> {
  int _currentPage = 0;

  @override
  void didUpdateWidget(covariant _CoSeenNodesBody oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Reset page if data changed and current page is out of range.
    final pageSize = NodeDexConfig.coSeenPageSize;
    final totalPages =
        (ref
                    .read(
                      nodeDexRecentCoSeenLinksProvider(widget.entry.nodeNum),
                    )
                    .length /
                pageSize)
            .ceil();
    if (_currentPage >= totalPages && totalPages > 0) {
      _currentPage = totalPages - 1;
    }
  }

  @override
  Widget build(BuildContext context) {
    final nodes = ref.watch(nodesProvider);
    final pageSize = NodeDexConfig.coSeenPageSize;
    final dateFormat = AppTimeFormat.fullDate(context);
    final coSeenSorted = ref.watch(
      nodeDexRecentCoSeenLinksProvider(widget.entry.nodeNum),
    );

    final totalCount = coSeenSorted.length;
    final totalPages = (totalCount / pageSize).ceil();

    // Clamp current page to valid range.
    var page = _currentPage;
    if (page >= totalPages && totalPages > 0) {
      page = totalPages - 1;
    }

    final startIndex = page * pageSize;
    final endIndex = (startIndex + pageSize).clamp(0, totalCount);
    final pageItems = coSeenSorted.sublist(startIndex, endIndex);

    return _StickyCardBody(
      child: Column(
        children: [
          Text(
            context.l10n.nodedexCoSeenDescription,
            style: TextStyle(fontSize: 12, color: context.textTertiary),
          ),
          const SizedBox(height: AppTheme.spacing8),
          ...pageItems.map((coSeen) {
            final relationship = coSeen.relationship;
            final coSeenNode = nodes[coSeen.otherNodeNum];
            final coSeenEntry = ref.watch(
              nodeDexEntryProvider(coSeen.otherNodeNum),
            );
            final name =
                coSeenNode?.displayName ??
                coSeenEntry?.lastKnownName ??
                NodeDisplayNameResolver.defaultName(coSeen.otherNodeNum);

            return Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Material(
                color: Colors.transparent,
                child: InkWell(
                  onTap: () {
                    AppLogging.nodeDex(
                      'Constellation link tapped: '
                      '${widget.entry.nodeNum} -> ${coSeen.otherNodeNum} '
                      '(co-seen ${relationship.count} times)',
                    );
                    HapticFeedback.selectionClick();
                    EdgeDetailSheet.show(
                      context: context,
                      fromNodeNum: widget.entry.nodeNum,
                      toNodeNum: coSeen.otherNodeNum,
                      relationship: relationship,
                      onOpenNodeDetail: (nodeNum) {
                        Navigator.of(context).push(nodeDexDetailRoute(nodeNum));
                      },
                    );
                  },
                  borderRadius: BorderRadius.circular(AppTheme.radius10),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 2),
                    child: Row(
                      children: [
                        SigilAvatar(
                          sigil: coSeenEntry?.sigil,
                          nodeNum: coSeen.otherNodeNum,
                          size: 32,
                        ),
                        const SizedBox(width: AppTheme.spacing10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                name,
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w500,
                                  color: context.textPrimary,
                                ),
                              ),
                              const SizedBox(height: AppTheme.spacing2),
                              Row(
                                children: [
                                  Icon(
                                    Icons.schedule,
                                    size: 10,
                                    color: context.textTertiary,
                                  ),
                                  const SizedBox(width: AppTheme.spacing3),
                                  Text(
                                    dateFormat.format(relationship.lastSeen),
                                    style: TextStyle(
                                      fontSize: 10,
                                      color: context.textTertiary,
                                    ),
                                  ),
                                  if (relationship.messageCount > 0) ...[
                                    const SizedBox(width: AppTheme.spacing8),
                                    Icon(
                                      Icons.chat_bubble_outline,
                                      size: 10,
                                      color: context.textTertiary,
                                    ),
                                    const SizedBox(width: AppTheme.spacing3),
                                    Text(
                                      context.formatCount(
                                        relationship.messageCount,
                                      ),
                                      style: TextStyle(
                                        fontSize: 10,
                                        color: context.textTertiary,
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ],
                          ),
                        ),
                        Tooltip(
                          message: context.l10n.nodedexSeenTogetherCount(
                            relationship.count,
                          ),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: context.accentColor.withValues(alpha: 0.1),
                              borderRadius: BorderRadius.circular(
                                AppTheme.radius10,
                              ),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.visibility_outlined,
                                  size: 10,
                                  color: context.accentColor,
                                ),
                                const SizedBox(width: AppTheme.spacing3),
                                Text(
                                  context.formatCount(relationship.count),
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w600,
                                    color: context.accentColor,
                                    fontFamily: AppTheme.fontFamily,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(width: AppTheme.spacing4),
                        Icon(
                          Icons.chevron_right,
                          size: 16,
                          color: context.textTertiary.withValues(alpha: 0.4),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            );
          }),

          // Pagination footer
          if (totalPages > 1) ...[
            const SizedBox(height: AppTheme.spacing12),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                _PaginationButton(
                  icon: Icons.chevron_left,
                  enabled: page > 0,
                  onTap: () {
                    AppLogging.nodeDex(
                      'Constellation page changed to $page/$totalPages '
                      'for node ${widget.entry.nodeNum}',
                    );
                    setState(() => _currentPage = page - 1);
                  },
                ),
                const SizedBox(width: AppTheme.spacing12),
                Text(
                  '${page + 1} / $totalPages',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: context.textSecondary,
                    fontFamily: AppTheme.fontFamily,
                  ),
                ),
                const SizedBox(width: AppTheme.spacing12),
                _PaginationButton(
                  icon: Icons.chevron_right,
                  enabled: page < totalPages - 1,
                  onTap: () {
                    AppLogging.nodeDex(
                      'Constellation page changed to ${page + 2}/$totalPages '
                      'for node ${widget.entry.nodeNum}',
                    );
                    setState(() => _currentPage = page + 1);
                  },
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _PaginationButton extends StatelessWidget {
  final IconData icon;
  final bool enabled;
  final VoidCallback onTap;

  const _PaginationButton({
    required this.icon,
    required this.enabled,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: enabled ? onTap : null,
      child: Container(
        width: 32,
        height: 32,
        decoration: BoxDecoration(
          color: enabled
              ? context.accentColor.withValues(alpha: 0.1)
              : context.card,
          borderRadius: BorderRadius.circular(AppTheme.radius8),
          border: Border.all(
            color: enabled
                ? context.accentColor.withValues(alpha: 0.3)
                : context.border.withValues(alpha: 0.2),
          ),
        ),
        child: Icon(
          icon,
          size: 18,
          color: enabled ? context.accentColor : context.textTertiary,
        ),
      ),
    );
  }
}

// =============================================================================
// Device Info Card
// =============================================================================

class _DeviceInfoCard extends StatelessWidget {
  final MeshNode node;

  const _DeviceInfoCard({required this.node});

  @override
  Widget build(BuildContext context) {
    final hasDeviceInfo =
        node.hardwareModel != null ||
        node.firmwareVersion != null ||
        node.batteryLevel != null;

    if (!hasDeviceInfo) return const SizedBox.shrink();

    return NodeDexCard(
      title: context.l10n.nodedexDeviceTitle,
      icon: Icons.developer_board_outlined,
      helpKey: 'device',
      child: Column(
        children: [
          if (node.hardwareModel != null)
            _InfoRow(
              label: context.l10n.nodedexHardwareLabel,
              value: node.hardwareModel!,
              icon: Icons.memory,
            ),
          if (node.firmwareVersion != null)
            _InfoRow(
              label: context.l10n.nodedexFirmwareLabel,
              value: node.firmwareVersion!,
              icon: Icons.system_update_outlined,
            ),
          if (node.batteryLevel != null)
            _InfoRow(
              label: context.l10n.nodedexBatteryLabel,
              value: '${node.batteryLevel}%',
              icon: Icons.battery_std,
              valueColor: _batteryColor(node.batteryLevel!),
            ),
          if (node.uptimeSeconds != null)
            _InfoRow(
              label: context.l10n.nodedexUptimeLabel,
              value: _formatUptime(node.uptimeSeconds!),
              icon: Icons.timer_outlined,
            ),
          if (node.channelUtilization != null)
            _InfoRow(
              label: context.l10n.nodedexChannelUtilLabel,
              value: '${node.channelUtilization!.toStringAsFixed(1)}%',
              icon: Icons.bar_chart,
            ),
          if (node.airUtilTx != null)
            _InfoRow(
              label: context.l10n.nodedexAirUtilTxLabel,
              value: '${node.airUtilTx!.toStringAsFixed(1)}%',
              icon: Icons.cell_tower,
            ),
        ],
      ),
    );
  }

  Color _batteryColor(int level) {
    if (level > 50) return AccentColors.green;
    if (level > 20) return AccentColors.orange;
    return AccentColors.red;
  }

  String _formatUptime(int seconds) {
    if (seconds >= 86400) {
      final days = seconds ~/ 86400;
      final hours = (seconds % 86400) ~/ 3600;
      return '${days}d ${hours}h';
    }
    if (seconds >= 3600) {
      final hours = seconds ~/ 3600;
      final mins = (seconds % 3600) ~/ 60;
      return '${hours}h ${mins}m';
    }
    final mins = seconds ~/ 60;
    return '${mins}m';
  }
}

/// Card showing MRRP services advertised by a peer.
class _MrrpServicesCard extends StatelessWidget {
  final NodeDexEntry entry;

  const _MrrpServicesCard({required this.entry});

  @override
  Widget build(BuildContext context) {
    final ids = entry.mrrpServiceIds;
    if (ids == null || ids.isEmpty) return const SizedBox.shrink();

    final serviceIds = ids
        .split(',') // lint-allow: hardcoded-string
        .map((s) => int.tryParse(s.trim()))
        .whereType<int>()
        .toList();

    if (serviceIds.isEmpty) return const SizedBox.shrink();

    return NodeDexCard(
      title: context.l10n.nodedexMrrpServicesTitle,
      icon: Icons.hub_outlined,
      helpKey: 'mrrp_services',
      child: Column(
        children: [
          for (final id in serviceIds)
            _InfoRow(
              label: MrrpServiceId.nameOf(id),
              value: '0x${id.toRadixString(16).padLeft(8, '0')}', // lint-allow: hardcoded-string
              icon: Icons.miscellaneous_services_outlined,
            ),
        ],
      ),
    );
  }
}

// =============================================================================
// Shared Card Widgets
// =============================================================================

// =============================================================================
// Sticky Card Header Delegate - pinned header for long scrollable sections
// =============================================================================

/// Persistent header delegate for NodeDex detail sections that can be long
/// (encounters, constellation links). Renders with the card styling and
/// pins at the top of the scroll view so the section context is never lost.
class _NodeDexStickyHeaderDelegate extends SliverPersistentHeaderDelegate {
  final String title;
  final IconData icon;
  final String helpKey;

  _NodeDexStickyHeaderDelegate({
    required this.title,
    required this.icon,
    required this.helpKey,
  });

  @override
  Widget build(
    BuildContext context,
    double shrinkOffset,
    bool overlapsContent,
  ) {
    final isPinned = shrinkOffset > 0 || overlapsContent;

    final borderRadius = BorderRadius.vertical(
      top: Radius.circular(isPinned ? 0 : 16),
    );

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: ClipRRect(
        borderRadius: borderRadius,
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
          child: Container(
            height: maxExtent,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            decoration: BoxDecoration(
              color: isPinned
                  ? context.card.withValues(alpha: 0.95)
                  : context.card,
              borderRadius: borderRadius,
              border: Border(
                top: BorderSide(
                  color: context.border.withValues(alpha: 0.15),
                  width: 0.5,
                ),
                left: BorderSide(
                  color: context.border.withValues(alpha: 0.15),
                  width: 0.5,
                ),
                right: BorderSide(
                  color: context.border.withValues(alpha: 0.15),
                  width: 0.5,
                ),
              ),
              boxShadow: isPinned
                  ? [
                      BoxShadow(
                        color: context.background.withValues(alpha: 0.4),
                        blurRadius: 8,
                        offset: const Offset(0, 2),
                      ),
                    ]
                  : null,
            ),
            child: Center(
              child: SectionTitle(
                title: title,
                leadingIcon: icon,
                helpSheetBuilder: (ctx) =>
                    NodeDexHelpSheetBody(helpKey: helpKey),
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  double get maxExtent => 44;

  @override
  double get minExtent => 44;

  @override
  bool shouldRebuild(covariant _NodeDexStickyHeaderDelegate oldDelegate) {
    return title != oldDelegate.title ||
        icon != oldDelegate.icon ||
        helpKey != oldDelegate.helpKey;
  }
}

// =============================================================================
// Sticky Card Body - content below a pinned header
// =============================================================================

/// Container for card body content that pairs with [_NodeDexStickyHeaderDelegate].
///
/// Provides the bottom half of the card styling (bottom rounded corners,
/// side and bottom borders, padding) to visually complete the card
/// started by the pinned header.
class _StickyCardBody extends StatelessWidget {
  final Widget child;

  const _StickyCardBody({required this.child});

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(left: 16, right: 16, bottom: 4),
      padding: const EdgeInsets.fromLTRB(AppTheme.spacing16, 8, 16, 16),
      decoration: BoxDecoration(
        color: context.card,
        borderRadius: const BorderRadius.vertical(bottom: Radius.circular(16)),
        border: Border(
          bottom: BorderSide(
            color: context.border.withValues(alpha: 0.15),
            width: 0.5,
          ),
          left: BorderSide(
            color: context.border.withValues(alpha: 0.15),
            width: 0.5,
          ),
          right: BorderSide(
            color: context.border.withValues(alpha: 0.15),
            width: 0.5,
          ),
        ),
      ),
      child: child,
    );
  }
}

// =============================================================================
// Detail screen entrance animation
// =============================================================================

/// Wraps a detail screen section with a staggered fade + slide-up entrance.
///
/// Each section fades in and rises subtly from below with a cascading
/// delay based on [index]. The animation plays once on mount and does
/// not replay. When [reduceMotion] is true, the child renders instantly
/// with no animation.
class _DetailEntrance extends StatefulWidget {
  /// Stagger index - controls the delay before this section animates in.
  final int index;

  /// Whether to skip animation entirely.
  final bool reduceMotion;

  /// The content to animate in.
  final Widget child;

  const _DetailEntrance({
    required this.index,
    required this.reduceMotion,
    required this.child,
  });

  @override
  State<_DetailEntrance> createState() => _DetailEntranceState();
}

class _DetailEntranceState extends State<_DetailEntrance>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<double> _fade;
  late final Animation<Offset> _slide;

  @override
  void initState() {
    super.initState();

    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 280),
    );

    _fade = CurvedAnimation(
      parent: _controller,
      curve: const Interval(0.0, 0.8, curve: Curves.easeOut),
    );

    _slide = Tween<Offset>(
      begin: const Offset(0.0, 0.06),
      end: Offset.zero,
    ).animate(CurvedAnimation(parent: _controller, curve: Curves.easeOutCubic));

    if (widget.reduceMotion) {
      _controller.value = 1.0;
    } else {
      // Stagger: 60ms per section, capped at 600ms.
      final delay = math.min(widget.index * 60, 600);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (delay == 0) {
          _controller.forward();
        } else {
          Future.delayed(Duration(milliseconds: delay), () {
            if (!mounted) return;
            _controller.forward();
          });
        }
      });
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.reduceMotion) return widget.child;

    return FadeTransition(
      opacity: _fade,
      child: SlideTransition(position: _slide, child: widget.child),
    );
  }
}

/// Informational banner surfaced above the DISCOVERY card when a
/// node's Meshtastic User.public_key has rotated. The entry's stats
/// are preserved across the rotation (the physical device is
/// continuous); the banner exists only so the user knows the
/// cryptographic identity changed. Tapping "View identity changes"
/// opens the compact [_IdentityChangesSheet] listing the prior
/// pubkeys with the dates they rotated.
class _IdentityChangedBanner extends StatelessWidget {
  final NodeDexEntry entry;
  final int nodeNum;

  const _IdentityChangedBanner({required this.entry, required this.nodeNum});

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final count = entry.identityChangeCount;
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppTheme.spacing16,
        AppTheme.spacing8,
        AppTheme.spacing16,
        0,
      ),
      child: StatusBanner(
        type: StatusBannerType.info,
        icon: Icons.fingerprint,
        title: l10n.nodedexIdentityChangedBannerTitle(count),
        subtitle: l10n.nodedexIdentityChangedViewChangesAction,
        onTap: () {
          HapticFeedback.lightImpact();
          _showIdentityChangesSheet(context, nodeNum);
        },
      ),
    );
  }
}

void _showIdentityChangesSheet(BuildContext context, int nodeNum) {
  AppBottomSheet.showScrollable<void>(
    context: context,
    title: context.l10n.nodedexIdentityChangesSheetTitle,
    initialChildSize: 0.55,
    minChildSize: 0.3,
    maxChildSize: 0.9,
    builder: (controller) =>
        _IdentityChangesSheet(nodeNum: nodeNum, scrollController: controller),
  );
}

class _IdentityChangesSheet extends ConsumerWidget {
  final int nodeNum;
  final ScrollController scrollController;

  const _IdentityChangesSheet({
    required this.nodeNum,
    required this.scrollController,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final changesAsync = ref.watch(nodeDexIdentityChangesProvider(nodeNum));
    return changesAsync.when(
      data: (changes) {
        if (changes.isEmpty) {
          return ListView(
            controller: scrollController,
            padding: const EdgeInsets.fromLTRB(
              AppTheme.spacing24,
              AppTheme.spacing16,
              AppTheme.spacing24,
              AppTheme.spacing24,
            ),
            children: [
              Text(
                l10n.nodedexIdentityChangesEmpty,
                style: TextStyle(
                  fontSize: 14,
                  color: context.textSecondary,
                  fontFamily: AppTheme.fontFamily,
                ),
              ),
            ],
          );
        }

        final dateFmt = DateFormat.yMMMd(
          Localizations.localeOf(context).toLanguageTag(),
        ).add_Hm();

        final rows = <InfoTableRow>[
          for (final change in changes)
            InfoTableRow(
              icon: Icons.fingerprint,
              label: dateFmt.format(change.timestamp),
              value: change.previousPubkeyFingerprint != null
                  ? l10n.nodedexIdentityChangePubkeyPair(
                      change.previousPubkeyFingerprint!,
                      change.newPubkeyFingerprint,
                    )
                  : l10n.nodedexIdentityChangePubkeyFromUnknown(
                      change.newPubkeyFingerprint,
                    ),
            ),
        ];

        return ListView(
          controller: scrollController,
          padding: const EdgeInsets.fromLTRB(
            AppTheme.spacing16,
            AppTheme.spacing8,
            AppTheme.spacing16,
            AppTheme.spacing24,
          ),
          children: [InfoTable(rows: rows)],
        );
      },
      loading: () => const Center(
        child: Padding(
          padding: EdgeInsets.all(AppTheme.spacing24),
          child: CircularProgressIndicator(),
        ),
      ),
      error: (e, _) => Padding(
        padding: const EdgeInsets.all(AppTheme.spacing24),
        child: Text('$e', style: TextStyle(color: context.textSecondary)),
      ),
    );
  }
}

/// An info row used in stat cards.
class _InfoRow extends StatelessWidget {
  final String label;
  final String value;
  final IconData icon;
  final Color? valueColor;

  const _InfoRow({
    required this.label,
    required this.value,
    required this.icon,
    this.valueColor,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: AppTheme.spacing10),
      child: Row(
        children: [
          Icon(
            icon,
            size: 14,
            color: context.textTertiary.withValues(alpha: 0.6),
          ),
          const SizedBox(width: AppTheme.spacing10),
          Text(
            label,
            style: TextStyle(fontSize: 13, color: context.textSecondary),
          ),
          const Spacer(),
          Text(
            value,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: valueColor ?? context.textPrimary,
              fontFamily: AppTheme.fontFamily,
            ),
          ),
        ],
      ),
    );
  }
}

class _MessagesInfoRow extends ConsumerWidget {
  final int nodeNum;

  const _MessagesInfoRow({required this.nodeNum});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final messages = ref.watch(messagesProvider);
    var count = 0;
    for (final m in messages) {
      if (m.isEmoji) continue;
      if (m.from == nodeNum || m.to == nodeNum) count++;
    }
    return _InfoRow(
      label: context.l10n.nodedexMessagesLabel,
      value: context.formatCount(count),
      icon: Icons.chat_bubble_outline,
    );
  }
}
