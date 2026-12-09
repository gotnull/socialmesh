// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)
import 'package:flutter/material.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:socialmesh/core/theme.dart';
import 'package:socialmesh/core/transport.dart';
import 'package:socialmesh/features/incidents/providers/mesh_incident_providers.dart';
import 'package:socialmesh/features/navigation/main_shell.dart';
import 'package:socialmesh/features/navigation/meshcore_shell.dart';
import 'package:socialmesh/features/nodedex/providers/node_groups_provider.dart';
import 'package:socialmesh/l10n/app_localizations.dart';
import 'package:socialmesh/models/mesh_models.dart';
import 'package:socialmesh/models/subscription_models.dart';
import 'package:socialmesh/providers/app_providers.dart';
import 'package:socialmesh/providers/connection_providers.dart';
import 'package:socialmesh/providers/countdown_providers.dart';
import 'package:socialmesh/providers/mesh_explorer_providers.dart';
import 'package:socialmesh/providers/presence_providers.dart';
import 'package:socialmesh/providers/social_providers.dart';
import 'package:socialmesh/providers/splash_mesh_provider.dart';
import 'package:socialmesh/providers/subscription_providers.dart';
import 'package:socialmesh/providers/whats_new_providers.dart';
import 'package:socialmesh/services/storage/storage_service.dart';

import 'layout_checks.dart';

// Pumps MainShell with provider overrides and synthetic data, for layout and
// navigation tests. No real names, positions or keys appear in fixture data.

class _Device extends DeviceConnectionNotifier {
  @override
  DeviceConnectionState2 build() =>
      const DeviceConnectionState2(state: DevicePairingState.connected);
}

class _Nodes extends NodesNotifier {
  _Nodes(this._nodes);

  final Map<int, MeshNode> _nodes;

  @override
  Map<int, MeshNode> build() => _nodes;
}

class _Groups extends NodeGroupsNotifier {
  @override
  Future<NodeGroupsState> build() async => const NodeGroupsState();
}

class _Presence extends PresenceNotifier {
  @override
  Map<int, NodePresence> build() => {};
}

class _MyNode extends MyNodeNumNotifier {
  @override
  int? build() => null;
}

class _Purchases extends PurchaseStateNotifier {
  @override
  PurchaseState build() => const PurchaseState();
}

class _Peers extends NewMeshPeerCountNotifier {
  @override
  int build() => 0;
}

/// Synthetic nodes: fixed numbers, invented names (one at the 39-character
/// long-name limit), no positions and no last-heard time, so every pump
/// renders the same text.
Map<int, MeshNode> fixtureNodes({int count = 12}) {
  final nodes = <int, MeshNode>{};
  for (var i = 0; i < count; i++) {
    final num = 0x10000000 + i;
    nodes[num] = MeshNode(
      nodeNum: num,
      longName: i == 0
          ? 'Fixture Node With A Very Long Name 0000'
          : 'Fixture Node $i',
      shortName: 'FX${i.toString().padLeft(2, '0')}',
    );
  }
  return nodes;
}

Future<SettingsService> _freshSettings() async {
  SharedPreferences.setMockInitialValues({});
  dotenv.loadFromString(envString: 'AETHER_ENABLED=false');
  final settings = SettingsService();
  await settings.init();
  return settings;
}

Widget _app(Widget home) => MaterialApp(
  theme: AppTheme.darkTheme(AccentColors.green),
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  home: home,
);

/// Pumps MainShell on its default landing tab (Nodes) and settles one second.
Future<void> pumpMainShell(
  WidgetTester tester, {
  Map<int, MeshNode> nodes = const {},
}) async {
  await loadAppFonts();
  final settings = await _freshSettings();

  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        settingsServiceProvider.overrideWith((ref) async => settings),
        connectionStateProvider.overrideWith(
          (ref) => Stream.value(DeviceConnectionState.connected),
        ),
        deviceConnectionProvider.overrideWith(_Device.new),
        needsRegionSetupProvider.overrideWithValue(false),
        firestoreConfigWatcherProvider.overrideWith((ref) => Stream.empty()),
        clientNotificationStreamProvider.overrideWith((ref) => Stream.empty()),
        activeHelpRequestsProvider.overrideWith((ref) async => []),
        hasActiveCountdownsProvider.overrideWithValue(false),
        nodesProvider.overrideWith(() => _Nodes(nodes)),
        myNodeNumProvider.overrideWith(_MyNode.new),
        nodeGroupsProvider.overrideWith(_Groups.new),
        presenceMapProvider.overrideWith(_Presence.new),
        linkedNodeIdsProvider.overrideWith((ref) => Stream.value([])),
        newMeshPeerCountProvider.overrideWith(_Peers.new),
        purchaseStateProvider.overrideWith(_Purchases.new),
        whatsNewHasUnseenProvider.overrideWithValue(false),
        splashMeshConfigProvider.overrideWith(
          (ref) async => SplashMeshConfig.defaultConfig,
        ),
      ],
      child: _app(const MainShell()),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(seconds: 1));
}

/// Pumps MeshCoreShell (no radio session) on its first tab and settles one
/// second. All four tabs are mounted, as in the app (IndexedStack).
Future<void> pumpMeshCoreShell(WidgetTester tester) async {
  await loadAppFonts();
  final settings = await _freshSettings();

  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        settingsServiceProvider.overrideWith((ref) async => settings),
        purchaseStateProvider.overrideWith(_Purchases.new),
      ],
      child: _app(const MeshCoreShell()),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(seconds: 1));
}

/// Unmounts the shell and lets timers started by its providers (reconnect
/// and recovery timers) run out, so no timer is pending when the test ends.
Future<void> unmountShell(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(seconds: 5));
}
