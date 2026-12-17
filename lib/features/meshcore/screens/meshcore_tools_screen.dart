// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)
// lint-allow: haptic-feedback - GestureDetector onTap delegates to parent callback

import '../../../core/l10n/l10n_extension.dart';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/logging.dart';
import '../../../core/meshcore_constants.dart';
import '../../../core/safety/lifecycle_mixin.dart';
import '../../../core/theme.dart';
import '../../../core/widgets/animated_empty_state.dart';
import '../../../core/widgets/app_bottom_sheet.dart';
import '../../../core/widgets/bottom_action_bar.dart';
import '../../../core/widgets/glass_scaffold.dart';
import '../../../core/widgets/info_table.dart';
import '../../../core/widgets/primary_gradient_button.dart';
import '../../../core/widgets/search_filter_header.dart';
import '../../../core/widgets/section_header.dart';
import '../../../core/widgets/settings_primitives.dart';
import '../../../core/widgets/status_banner.dart';

import 'package:share_plus/share_plus.dart';

import '../../../providers/app_providers.dart';
import '../../../providers/meshcore_message_providers.dart';
import '../../../providers/meshcore_providers.dart';
import '../../../core/widgets/chip_selector.dart';
import '../../../providers/meshcore_battery_chemistry_provider.dart';
import '../../../services/meshcore/diagnostics/meshcore_diagnostics_bundle_service.dart';
import '../../../services/meshcore/protocol/meshcore_messages.dart';
import '../../../services/meshcore/routing/meshcore_trace_path.dart';
import '../../../services/meshcore/storage/meshcore_battery_chemistry.dart';
import '../../../services/meshcore/storage/meshcore_battery_chemistry_store.dart';
import '../../../utils/encoding.dart';
import '../../../utils/snackbar.dart';
import '../../../models/meshcore_contact.dart';
import '../../navigation/meshcore_shell.dart';
import '../contact_l10n.dart';
import '../../debug/app_log_screen.dart';
import 'meshcore_ble_debug_log_screen.dart';
import 'meshcore_transport_status_screen.dart';
import '../widgets/meshcore_chat_traffic_card.dart';
import '../widgets/meshcore_radio_stats_card.dart';
import '../widgets/meshcore_trace_route_builder.dart';
import '../../../services/haptic_service.dart';
import 'meshcore_discovery_screen.dart';
import 'meshcore_frame_log_screen.dart';
import 'meshcore_frequency_scan_screen.dart';

/// MeshCore Tools screen.
///
/// Provides access to MeshCore diagnostic and analysis tools.
class MeshCoreToolsScreen extends ConsumerStatefulWidget {
  const MeshCoreToolsScreen({super.key});

  @override
  ConsumerState<MeshCoreToolsScreen> createState() =>
      _MeshCoreToolsScreenState();
}

