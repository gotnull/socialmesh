// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/theme.dart';
import '../../../core/units/byte_format.dart';
import '../../../core/widgets/settings_primitives.dart';
import '../../../generated/meshtastic/config.pbenum.dart' as config_pbenum;
import '../../../providers/app_providers.dart';
import '../../../utils/version_compare.dart';
import '../../device/ambient_lighting_config_screen.dart';
import '../../device/device_config_screen.dart';
import '../../device/pax_counter_config_screen.dart';
import '../../device/region_selection_screen.dart';
import '../../device/serial_config_screen.dart';
import '../../device/telemetry_config_screen.dart';
import '../bluetooth_config_screen.dart';
import '../detection_sensor_config_screen.dart';
import '../device_management_screen.dart';
import '../display_config_screen.dart';
import '../external_notification_config_screen.dart';
import '../mesh_beacon_config_screen.dart';
import '../mqtt_config_screen.dart';
import '../network_config_screen.dart';
import '../position_config_screen.dart';
import '../power_config_screen.dart';
import '../radio_config_screen.dart';
import '../range_test_screen.dart';
import '../security_config_screen.dart';
import '../store_forward_config_screen.dart';
import '../traffic_management_config_screen.dart';

/// Firmware from which the Range Test module no longer exists. Offering its
/// settings to a radio that cannot run it produces a screen whose every write
/// is silently dropped, so the entry is hidden instead.
final SemanticVersion _rangeTestRemovedFrom = SemanticVersion(2, 8, 0);

/// Firmware that introduced the Mesh Beacon module.
final SemanticVersion _meshBeaconAddedIn = SemanticVersion(2, 8, 0);

// Firmware of the node the config screens write to: the remote admin target
// when one is set, otherwise the connected radio. Null when unknown or
// unparseable.
SemanticVersion? _configTargetFirmwareVersion(WidgetRef ref) {
  final nodeNum =
      ref.watch(remoteAdminTargetProvider) ?? ref.watch(myNodeNumProvider);
  if (nodeNum == null) return null;
  return firmwareSemanticVersion(
    ref.watch(nodesProvider)[nodeNum]?.firmwareVersion,
  );
}

/// Whether the node being configured still ships the Range Test module.
/// Unknown or unparseable firmware keeps the entry visible: hiding a module
/// on a guess is worse than showing it to a radio that lacks it.
bool rangeTestModuleAvailable(WidgetRef ref) {
  final version = _configTargetFirmwareVersion(ref);
  if (version == null) return true;
  return !version.isAtLeast(_rangeTestRemovedFrom);
}

/// Whether the node being configured ships the Mesh Beacon module. Unknown
/// firmware keeps the entry visible for the same reason as above.
bool meshBeaconModuleAvailable(WidgetRef ref) {
  final version = _configTargetFirmwareVersion(ref);
  if (version == null) return true;
  return version.isAtLeast(_meshBeaconAddedIn);
}

/// Opens the region editor for the node being configured.
///
/// RegionSelectionScreen always writes to the connected radio and runs its
/// reboot and reconnect cycle, so while remote admin targets another node the
/// region is edited in Radio Configuration, which writes to that node.
void openRegionSettings(BuildContext context, WidgetRef ref) {
  final isRemote = ref.read(remoteAdminTargetProvider) != null;
  Navigator.push(
    context,
    MaterialPageRoute(
      builder: (_) => isRemote
          ? const RadioConfigScreen()
          : const RegionSelectionScreen(isInitialSetup: false),
    ),
  );
}

/// The DEVICE and MODULES lists of radio config screens. Each screen writes
/// to the remote admin target when one is set, otherwise to the connected
/// radio.
///
/// [deviceLeading] and [deviceTrailing] hold rows that act on the connected
/// radio only; they sit before Region and after Device Management.
class RadioConfigSections extends ConsumerWidget {
  const RadioConfigSections({
    super.key,
    this.deviceLeading = const [],
    this.deviceTrailing = const [],
  });

  final List<Widget> deviceLeading;
  final List<Widget> deviceTrailing;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;

    // While remote admin is active the Region tile edits the remote node, so
    // the local radio's region and its unset warning do not apply to it.
    final regionAsync = ref.watch(deviceRegionProvider);
    final remoteAdmin = ref.watch(remoteAdminProvider);
    final remoteAdminNode = remoteAdmin.targetNodeNum;
    final localRegionUnset =
        remoteAdminNode == null &&
        regionAsync.whenOrNull(
              data: (r) =>
                  r == config_pbenum.Config_LoRaConfig_RegionCode.UNSET,
            ) ==
            true;
    final regionSubtitle = remoteAdminNode != null
        ? l10n.settingsTileRegionRemoteSubtitle(
            remoteAdmin.targetNodeName ?? formatNodeId(remoteAdminNode),
          )
        : regionAsync.when(
            data: (region) {
              if (region == config_pbenum.Config_LoRaConfig_RegionCode.UNSET) {
                return l10n.settingsNotConfigured;
              }
              final regionInfo = getAvailableRegions(context)
                  .where((r) => r.code == region)
                  .firstOrNull;
              if (regionInfo != null) {
                return '${regionInfo.name} (${regionInfo.frequency})';
              }
              return region.name;
            },
            loading: () => l10n.settingsLoadingStatus,
            error: (e, _) => l10n.settingsRegionConfigureSubtitle,
          );

    SettingsNavTile screenTile({
      required IconData icon,
      required String title,
      required String subtitle,
      required Widget screen,
    }) {
      return SettingsNavTile(
        icon: icon,
        title: title,
        subtitle: subtitle,
        onTap: () =>
            Navigator.push(context, MaterialPageRoute(builder: (_) => screen)),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SettingsListSectionHeader(title: l10n.settingsSectionDevice),
        ...deviceLeading,
        SettingsNavTile(
          icon: localRegionUnset ? Icons.warning_amber_rounded : Icons.language,
          iconColor: localRegionUnset ? AccentColors.orange : null,
          title: l10n.settingsTileRegionTitle,
          subtitle: regionSubtitle,
          subtitleColor: localRegionUnset ? AccentColors.orange : null,
          onTap: () => openRegionSettings(context, ref),
        ),
        screenTile(
          icon: Icons.settings,
          title: l10n.settingsTileDeviceRoleTitle,
          subtitle: l10n.settingsTileDeviceRoleSubtitle,
          screen: const DeviceConfigScreen(),
        ),
        screenTile(
          icon: Icons.radio,
          title: l10n.settingsTileRadioConfigTitle,
          subtitle: l10n.settingsTileRadioConfigSubtitle,
          screen: const RadioConfigScreen(),
        ),
        screenTile(
          icon: Icons.gps_fixed,
          title: l10n.settingsTilePositionTitle,
          subtitle: l10n.settingsTilePositionSubtitle,
          screen: const PositionConfigScreen(),
        ),
        screenTile(
          icon: Icons.display_settings,
          title: l10n.settingsTileDisplaySettingsTitle,
          subtitle: l10n.settingsTileDisplaySettingsSubtitle,
          screen: const DisplayConfigScreen(),
        ),
        screenTile(
          icon: Icons.bluetooth,
          title: l10n.settingsTileBluetoothTitle,
          subtitle: l10n.settingsTileBluetoothSubtitle,
          screen: const BluetoothConfigScreen(),
        ),
        screenTile(
          icon: Icons.wifi,
          title: l10n.settingsTileNetworkTitle,
          subtitle: l10n.settingsTileNetworkSubtitle,
          screen: const NetworkConfigScreen(),
        ),
        screenTile(
          icon: Icons.battery_full,
          title: l10n.settingsTilePowerManagementTitle,
          subtitle: l10n.settingsTilePowerManagementSubtitle,
          screen: const PowerConfigScreen(),
        ),
        screenTile(
          icon: Icons.security,
          title: l10n.settingsTileSecurityTitle,
          subtitle: l10n.settingsTileSecuritySubtitle,
          screen: const SecurityConfigScreen(),
        ),
        screenTile(
          icon: Icons.power_settings_new,
          title: l10n.settingsTileDeviceManagementTitle,
          subtitle: l10n.settingsTileDeviceManagementSubtitle,
          screen: const DeviceManagementScreen(),
        ),
        ...deviceTrailing,

        const SizedBox(height: AppTheme.spacing16),

        SettingsListSectionHeader(title: l10n.settingsSectionModules),
        screenTile(
          icon: Icons.cloud,
          title: l10n.settingsTileMqttTitle,
          subtitle: l10n.settingsTileMqttSubtitle,
          screen: const MqttConfigScreen(),
        ),
        if (rangeTestModuleAvailable(ref))
          screenTile(
            icon: Icons.radar,
            title: l10n.settingsTileRangeTestTitle,
            subtitle: l10n.settingsTileRangeTestSubtitle,
            screen: const RangeTestScreen(),
          ),
        screenTile(
          icon: Icons.storage,
          title: l10n.settingsTileStoreForwardTitle,
          subtitle: l10n.settingsTileStoreForwardSubtitle,
          screen: const StoreForwardConfigScreen(),
        ),
        screenTile(
          icon: Icons.sensors,
          title: l10n.settingsTileDetectionSensorTitle,
          subtitle: l10n.settingsTileDetectionSensorSubtitle,
          screen: const DetectionSensorConfigScreen(),
        ),
        screenTile(
          icon: Icons.notifications_active,
          title: l10n.settingsTileExternalNotificationTitle,
          subtitle: l10n.settingsTileExternalNotificationSubtitle,
          screen: const ExternalNotificationConfigScreen(),
        ),
        screenTile(
          icon: Icons.lightbulb_outline,
          title: l10n.settingsTileAmbientLightingTitle,
          subtitle: l10n.settingsTileAmbientLightingSubtitle,
          screen: const AmbientLightingConfigScreen(),
        ),
        screenTile(
          icon: Icons.people_outline,
          title: l10n.settingsTilePaxCounterTitle,
          subtitle: l10n.settingsTilePaxCounterSubtitle,
          screen: const PaxCounterConfigScreen(),
        ),
        screenTile(
          icon: Icons.analytics_outlined,
          title: l10n.settingsTileTelemetryIntervalsTitle,
          subtitle: l10n.settingsTileTelemetryIntervalsSubtitle,
          screen: const TelemetryConfigScreen(),
        ),
        screenTile(
          icon: Icons.usb_rounded,
          title: l10n.settingsTileSerialTitle,
          subtitle: l10n.settingsTileSerialSubtitle,
          screen: const SerialConfigScreen(),
        ),
        screenTile(
          icon: Icons.traffic,
          title: l10n.settingsTileTrafficManagementTitle,
          subtitle: l10n.settingsTileTrafficManagementSubtitle,
          screen: const TrafficManagementConfigScreen(),
        ),
        if (meshBeaconModuleAvailable(ref))
          screenTile(
            icon: Icons.cell_tower,
            title: l10n.settingsTileMeshBeaconTitle,
            subtitle: l10n.settingsTileMeshBeaconSubtitle,
            screen: const MeshBeaconConfigScreen(),
          ),
      ],
    );
  }
}