class _MeshCoreToolsScreenState extends ConsumerState<MeshCoreToolsScreen>
    with LifecycleSafeMixin {
  bool _isRefreshing = false;

  @override
  void initState() {
    super.initState();
    AppLogging.meshcore('event=screen.opened name=tools');
  }

  @override
  Widget build(BuildContext context) {
    final linkStatus = ref.watch(linkStatusProvider);
    final isConnected = linkStatus.isConnected;
    final deviceName =
        linkStatus.deviceName ?? context.l10n.meshcoreMeshCoreDevice;
    final selfInfoState = ref.watch(meshCoreSelfInfoProvider);
    final battInfoState = ref.watch(meshCoreBatteryProvider);

    if (!isConnected) {
      return GlassScaffold.body(
        leading: const MeshCoreHamburgerMenuButton(),
        title: context.l10n.meshcoreToolsTitle,
        actions: const [MeshCoreDeviceStatusButton()],
        body: AnimatedEmptyState(
          config: AnimatedEmptyStateConfig(
            icons: const [
              Icons.link_off_rounded,
              Icons.build_outlined,
              Icons.router_outlined,
              Icons.info_outline_rounded,
              Icons.battery_unknown_rounded,
              Icons.settings_input_antenna_rounded,
            ],
            taglines: [
              context.l10n.meshcoreDisconnectedToolsDescription,
              context.l10n.meshcoreViewDeviceInfo,
              context.l10n.meshcoreMonitorPowerStorage,
            ],
            titlePrefix: '',
            titleKeyword: context.l10n.meshcoreDisconnectedToolsTitle,
            titleSuffix: '',
          ),
        ),
      );
    }

    return GlassScaffold.body(
      hasScrollBody: true,
      leading: const MeshCoreHamburgerMenuButton(),
      title: context.l10n.meshcoreToolsTitle,
      actions: const [MeshCoreDeviceStatusButton()],
      body: RefreshIndicator(
        onRefresh: _refreshDeviceInfo,
        child: ListView(
          padding: const EdgeInsets.symmetric(vertical: AppTheme.spacing8),
          children: [
            // Device Status Card
            Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: AppTheme.spacing16,
              ),
              child: _buildDeviceStatusCard(
                context,
                deviceName: deviceName,
                selfInfoState: selfInfoState,
                battInfoState: battInfoState,
              ),
            ),
            const SizedBox(height: AppTheme.spacing16),

            // Diagnostics Section
            SettingsSectionHeader(title: context.l10n.meshcoreDiagnostics),
            SettingsTile(
              icon: Icons.info_rounded,
              iconColor: AccentColors.cyan,
              title: context.l10n.meshcoreDeviceInfoTool,
              subtitle: context.l10n.meshcoreViewDeviceInfo,
              trailing: _chevron(context),
              onTap: () => _showDeviceInfo(selfInfoState),
            ),
            SettingsTile(
              icon: Icons.battery_full_rounded,
              iconColor: AccentColors.green,
              title: context.l10n.meshcoreBatteryAndStorage,
              subtitle: context.l10n.meshcoreMonitorPowerStorage,
              trailing: _chevron(context),
              onTap: () => _showBatteryInfo(battInfoState),
            ),
            // D28: Trace Path - wire format observed in upstream and
            // pinned in `parseTraceData`. Tile opens a contact picker
            // sheet, sends `CMD_SEND_TRACE_PATH (0x24)`, and renders the
            // hop list with per-hop SNR after the firmware push arrives.
            SettingsTile(
              icon: Icons.route_rounded,
              iconColor: context.accentColor,
              title: context.l10n.meshcoreTracePath,
              subtitle: context.l10n.meshcoreTracePacketRoutes,
              trailing: _chevron(context),
              onTap: _openTracePath,
            ),
            // D34b-A1: Discovered Nodes - recent-heard feed populated
            // from 0x8A / 0x80 pushes. In-memory only; capped at 100;
            // no autoadd-config dependency.
            SettingsTile(
              key: const ValueKey('meshcore-tools-discovery-tile'),
              icon: Icons.podcasts_rounded,
              iconColor: context.accentColor,
              title: context.l10n.meshcoreToolsDiscoveryTitle,
              subtitle: context.l10n.meshcoreToolsDiscoverySubtitle,
              trailing: _chevron(context),
              onTap: () => openMeshCoreDiscoveryScreen(context),
            ),
            // D28 Part B: Frame Log viewer. Surfaces the in-memory
            // capture infrastructure that already records every TX/RX
            // frame in debug builds. Empty/unavailable empty state when
            // capture is not active.
            SettingsTile(
              icon: Icons.terminal_rounded,
              iconColor: AccentColors.blue,
              title: context.l10n.meshcoreFrameLogTool,
              subtitle: context.l10n.meshcoreFrameLogToolSubtitle,
              trailing: _chevron(context),
              onTap: _openFrameLog,
            ),
            // D44: App Debug Log viewer. Routes to the shared
            // `AppLogScreen` which renders the in-memory AppLogger
            // ring buffer (1000 entries, level + search filters,
            // export-and-share via the existing safe debug-export
            // helper). MeshCore-side log events emitted via
            // `AppLogging.meshcore` are bridged into the ring buffer
            // by the global sink installed in `main.dart`.
            SettingsTile(
              key: const ValueKey('meshcore-tools-app-debug-log'),
              icon: Icons.bug_report_outlined,
              iconColor: AccentColors.blue,
              title: context.l10n.meshcoreAppDebugLogTool,
              subtitle: context.l10n.meshcoreAppDebugLogToolSubtitle,
              trailing: _chevron(context),
              onTap: _openAppDebugLog,
            ),
            // D-Q5: BLE transport debug log viewer. Distinct from D44
            // App Debug Log (which is app-wide); this is transport-only
            // and shows scan / connect / discover / notify / disconnect
            // events with MAC addresses redacted to the last 4 hex.
            SettingsTile(
              key: const ValueKey('meshcore-tools-ble-debug-log'),
              icon: Icons.bluetooth_searching_rounded,
              iconColor: AccentColors.indigo,
              title: context.l10n.meshcoreBleDebugLogTool,
              subtitle: context.l10n.meshcoreBleDebugLogToolSubtitle,
              trailing: _chevron(context),
              onTap: _openBleDebugLog,
            ),
            // Row 50: dedicated transport status surface. Shows
            // transport type, connection state, and endpoint details
            // (host+port for TCP, port+baud for USB, redacted device
            // id for BLE).
            SettingsTile(
              key: const ValueKey('meshcore-tools-transport-status'),
              icon: Icons.cable_rounded,
              iconColor: AccentColors.cyan,
              title: context.l10n.meshcoreTransportStatusTitle,
              subtitle: context.l10n.meshcoreTransportStatusToolSubtitle,
              trailing: _chevron(context),
              onTap: _openTransportStatus,
            ),
            // D-Q6: share a diagnostics bundle (bundle.json +
            // frame-log.txt zipped). Privacy: no chat bodies, no
            // full pubkeys, no passwords, no GPS coordinates - see
            // `MeshCoreDiagnosticsBundleService` for the redaction
            // invariants.
            SettingsTile(
              key: const ValueKey('meshcore-tools-diagnostics-bundle'),
              icon: Icons.ios_share_rounded,
              iconColor: AccentColors.cyan,
              title: context.l10n.meshcoreDiagnosticsBundleTool,
              subtitle: context.l10n.meshcoreDiagnosticsBundleToolSubtitle,
              trailing: _chevron(context),
              onTap: _shareDiagnosticsBundle,
            ),
            // D28 Part D: queue status card (heartbeat + last-drain
            // outcome + in-progress badge). Sits above the manual
            // drain tile so the user can see the live state before
            // tapping drain.
            const _QueueStatusCard(),
            // D35-A: companion-radio stats card. Polls
            // CMD_GET_STATS / RESP_CODE_STATS / STATS_TYPE_RADIO at
            // 1 Hz while mounted. Bypasses the D34a chat rate
            // limiter; in-memory snapshot only.
            const MeshCoreRadioStatsCard(),
            // D34a: chat-traffic measurement card. Surfaces the
            // rolling 60-s send budget usage, per-kind counts, and
            // peak/last-rejection metadata. In-memory only; no
            // persistence, no remote export. Reactions row is
            // reserved (always 0) until D34b.
            const MeshCoreChatTrafficCard(),
            // D21.B: manual `CMD_SYNC_NEXT_MESSAGE` drain. Recovers a
            // missed `0x83` tickle (firmware queue has data but the
            // companion never got the push, e.g. transport blip).
            // Distinguishes "queue has data, tickle lost" vs "queue
            // has no data". Sends one drain per tap; user can tap
            // again if more messages are pending.
            SettingsTile(
              icon: Icons.cloud_download_rounded,
              iconColor: AccentColors.cyan,
              title: context.l10n.meshcoreDrainQueueTool,
              subtitle: context.l10n.meshcoreDrainQueueToolSubtitle,
              trailing: _chevron(context),
              onTap: _drainMessageQueue,
            ),
            const SizedBox(height: AppTheme.spacing16),

            // Discovery Section. D29 cleanup: the Tools surface owns
            // "do something now" actions. Persistent radio config
            // (region preset + freq/bw/SF/CR/TX power) lives only in
            // Settings → Radio Settings - the previous read-only
            // duplicate here was confusing because it had the same
            // label as the editable sheet but couldn't write.
            SettingsSectionHeader(title: context.l10n.meshcoreDiscovery),
            SettingsTile(
              icon: Icons.radar_rounded,
              iconColor: AccentColors.orange,
              title: context.l10n.meshcoreSendAdvertisementTool,
              subtitle: context.l10n.meshcoreBroadcastPresenceToMesh,
              trailing: _chevron(context),
              onTap: _sendAdvertisement,
            ),
            // A scan needs the radio's CLI commands to keep its receiver
            // running between retunes, so older firmware does not get it.
            if (ref.watch(meshCoreSessionProvider)?.supportsCliCommands ??
                false)
              SettingsTile(
                key: const ValueKey('meshcore-tools-frequency-scan'),
                icon: Icons.travel_explore_rounded,
                iconColor: AccentColors.orange,
                title: context.l10n.meshcoreFrequencyScanTitle,
                subtitle: context.l10n.meshcoreFrequencyScanToolSubtitle,
                trailing: _chevron(context),
                onTap: _openFrequencyScan,
              ),
            const SizedBox(height: AppTheme.spacing32),
          ],
        ),
      ),
    );
  }

  /// Right-chevron used as the trailing affordance on action/navigation
  /// tiles. Same shape as [MeshCoreSettingsScreen] so the two screens
  /// look structurally identical.
  Widget _chevron(BuildContext context) =>
      Icon(Icons.chevron_right, color: context.textTertiary);

  Widget _buildDeviceStatusCard(
    BuildContext context, {
    required String deviceName,
    required MeshCoreSelfInfoState selfInfoState,
    required MeshCoreBatteryState battInfoState,
  }) {
    final selfInfo = selfInfoState.selfInfo;
    return Container(
      padding: const EdgeInsets.all(AppTheme.spacing16),
      decoration: BoxDecoration(
        color: context.card,
        borderRadius: BorderRadius.circular(AppTheme.radius12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(AppTheme.spacing10),
                decoration: BoxDecoration(
                  color: AccentColors.cyan.withValues(alpha: 0.2),
                  borderRadius: BorderRadius.circular(AppTheme.radius12),
                ),
                child: Icon(
                  Icons.developer_board_rounded,
                  color: AccentColors.cyan,
                  size: 28,
                ),
              ),
              const SizedBox(width: AppTheme.spacing12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      selfInfo?.nodeName ?? deviceName,
                      style: TextStyle(
                        color: context.textPrimary,
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: AppTheme.spacing2),
                    Text(
                      _getDeviceTypeLabel(context, selfInfo),
                      style: TextStyle(
                        color: context.textSecondary,
                        fontSize: 13,
                      ),
                    ),
                  ],
                ),
              ),
              if (_isRefreshing || selfInfoState.isLoading)
                const SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              else
                IconButton(
                  icon: Icon(
                    Icons.refresh_rounded,
                    color: context.textTertiary,
                  ),
                  onPressed: _refreshDeviceInfo,
                ),
            ],
          ),
          const SizedBox(height: AppTheme.spacing16),
          Divider(color: context.border),
          const SizedBox(height: AppTheme.spacing12),
          Row(
            children: [
              Expanded(
                child: _buildStatusItem(
                  icon: Icons.battery_charging_full_rounded,
                  label: context.l10n.meshcoreBatteryLabel,
                  value: _getBatteryDisplay(battInfoState),
                  color: _getBatteryColor(battInfoState),
                ),
              ),
              Expanded(
                child: _buildStatusItem(
                  icon: Icons.bolt_rounded,
                  label: context.l10n.meshcoreTxPowerStatusLabel,
                  value: _getTxPowerDisplay(selfInfo),
                  color: AccentColors.orange,
                ),
              ),
              Expanded(
                child: _buildStatusItem(
                  icon: Icons.signal_cellular_alt_rounded,
                  label: context.l10n.meshcoreSfCrLabel,
                  value: _getSfCrDisplay(selfInfo),
                  color: AccentColors.purple,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildStatusItem({
    required IconData icon,
    required String label,
    required String value,
    required Color color,
  }) {
    return Column(
      children: [
        Icon(icon, color: color, size: 22),
        const SizedBox(height: AppTheme.spacing6),
        Text(
          value,
          style: TextStyle(
            color: color,
            fontWeight: FontWeight.bold,
            fontSize: 14,
          ),
        ),
        const SizedBox(height: AppTheme.spacing2),
        Text(
          label,
          style: TextStyle(color: context.textTertiary, fontSize: 11),
        ),
      ],
    );
  }

  String _getDeviceTypeLabel(BuildContext context, MeshCoreSelfInfo? selfInfo) {
    if (selfInfo == null) return context.l10n.meshcoreMeshCoreDevice;
    switch (selfInfo.advType) {
      case 1:
        return context.l10n.meshcoreChatNode;
      case 2:
        return context.l10n.meshcoreRepeaterNode;
      case 3:
        return context.l10n.meshcoreRoomNode;
      case 4:
        return context.l10n.meshcoreSensorNode;
      default:
        return context.l10n.meshcoreMeshCoreDevice;
    }
  }

  String _getBatteryDisplay(MeshCoreBatteryState battInfo) {
    if (battInfo.isSuccess && battInfo.percentage != null) {
      return '${battInfo.percentage}%';
    }
    if (battInfo.isSuccess && battInfo.voltageMillivolts != null) {
      return '${battInfo.voltageMillivolts}mV';
    }
    return '--';
  }

  Color _getBatteryColor(MeshCoreBatteryState battInfo) {
    final pct = battInfo.percentage;
    if (pct == null) return AccentColors.green;
    if (pct < 20) return AppTheme.errorRed;
    if (pct < 50) return AccentColors.orange;
    return AccentColors.green;
  }

  /// D-Q11: human-readable range hint matching the active chemistry.
  /// Shown in the battery sheet info banner so the user knows the
  /// voltage envelope the percent is computed against.
  String _chemistryRangeHint(
    BuildContext context,
    MeshCoreBatteryChemistry chemistry,
  ) {
    final l10n = context.l10n;
    switch (chemistry) {
      case MeshCoreBatteryChemistry.auto:
      case MeshCoreBatteryChemistry.lipo:
        return l10n.meshcoreBasedOnLiPoVoltage;
      case MeshCoreBatteryChemistry.lifepo4:
        return l10n.meshcoreBasedOnLifepo4Voltage;
      case MeshCoreBatteryChemistry.liion:
        return l10n.meshcoreBasedOnLiionVoltage;
      case MeshCoreBatteryChemistry.nimh:
        return l10n.meshcoreBasedOnNimhVoltage;
    }
  }

  String _getTxPowerDisplay(MeshCoreSelfInfo? selfInfo) {
    if (selfInfo == null) return '--';
    return '${selfInfo.txPowerDbm}dBm';
  }

  String _getSfCrDisplay(MeshCoreSelfInfo? selfInfo) {
    if (selfInfo == null) return '--';
    final sf = selfInfo.spreadingFactor;
    final cr = selfInfo.codingRate;
    if (sf != null && cr != null) {
      return 'SF$sf/4:$cr';
    }
    if (sf != null) return 'SF$sf';
    return '--';
  }

  Future<void> _refreshDeviceInfo() async {
    safeSetState(() => _isRefreshing = true);
    try {
      ref.invalidate(meshCoreSelfInfoProvider);
      ref.invalidate(meshCoreBatteryProvider);
      await Future.delayed(const Duration(milliseconds: 500));
    } finally {
      safeSetState(() => _isRefreshing = false);
    }
  }

  void _showDeviceInfo(MeshCoreSelfInfoState selfInfoState) {
    final info = selfInfoState.selfInfo;
    if (info == null) {
      showErrorSnackBar(context, context.l10n.meshcoreDeviceInfoNotAvailable);
      return;
    }

    AppBottomSheet.show<void>(
      context: context,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SectionTitle(title: context.l10n.meshcoreDeviceInformation),
          InfoTable(
            rows: [
              InfoTableRow(
                label: context.l10n.meshcoreNameLabel,
                value: info.nodeName.isNotEmpty ? info.nodeName : '-',
                icon: Icons.badge_outlined,
              ),
              InfoTableRow(
                label: context.l10n.meshcoreTypeLabel,
                value: _getDeviceTypeLabel(context, info),
                icon: Icons.category_outlined,
              ),
              InfoTableRow(
                label: context.l10n.meshcoreTxPowerLabel,
                value: '${info.txPowerDbm} dBm',
                icon: Icons.bolt_outlined,
              ),
              InfoTableRow(
                label: context.l10n.meshcoreMaxTxPowerLabel,
                value: '${info.maxLoraTxPower} dBm',
                icon: Icons.power_outlined,
              ),
              if (info.spreadingFactor != null)
                InfoTableRow(
                  label: context.l10n.meshcoreSpreadingFactorLabel,
                  value: 'SF${info.spreadingFactor}',
                  icon: Icons.broadcast_on_personal_outlined,
                ),
              if (info.codingRate != null)
                InfoTableRow(
                  label: context.l10n.meshcoreCodingRateLabel,
                  value: '4/${info.codingRate}',
                  icon: Icons.speed_outlined,
                ),
              if (info.latitude != null && info.longitude != null)
                InfoTableRow(
                  label: context.l10n.meshcoreLocationInfoLabel,
                  value:
                      '${(info.latitude! / kMeshCoreAdvertLatLonScale).toStringAsFixed(6)}, '
                      '${(info.longitude! / kMeshCoreAdvertLatLonScale).toStringAsFixed(6)}',
                  icon: Icons.place_outlined,
                ),
            ],
          ),
          const SizedBox(height: AppTheme.spacing16),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: () {
                final pubKeyHex = info.pubKey
                    .map((b) => b.toRadixString(16).padLeft(2, '0'))
                    .join();
                Clipboard.setData(
                  ClipboardData(
                    text:
                        'Name: ${info.nodeName}\n' // lint-allow: hardcoded-string
                        'TX Power: ${info.txPowerDbm} dBm\n' // lint-allow: hardcoded-string
                        'Public Key: $pubKeyHex', // lint-allow: hardcoded-string
                  ),
                );
                showSuccessSnackBar(
                  context,
                  context.l10n.meshcoreDeviceInfoCopied,
                );
              },
              icon: const Icon(Icons.copy_rounded),
              label: Text(context.l10n.meshcoreCopy),
            ),
          ),
        ],
      ),
    );
  }

  void _showBatteryInfo(MeshCoreBatteryState battInfo) {
    if (!battInfo.isSuccess) {
      showErrorSnackBar(context, context.l10n.meshcoreBatteryInfoNotAvailable);
      return;
    }

    AppBottomSheet.show<void>(
      context: context,
      child: Consumer(
        builder: (context, ref, _) {
          // D-Q11: look up the chemistry override for the current
          // self radio. AsyncValue.value can be null before
          // hydration - treat that as `auto` so the sheet renders
          // cleanly during the first frame after open.
          final selfInfo = ref.watch(meshCoreSelfInfoProvider).selfInfo;
          final selfPubKeyHex = selfInfo != null
              ? HexUtils.toHex(selfInfo.pubKey)
              : '';
          final overrides =
              ref.watch(meshCoreBatteryChemistryProvider).value ??
              const <String, MeshCoreBatteryChemistry>{};
          final chemistry = MeshCoreBatteryChemistryStore.lookup(
            overrides,
            selfPubKeyHex,
          );
          // Recompute the percent against the user-selected
          // chemistry. Falls back to the adapter's pre-computed
          // value (LiPo curve) when voltage is unknown.
          final battPct = battInfo.voltageMillivolts != null
              ? estimateMeshCoreBatteryPercent(
                  voltageMv: battInfo.voltageMillivolts!,
                  chemistry: chemistry,
                )
              : battInfo.percentage;
          final battColor = battPct == null
              ? context.textTertiary
              : (battPct < 20
                    ? AppTheme.errorRed
                    : battPct < 50
                    ? AppTheme.warningYellow
                    : AccentColors.green);
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                context.l10n.meshcoreBatteryStatus,
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w600,
                  color: context.textPrimary,
                ),
              ),
              SizedBox(height: AppTheme.spacing20),
              Row(
                children: [
                  Icon(Icons.battery_full_rounded, color: battColor, size: 32),
                  SizedBox(width: AppTheme.spacing12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          battPct != null
                              ? '$battPct%'
                              : '${battInfo.voltageMillivolts ?? "?"}mV',
                          style: TextStyle(
                            color: battColor,
                            fontSize: 24,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        Text(
                          '${context.l10n.meshcoreBatteryStatusLabel} '
                          '${battPct != null && battInfo.voltageMillivolts != null ? '(${battInfo.voltageMillivolts}mV)' : ''}',
                          style: TextStyle(color: context.textSecondary),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              if (battPct != null) ...[
                SizedBox(height: AppTheme.spacing12),
                ClipRRect(
                  borderRadius: BorderRadius.circular(AppTheme.radius4),
                  child: LinearProgressIndicator(
                    value: battPct / 100,
                    backgroundColor: context.background,
                    valueColor: AlwaysStoppedAnimation(battColor),
                    minHeight: 8,
                  ),
                ),
              ],
              SizedBox(height: AppTheme.spacing16),
              // D-Q11: chemistry picker. `auto` falls back to the
              // firmware-default LiPo curve.
              Text(
                context.l10n.meshcoreBatteryChemistryLabel,
                style: TextStyle(
                  color: context.textSecondary,
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                ),
              ),
              SizedBox(height: AppTheme.spacing8),
              ChipSelector<MeshCoreBatteryChemistry>(
                key: const ValueKey('meshcore-battery-chemistry'),
                value: chemistry,
                onChanged: (next) {
                  if (selfPubKeyHex.isEmpty) return;
                  ref
                      .read(meshCoreBatteryChemistryProvider.notifier)
                      .setChemistry(pubKeyHex: selfPubKeyHex, chemistry: next);
                },
                options: [
                  ChipOption<MeshCoreBatteryChemistry>(
                    value: MeshCoreBatteryChemistry.auto,
                    label: context.l10n.meshcoreBatteryChemistryAuto,
                    icon: Icons.auto_awesome_rounded,
                    color: context.accentColor,
                  ),
                  ChipOption<MeshCoreBatteryChemistry>(
                    value: MeshCoreBatteryChemistry.lipo,
                    label: context.l10n.meshcoreBatteryChemistryLipo,
                    icon: Icons.battery_charging_full_rounded,
                    color: context.accentColor,
                  ),
                  ChipOption<MeshCoreBatteryChemistry>(
                    value: MeshCoreBatteryChemistry.lifepo4,
                    label: context.l10n.meshcoreBatteryChemistryLifepo4,
                    icon: Icons.bolt_outlined,
                    color: context.accentColor,
                  ),
                  ChipOption<MeshCoreBatteryChemistry>(
                    value: MeshCoreBatteryChemistry.liion,
                    label: context.l10n.meshcoreBatteryChemistryLiion,
                    icon: Icons.battery_full_outlined,
                    color: context.accentColor,
                  ),
                  ChipOption<MeshCoreBatteryChemistry>(
                    value: MeshCoreBatteryChemistry.nimh,
                    label: context.l10n.meshcoreBatteryChemistryNimh,
                    icon: Icons.battery_std_outlined,
                    color: context.accentColor,
                  ),
                ],
              ),
              SizedBox(height: AppTheme.spacing12),
              StatusBanner.info(
                title: _chemistryRangeHint(context, chemistry),
                icon: Icons.info_outline_rounded,
              ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _sendAdvertisement() async {
    final session = ref.read(meshCoreSessionProvider);
    if (session == null) {
      showErrorSnackBar(context, context.l10n.meshcoreNotConnectedTools);
      return;
    }

    try {
      final ok = await session.sendSelfAdvert();
      if (!mounted) return;
      if (ok) {
        showSuccessSnackBar(
          context,
          context.l10n.meshcoreAdvertisementSentTools,
        );
      } else {
        showErrorSnackBar(context, context.l10n.meshcoreFailedToSendAdTools);
      }
    } catch (_) {
      if (mounted) {
        showErrorSnackBar(context, context.l10n.meshcoreFailedToSendAdTools);
      }
    }
  }

  /// D21.B + D22: manual `CMD_SYNC_NEXT_MESSAGE` drain. The actual
  /// send / classify / non-overlap-guard logic lives on
  /// [MeshCoreConversationsNotifier.manualDrain] so the heartbeat,
  /// the 0x83 auto-tickle, and this tap all share one drain lock and
  /// one log shape. The tile only maps the classified outcome to a
  /// snackbar.
  Future<void> _drainMessageQueue() async {
    final l10n = context.l10n;
    final outcome = await ref
        .read(meshCoreConversationsProvider.notifier)
        .manualDrain();
    AppLogging.meshcore(
      'event=msg_waiting.drain.manual.result '
      'result=${_outcomeKindName(outcome.kind)}'
      '${outcome.code != null ? ' code=0x${outcome.code!.toRadixString(16).padLeft(2, '0')}' : ''}'
      '${outcome.size != null ? ' size=${outcome.size}' : ''}',
      error:
          outcome.kind == MeshCoreDrainOutcomeKind.timeout ||
          outcome.kind == MeshCoreDrainOutcomeKind.failed,
    );
    if (!mounted) return;
    switch (outcome.kind) {
      case MeshCoreDrainOutcomeKind.message:
        showSuccessSnackBar(context, l10n.meshcoreDrainQueueResultMessage);
        break;
      case MeshCoreDrainOutcomeKind.noMore:
        showSuccessSnackBar(context, l10n.meshcoreDrainQueueResultEmpty);
        break;
      case MeshCoreDrainOutcomeKind.timeout:
      case MeshCoreDrainOutcomeKind.failed:
      case MeshCoreDrainOutcomeKind.skipped:
        showErrorSnackBar(context, l10n.meshcoreDrainQueueFailed);
        break;
    }
  }

  String _outcomeKindName(MeshCoreDrainOutcomeKind k) {
    switch (k) {
      case MeshCoreDrainOutcomeKind.message:
        return 'message';
      case MeshCoreDrainOutcomeKind.noMore:
        return 'no_more';
      case MeshCoreDrainOutcomeKind.timeout:
        return 'timeout';
      case MeshCoreDrainOutcomeKind.skipped:
        return 'skipped';
      case MeshCoreDrainOutcomeKind.failed:
        return 'failed';
    }
  }

  /// D28 Part B: open the MeshCore Frame Log screen.
  void _openFrameLog() {
    HapticFeedback.lightImpact();
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => const MeshCoreFrameLogScreen()),
    );
  }

  /// D-Q6: generate the MeshCore diagnostics bundle (bundle.json +
  /// frame-log.txt zipped) and hand it to the system share sheet.
  /// Snackbar surfaces success / failure; the temp file lives in the
  /// platform temp directory and is cleaned up by the OS.
  Future<void> _shareDiagnosticsBundle() async {
    HapticFeedback.lightImpact();
    final l10n = context.l10n;
    final service = ref.read(meshCoreDiagnosticsBundleServiceProvider);
    showInfoSnackBar(context, l10n.meshcoreDiagnosticsBundleProgress);
    try {
      final file = await service.generate();
      if (!mounted) return;
      await Share.shareXFiles([XFile(file.path)]);
      if (!mounted) return;
      showSuccessSnackBar(context, l10n.meshcoreDiagnosticsBundleSuccess);
    } catch (e) {
      AppLogging.meshcore(
        'event=diagnostics.bundle.failed reason=$e',
        error: true,
      );
      if (!mounted) return;
      showErrorSnackBar(
        context,
        l10n.meshcoreDiagnosticsBundleFailed(e.toString()),
      );
    }
  }

  /// D44: open the shared `AppLogScreen` over the in-memory AppLogger
  /// ring buffer. The screen already provides search + level filters
  /// + safe export, so this entry point is purely navigation.
  void _openAppDebugLog() {
    HapticFeedback.lightImpact();
    Navigator.of(context)
        .push(MaterialPageRoute<void>(builder: (_) => const AppLogScreen()));
  }

  /// Row 50: open the dedicated transport status screen (connection
  /// state, transport type, endpoint detail per transport).
  void _openTransportStatus() {
    HapticFeedback.lightImpact();
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => const MeshCoreTransportStatusScreen(),
      ),
    );
  }

  void _openFrequencyScan() {
    HapticFeedback.lightImpact();
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => const MeshCoreFrequencyScanScreen(),
      ),
    );
  }

  /// D-Q5: open the BLE transport debug log viewer.
  void _openBleDebugLog() {
    HapticFeedback.lightImpact();
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => const MeshCoreBleDebugLogScreen(),
      ),
    );
  }

  /// D28 Part C: open the Trace Path picker bottom sheet.
  void _openTracePath() {
    HapticFeedback.lightImpact();
    showMeshCoreTracePathSheet(context);
  }
}

/// D28 Part C / D34c-A: top-level launcher for the Trace Path bottom
/// sheet, callable from the Tools tile or the Contact Detail screen, which
/// passes its contact as [initialContact].
Future<void> showMeshCoreTracePathSheet(
  BuildContext context, {
  MeshCoreContact? initialContact,
}) {
  return AppBottomSheet.showScrollable<void>(
    context: context,
    initialChildSize: 0.85,
    minChildSize: 0.5,
    maxChildSize: 0.95,
    builder: (scrollController) => MeshCoreTracePathSheet(
      scrollController: scrollController,
      initialContact: initialContact,
    ),
  );
}

/// D28 Part D: queue-status diagnostic card.
///
/// Renders the drain heartbeat state, the in-flight drain source (if a
/// drain is currently running), and a one-line summary of the most
/// recent drain (`source -> outcome at HH:MM:SS`). Hidden / shown
/// adaptively based on whether anything has happened yet.
///
/// Does NOT claim firmware queue depth - the firmware does not expose
/// it. Copy uses "Last queue check" not "Queue depth" to avoid lying.
class _QueueStatusCard extends ConsumerWidget {
  const _QueueStatusCard();

  String _formatTime(DateTime t) {
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(t.hour)}:${two(t.minute)}:${two(t.second)}';
  }

  String _outcomeLabel(BuildContext context, MeshCoreDrainOutcomeKind kind) {
    final l = context.l10n;
    switch (kind) {
      case MeshCoreDrainOutcomeKind.message:
        return l.meshcoreQueueOutcomeMessage;
      case MeshCoreDrainOutcomeKind.noMore:
        return l.meshcoreQueueOutcomeNoMore;
      case MeshCoreDrainOutcomeKind.timeout:
        return l.meshcoreQueueOutcomeTimeout;
      case MeshCoreDrainOutcomeKind.skipped:
        return l.meshcoreQueueOutcomeSkipped;
      case MeshCoreDrainOutcomeKind.failed:
        return l.meshcoreQueueOutcomeFailed;
    }
  }

  String _sourceLabel(BuildContext context, MeshCoreDrainSource src) {
    final l = context.l10n;
    switch (src) {
      case MeshCoreDrainSource.tickle:
        return l.meshcoreQueueSourceTickle;
      case MeshCoreDrainSource.manual:
        return l.meshcoreQueueSourceManual;
      case MeshCoreDrainSource.heartbeat:
        return l.meshcoreQueueSourceHeartbeat;
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(meshCoreConversationsProvider);
    final l = context.l10n;
    final accent = state.heartbeatActive
        ? AccentColors.green
        : context.textTertiary;

    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppTheme.spacing16,
        AppTheme.spacing8,
        AppTheme.spacing16,
        AppTheme.spacing4,
      ),
      child: Container(
        padding: const EdgeInsets.all(AppTheme.spacing16),
        decoration: BoxDecoration(
          color: context.card,
          borderRadius: BorderRadius.circular(AppTheme.radius12),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.cloud_sync_rounded, size: 18, color: accent),
                const SizedBox(width: AppTheme.spacing8),
                Expanded(
                  child: Text(
                    l.meshcoreQueueStatusTool,
                    style: TextStyle(
                      color: context.textPrimary,
                      fontSize: 15,
                      fontWeight: FontWeight.w500,
                      fontFamily: AppTheme.fontFamily,
                    ),
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppTheme.spacing8,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: accent.withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(AppTheme.radius8),
                  ),
                  child: Text(
                    state.heartbeatActive
                        ? l.meshcoreQueueStatusHeartbeatActive
                        : l.meshcoreQueueStatusHeartbeatIdle,
                    style: TextStyle(
                      color: accent,
                      fontSize: 11,
                      fontFamily: AppTheme.fontFamily,
                      fontWeight: FontWeight.w600,
                      letterSpacing: 0.6,
                    ),
                  ),
                ),
              ],
            ),
            if (state.activeDrainSource != null) ...[
              const SizedBox(height: AppTheme.spacing8),
              Row(
                children: [
                  SizedBox(
                    width: 12,
                    height: 12,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: AccentColors.cyan,
                    ),
                  ),
                  const SizedBox(width: AppTheme.spacing8),
                  Text(
                    l.meshcoreQueueStatusInProgress(
                      _sourceLabel(context, state.activeDrainSource!),
                    ),
                    style: TextStyle(
                      color: context.textSecondary,
                      fontSize: 12,
                      fontFamily: AppTheme.fontFamily,
                    ),
                  ),
                ],
              ),
            ],
            const SizedBox(height: AppTheme.spacing8),
            Text(
              l.meshcoreQueueStatusLastCheck,
              style: TextStyle(
                color: context.textTertiary,
                fontSize: 11,
                fontFamily: AppTheme.fontFamily,
                fontWeight: FontWeight.w600,
                letterSpacing: 0.6,
              ),
            ),
            const SizedBox(height: AppTheme.spacing4),
            Text(
              state.lastDrainAt == null ||
                      state.lastDrainSource == null ||
                      state.lastDrainOutcome == null
                  ? l.meshcoreQueueStatusNoDrainYet
                  : '${_sourceLabel(context, state.lastDrainSource!)} '
                        '→ ' // arrow
                        '${_outcomeLabel(context, state.lastDrainOutcome!)} '
                        '@ ${_formatTime(state.lastDrainAt!)}',
              style: TextStyle(
                color: context.textSecondary,
                fontSize: 13,
                fontFamily: AppTheme.fontFamily,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// D28 Part C: Trace Path picker + result bottom sheet.
///
/// Two modes: trace a contact along its own route there and back, or
/// build a route by hand from repeaters ([MeshCoreTraceRouteBuilder]).
/// Either way the sheet sends `session.sendTracePath(...)` and, once the
/// firmware push arrives (or times out), swaps to a hop list with per-hop
/// SNR.
class MeshCoreTracePathSheet extends ConsumerStatefulWidget {
  final ScrollController scrollController;

  /// Preselected contact, from the Contact Detail entry point.
  final MeshCoreContact? initialContact;

  const MeshCoreTracePathSheet({
    super.key,
    required this.scrollController,
    this.initialContact,
  });

  @override
  ConsumerState<MeshCoreTracePathSheet> createState() =>
      _MeshCoreTracePathSheetState();
}

class _MeshCoreTracePathSheetState extends ConsumerState<MeshCoreTracePathSheet>
    with LifecycleSafeMixin<MeshCoreTracePathSheet> {
  MeshCoreContact? _selected;
  late bool _customRoute;
  bool _tracing = false;
  MeshCoreTraceResult? _result;
  bool _failed = false;
  bool _timedOut = false;
  // Find where it stops, after a contact trace timed out: the contact's
  // route, the round trip being sent, the first hop that did not answer,
  // and the last round trip that came back.
  ({List<Uint8List> hops, int hashSize})? _probeRoute;
  bool _probing = false;
  int _probeStep = 0;
  int _probeTotal = 0;
  int? _stopsAt;
  MeshCoreTraceResult? _probeResult;
  final _searchController = TextEditingController();
  String _searchQuery = '';

  @override
  void initState() {
    super.initState();
    _selected = widget.initialContact;
    // Reopening from Tools with a route still built goes back to it.
    _customRoute =
        widget.initialContact == null &&
        ref.read(meshCoreTraceRouteProvider).hops.isNotEmpty;
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  void _setMode(bool customRoute) {
    ref.read(hapticServiceProvider).trigger(HapticType.selection);
    _searchController.clear();
    safeSetState(() {
      _customRoute = customRoute;
      _searchQuery = '';
    });
  }

  void _clearSearchAfterAdd() {
    FocusScope.of(context).unfocus();
    _searchController.clear();
    safeSetState(() => _searchQuery = '');
  }

  void _reverseAndTrace() {
    ref.read(hapticServiceProvider).trigger(HapticType.light);
    ref.read(meshCoreTraceRouteProvider.notifier).reverse();
    _runTrace();
  }

  void _clearProbe() {
    _probeRoute = null;
    _probing = false;
    _stopsAt = null;
    _probeResult = null;
  }

  // The selected contact's route, when walking it hop by hop can say more
  // than the trace did: it has a repeater before the contact, and every
  // round trip fits in a trace.
  ({List<Uint8List> hops, int hashSize})? _probeableRoute(
    List<MeshCoreContact> contacts,
  ) {
    final target = _selected;
    if (target == null) return null;
    final route = meshCoreContactTraceRoute(target: target, contacts: contacts);
    if (route == null || route.hops.length < 2) return null;
    final probes = meshCoreTraceProbeRequests(
      hops: route.hops,
      hashSize: route.hashSize,
    );
    return probes.length == route.hops.length - 1 ? route : null;
  }

  Future<void> _findWhereItStops() async {
    final route = _probeableRoute(ref.read(meshCoreContactsProvider).contacts);
    final session = ref.read(meshCoreSessionProvider);
    if (route == null || session == null) return;
    ref.read(hapticServiceProvider).trigger(HapticType.light);
    final probes = meshCoreTraceProbeRequests(
      hops: route.hops,
      hashSize: route.hashSize,
    );
    safeSetState(() {
      _timedOut = false;
      _clearProbe();
      _probeRoute = route;
      _probing = true;
      _probeStep = 0;
      _probeTotal = probes.length;
    });
    // Every round trip up to the hop before the contact answering puts
    // the break on the contact's own link.
    var stopsAt = route.hops.length - 1;
    MeshCoreTraceResult? answered;
    for (var i = 0; i < probes.length; i++) {
      safeSetState(() => _probeStep = i);
      final tag = DateTime.now().millisecondsSinceEpoch & 0xFFFFFFFF;
      final MeshCoreTraceResult? result;
      try {
        result = await session.sendTracePath(
          tag: tag,
          path: probes[i].path,
          flag: probes[i].flags,
        );
      } catch (e) {
        AppLogging.meshcore('event=trace.probe_failed error=$e', error: true);
        if (!mounted) return;
        safeSetState(() {
          _clearProbe();
          _failed = true;
        });
        return;
      }
      if (!mounted) return;
      if (result == null) {
        stopsAt = i;
        break;
      }
      answered = result;
    }
    AppLogging.meshcore(
      'event=trace.probe_done hops=${route.hops.length} stops_at=$stopsAt',
    );
    safeSetState(() {
      _probing = false;
      _stopsAt = stopsAt;
      _probeResult = answered;
    });
  }

  // Opens the selected contact's route in Build a route, to change a hop
  // or try it another way.
  void _editAsRoute() {
    final target = _selected;
    if (target == null) return;
    final contacts = ref.read(meshCoreContactsProvider).contacts;
    final route = meshCoreContactTraceRoute(target: target, contacts: contacts);
    if (route == null) return;
    ref.read(hapticServiceProvider).trigger(HapticType.selection);
    ref.read(meshCoreTraceRouteProvider.notifier).load([
      for (final hash in route.hops)
        meshCoreTraceRouteHopFor(hash, target: target, contacts: contacts),
    ], hashSize: route.hashSize);
    _searchController.clear();
    safeSetState(() {
      _clearProbe();
      _timedOut = false;
      _failed = false;
      _customRoute = true;
      _searchQuery = '';
    });
  }

  Future<void> _runTrace() async {
    final MeshCoreTraceRequest? request;
    if (_customRoute) {
      request = ref.read(meshCoreTraceRouteProvider).request;
      if (request == null) return;
    } else {
      final target = _selected;
      if (target == null) return;
      request = buildMeshCoreTraceRequest(
        target: target,
        contacts: ref.read(meshCoreContactsProvider).contacts,
      );
    }
    safeSetState(() {
      _tracing = true;
      _result = null;
      _failed = false;
      _timedOut = false;
    });
    final session = ref.read(meshCoreSessionProvider);
    if (session == null || request == null) {
      safeSetState(() {
        _failed = true;
        _tracing = false;
      });
      return;
    }
    final tag = DateTime.now().millisecondsSinceEpoch & 0xFFFFFFFF;
    try {
      final result = await session.sendTracePath(
        tag: tag,
        path: request.path,
        flag: request.flags,
      );
      if (!mounted) return;
      if (result == null) {
        safeSetState(() {
          _timedOut = true;
          _tracing = false;
        });
      } else {
        safeSetState(() {
          _result = result;
          _tracing = false;
        });
      }
    } catch (e) {
      AppLogging.meshcore('event=trace.send_failed error=$e', error: true);
      if (!mounted) return;
      safeSetState(() {
        _failed = true;
        _tracing = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final contactsState = ref.watch(meshCoreContactsProvider);
    // Filter to actionable trace targets - chat + repeater. Sensors
    // and rooms aren't useful trace destinations.
    final route = ref.watch(meshCoreTraceRouteProvider);
    final query = _searchQuery.trim().toLowerCase();
    final eligible = contactsState.contacts
        .where((c) => c.isChat || c.isRepeater)
        .where(
          (c) =>
              query.isEmpty ||
              c.displayName.toLowerCase().contains(query) ||
              c.publicKeyHex.startsWith(query),
        )
        .toList(growable: false);
    final probing = _probing || _stopsAt != null;
    final picking =
        _result == null && !_tracing && !_failed && !_timedOut && !probing;
    final canProbe =
        _timedOut &&
        !_customRoute &&
        _probeableRoute(contactsState.contacts) != null;
    final canRun = _customRoute ? route.request != null : _selected != null;
    // The route builder insets its own rows (some carry their own margin).
    final listPadding = picking && _customRoute
        ? const EdgeInsets.symmetric(vertical: AppTheme.spacing16)
        : const EdgeInsets.all(AppTheme.spacing16);

    // Sheet shell is `context.background` globally (see
    // `AppBottomSheet`); contact row cards (`context.card`, lighter)
    // pop naturally on top.
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(
            AppTheme.spacing16,
            AppTheme.spacing12,
            AppTheme.spacing16,
            AppTheme.spacing8,
          ),
          child: Row(
            children: [
              Icon(Icons.route_rounded, color: context.accentColor, size: 22),
              const SizedBox(width: AppTheme.spacing8),
              Expanded(
                child: Text(
                  l.meshcoreTracePathTitle,
                  style: TextStyle(
                    color: context.textPrimary,
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                    fontFamily: AppTheme.fontFamily,
                  ),
                ),
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        if (picking) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(
              AppTheme.spacing16,
              AppTheme.spacing12,
              AppTheme.spacing16,
              0,
            ),
            child: ChipSelector<bool>(
              value: _customRoute,
              options: [
                ChipOption(
                  value: false,
                  label: l.meshcoreTraceModeContact,
                  icon: Icons.person_rounded,
                  color: context.accentColor,
                ),
                ChipOption(
                  value: true,
                  label: l.meshcoreTraceModeCustom,
                  icon: Icons.alt_route_rounded,
                  color: context.accentColor,
                ),
              ],
              onChanged: _setMode,
            ),
          ),
          SearchFilterHeader(
            searchController: _searchController,
            searchQuery: _searchQuery,
            onSearchChanged: (v) => safeSetState(() => _searchQuery = v),
            hintText: _customRoute
                ? l.meshcoreTraceRouteSearchHint
                : l.meshcoreSearchContactsHint,
          ),
        ],
        Expanded(
          child: ListView(
            controller: widget.scrollController,
            padding: listPadding,
            children: [
              if (_result != null)
                _buildResult(context, _result!)
              else if (_tracing)
                _buildRunning(context)
              else if (_probing)
                _buildProbing(context, contactsState.contacts)
              else if (_stopsAt != null)
                _buildProbeOutcome(context, contactsState.contacts)
              else if (_failed)
                StatusBanner.error(
                  title: l.meshcoreTracePathFailed,
                  icon: Icons.error_outline_rounded,
                )
              else if (_timedOut)
                StatusBanner.warning(
                  title: l.meshcoreTracePathTimeout,
                  subtitle: !_customRoute
                      ? l.meshcoreTracePathRepeatNote
                      : route.returnSameWay
                      ? l.meshcoreTraceRouteTimeoutNote
                      : l.meshcoreTraceRouteTimeoutNoteOneWay,
                  icon: Icons.hourglass_empty_rounded,
                )
              else if (_customRoute)
                MeshCoreTraceRouteBuilder(
                  searchQuery: _searchQuery,
                  onHopAdded: _clearSearchAfterAdd,
                )
              else
                _buildPicker(context, eligible),
            ],
          ),
        ),
        if (_result != null && _customRoute)
          BottomActionBar(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () => safeSetState(() => _result = null),
                        icon: const Icon(Icons.edit_rounded),
                        label: Text(l.meshcoreTraceRouteEdit),
                      ),
                    ),
                    // A route that returns the same way already measures
                    // both directions; reversing it would only change which
                    // repeater the radio must reach first. One way, the
                    // other order is a different test.
                    if (!route.returnSameWay && route.hops.length > 1) ...[
                      const SizedBox(width: AppTheme.spacing12),
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: _reverseAndTrace,
                          icon: const Icon(Icons.swap_vert_rounded),
                          label: Text(l.meshcoreTraceRouteTraceReversed),
                        ),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: AppTheme.spacing8),
                PrimaryGradientButton(
                  label: l.meshcoreTraceRouteTraceAgain,
                  icon: Icons.refresh_rounded,
                  enabled: route.request != null,
                  onPressed: _runTrace,
                ),
              ],
            ),
          ),
        if (_stopsAt != null)
          BottomActionBar(
            child: Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: () => safeSetState(_clearProbe),
                    child: Text(l.commonBack),
                  ),
                ),
                const SizedBox(width: AppTheme.spacing12),
                Expanded(
                  child: PrimaryGradientButton(
                    label: l.meshcoreTraceEditAsRoute,
                    icon: Icons.alt_route_rounded,
                    onPressed: _editAsRoute,
                  ),
                ),
              ],
            ),
          ),
        if (_failed || _timedOut)
          BottomActionBar(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // A trace that times out says nothing about where it
                // stopped; these find out, or hand the route over to edit.
                if (canProbe) ...[
                  OutlinedButton.icon(
                    onPressed: _findWhereItStops,
                    icon: const Icon(Icons.location_searching_rounded),
                    label: Text(l.meshcoreTraceFindWhereItStops),
                  ),
                  const SizedBox(height: AppTheme.spacing8),
                ],
                if (_timedOut && !_customRoute) ...[
                  OutlinedButton.icon(
                    onPressed: _editAsRoute,
                    icon: const Icon(Icons.alt_route_rounded),
                    label: Text(l.meshcoreTraceEditAsRoute),
                  ),
                  const SizedBox(height: AppTheme.spacing8),
                ],
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () => safeSetState(() {
                          _failed = false;
                          _timedOut = false;
                        }),
                        child: Text(l.commonBack),
                      ),
                    ),
                    const SizedBox(width: AppTheme.spacing12),
                    Expanded(
                      child: PrimaryGradientButton(
                        label: l.commonRetry,
                        icon: Icons.refresh_rounded,
                        onPressed: _runTrace,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        if (picking)
          // The sheet does not resize for the keyboard; lift the bar so
          // Run stays reachable while searching.
          Padding(
            padding: EdgeInsets.only(
              bottom: MediaQuery.viewInsetsOf(context).bottom,
            ),
            child: BottomActionBar(
              child: PrimaryGradientButton(
                label: l.meshcoreTracePathRunButton,
                icon: Icons.play_arrow_rounded,
                enabled: canRun,
                onPressed: _runTrace,
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildPicker(BuildContext context, List<MeshCoreContact> eligible) {
    final l = context.l10n;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          l.meshcoreTracePathPickContact,
          style: TextStyle(
            color: context.textSecondary,
            fontSize: 13,
            fontFamily: AppTheme.fontFamily,
          ),
        ),
        const SizedBox(height: AppTheme.spacing4),
        Text(
          l.meshcoreTracePathRepeatNote,
          style: TextStyle(
            color: context.textTertiary,
            fontSize: 12,
            fontFamily: AppTheme.fontFamily,
          ),
        ),
        const SizedBox(height: AppTheme.spacing12),
        for (final c in eligible)
          // Its own semantics node, so iOS exposes each contact as a
          // separate button instead of folding the list into one.
          Semantics(
            container: true,
            child: Padding(
              padding: const EdgeInsets.only(bottom: AppTheme.spacing4),
              // The row's own Material carries the fill, so the ListTile's
              // tap splash shows on it.
              child: Material(
                color: _selected?.publicKeyHex == c.publicKeyHex
                    ? context.accentColor.withValues(alpha: 0.15)
                    : context.card,
                borderRadius: BorderRadius.circular(AppTheme.radius12),
                clipBehavior: Clip.antiAlias,
                child: ListTile(
                  dense: true,
                  leading: Icon(
                    c.isRepeater
                        ? Icons.cell_tower_rounded
                        : Icons.person_rounded,
                    color: _selected?.publicKeyHex == c.publicKeyHex
                        ? context.accentColor
                        : context.textSecondary,
                  ),
                  title: Text(
                    c.displayName.isNotEmpty
                        ? c.displayName
                        : l.meshcoreContactUnknownName,
                    style: TextStyle(
                      color: context.textPrimary,
                      fontFamily: AppTheme.fontFamily,
                    ),
                  ),
                  subtitle: Text(
                    c.localizedPathLabel(l),
                    style: TextStyle(
                      color: context.textTertiary,
                      fontFamily: AppTheme.fontFamily,
                      fontSize: 12,
                    ),
                  ),
                  onTap: () {
                    FocusScope.of(context).unfocus();
                    safeSetState(() => _selected = c);
                  },
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildRunning(BuildContext context) {
    final l = context.l10n;
    final target = _selected;
    final name = target?.displayName.isNotEmpty == true
        ? target!.displayName
        : l.meshcoreContactUnknownName;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppTheme.spacing24),
      child: Column(
        children: [
          const CircularProgressIndicator(),
          const SizedBox(height: AppTheme.spacing16),
          Text(
            _customRoute
                ? l.meshcoreTraceRouteTracing
                : l.meshcoreTracePathTracing(name),
            style: TextStyle(
              color: context.textSecondary,
              fontFamily: AppTheme.fontFamily,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildResult(BuildContext context, MeshCoreTraceResult result) {
    final l = context.l10n;
    final target = _selected;
    final name = target?.displayName.isNotEmpty == true
        ? target!.displayName
        : l.meshcoreContactUnknownName;
    final contacts = ref.read(meshCoreContactsProvider).contacts;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          _customRoute
              ? l.meshcoreTraceRouteResultHeadline
              : l.meshcoreTracePathResultHeadline(name),
          style: TextStyle(
            color: context.textPrimary,
            fontSize: 15,
            fontWeight: FontWeight.w600,
            fontFamily: AppTheme.fontFamily,
          ),
        ),
        const SizedBox(height: AppTheme.spacing4),
        Text(
          l.meshcoreTracePathHops(result.hops.length),
          style: TextStyle(
            color: context.textTertiary,
            fontSize: 12,
            fontFamily: AppTheme.fontFamily,
          ),
        ),
        const SizedBox(height: AppTheme.spacing12),
        ..._linkRows(result, contacts),
        // A route trace keeps its actions in the bottom bar.
        if (!_customRoute) ...[
          const SizedBox(height: AppTheme.spacing16),
          OutlinedButton(
            onPressed: () {
              Navigator.of(context).pop();
            },
            child: Text(l.meshcoreTracePathClose),
          ),
        ],
      ],
    );
  }

  List<Widget> _linkRows(
    MeshCoreTraceResult result,
    List<MeshCoreContact> contacts,
  ) {
    final links = meshCoreTraceLinks(result);
    final weakest = _weakestReading(links);
    return [
      for (final link in links)
        _TraceLinkRow(
          link: link,
          contacts: contacts,
          weakest: weakest != null && identical(link, weakest.$1),
          weakestIsReturn: weakest?.$2 ?? false,
        ),
    ];
  }

  // A hop on the contact's route by name: the contact itself last, a
  // known repeater, or its hash.
  String _probeHopName(
    BuildContext context,
    int index,
    List<MeshCoreContact> contacts,
  ) {
    final route = _probeRoute!;
    final target = _selected;
    if (index == route.hops.length - 1 && target != null) {
      return target.displayName.isNotEmpty
          ? target.displayName
          : context.l10n.meshcoreContactUnknownName;
    }
    final hash = route.hops[index];
    return meshCoreTraceHopName(hash, contacts) ?? meshCoreTraceHex(hash);
  }

  Widget _buildProbing(BuildContext context, List<MeshCoreContact> contacts) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppTheme.spacing24),
      child: Column(
        children: [
          const CircularProgressIndicator(),
          const SizedBox(height: AppTheme.spacing16),
          Text(
            context.l10n.meshcoreTraceProbeRunning(
              _probeHopName(context, _probeStep, contacts),
              _probeStep + 1,
              _probeTotal,
            ),
            textAlign: TextAlign.center,
            style: TextStyle(
              color: context.textSecondary,
              fontFamily: AppTheme.fontFamily,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildProbeOutcome(
    BuildContext context,
    List<MeshCoreContact> contacts,
  ) {
    final l = context.l10n;
    final stopsAt = _stopsAt!;
    final last = _probeRoute!.hops.length - 1;
    final missing = _probeHopName(context, stopsAt, contacts);
    final String detail;
    if (stopsAt == 0) {
      detail = l.meshcoreTraceProbeFirstHop(missing);
    } else {
      final previous = _probeHopName(context, stopsAt - 1, contacts);
      detail = stopsAt == last
          ? l.meshcoreTraceProbeLastHop(missing, previous)
          : l.meshcoreTraceProbeMidHop(missing, previous);
    }
    final answered = _probeResult;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        StatusBanner.warning(
          title: l.meshcoreTraceProbeNoAnswer(missing),
          subtitle: detail,
          icon: Icons.location_searching_rounded,
        ),
        if (answered != null) ...[
          const SizedBox(height: AppTheme.spacing16),
          Text(
            l.meshcoreTraceProbeAnswered,
            style: TextStyle(
              color: context.textPrimary,
              fontSize: 15,
              fontWeight: FontWeight.w600,
              fontFamily: AppTheme.fontFamily,
            ),
          ),
          const SizedBox(height: AppTheme.spacing12),
          ..._linkRows(answered, contacts),
        ],
      ],
    );
  }
}

// The lowest SNR across every link and direction, as the link and whether
// it was the way back. Null with a single link: its two directions differ
// by measurement noise as often as not, so calling one "weakest" says
// nothing about which hop holds the route back.
(MeshCoreTraceLink, bool)? _weakestReading(List<MeshCoreTraceLink> links) {
  if (links.length < 2) return null;
  (MeshCoreTraceLink, bool)? weakest;
  double? lowest;
  var readings = 0;
  for (final link in links) {
    for (final (snr, isReturn) in [
      (link.snrDb, false),
      (link.returnSnrDb, true),
    ]) {
      if (snr == null) continue;
      readings++;
      if (lowest == null || snr < lowest) {
        lowest = snr;
        weakest = (link, isReturn);
      }
    }
  }
  return readings < 2 ? null : weakest;
}

// One link of a trace result: "You <-> Ridge" with how well each end heard
// the other, or "Ridge -> Bay" with the one reading for a one-way trace. A
// hop is named when exactly one known repeater has its hash, otherwise
// shown as the hash.
class _TraceLinkRow extends StatelessWidget {
  const _TraceLinkRow({
    required this.link,
    required this.contacts,
    required this.weakest,
    required this.weakestIsReturn,
  });

  final MeshCoreTraceLink link;
  final List<MeshCoreContact> contacts;
  final bool weakest;
  final bool weakestIsReturn;

  String _end(BuildContext context, Uint8List? hash) {
    if (hash == null) return context.l10n.meshcoreTraceRouteYou;
    return meshCoreTraceHopName(hash, contacts) ?? meshCoreTraceHex(hash);
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final arrow = link.paired ? ' \u2194 ' : ' \u2192 ';
    final title = '${_end(context, link.from)}$arrow${_end(context, link.to)}';
    final valueStyle = context.bodySmallStyle?.copyWith(
      color: context.textSecondary,
    );
    final weakStyle = valueStyle?.copyWith(
      color: SemanticColors.warning,
      fontWeight: FontWeight.w600,
    );
    String snr(double v) => v.toStringAsFixed(1);
    final out = link.snrDb;
    final back = link.returnSnrDb;

    return Container(
      margin: const EdgeInsets.only(bottom: AppTheme.spacing4),
      padding: const EdgeInsets.symmetric(
        horizontal: AppTheme.spacing12,
        vertical: AppTheme.spacing8,
      ),
      decoration: BoxDecoration(
        color: context.card,
        borderRadius: BorderRadius.circular(AppTheme.radius12),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: context.bodySecondaryStyle?.copyWith(
                    color: context.textPrimary,
                  ),
                ),
                if (weakest) Text(l.meshcoreTraceLinkWeakest, style: weakStyle),
              ],
            ),
          ),
          const SizedBox(width: AppTheme.spacing12),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              if (out != null)
                Text(
                  link.paired
                      ? l.meshcoreTraceLinkOut(snr(out))
                      : l.meshcoreSnrLabel(snr(out)),
                  style: weakest && !weakestIsReturn ? weakStyle : valueStyle,
                ),
              if (link.paired)
                Text(
                  back != null
                      ? l.meshcoreTraceLinkBack(snr(back))
                      : l.meshcoreTraceLinkBackMissing,
                  style: weakest && weakestIsReturn ? weakStyle : valueStyle,
                ),
            ],
          ),
        ],
      ),
    );
  }
}
