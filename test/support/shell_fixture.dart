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

class _Tab extends MainShellIndexNotifier {
  _Tab(this._tab);

  final int _tab;

  @override
  int build() => _tab;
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

ProviderContainer? _owned;

// The fixture owns one container per test. unmountShell disposes it after
// the widgets, and tear-down disposes it if a test never unmounted.
void _own(ProviderContainer container) {
  _owned = container;
  addTearDown(_disposeOwned);
}

void _disposeOwned() {
  _owned?.dispose();
  _owned = null;
}

Future<SettingsService> _freshSettings() async {
  SharedPreferences.setMockInitialValues({});
  dotenv.loadFromString(envString: 'AETHER_ENABLED=false');
  final settings = SettingsService();
  await settings.init();
  return settings;
}

Widget _app(Widget home, Brightness brightness, [Locale? locale]) =>
    MaterialApp(
      locale: locale,
      theme: brightness == Brightness.dark
          ? AppTheme.darkTheme(AccentColors.green)
          : AppTheme.lightTheme(AccentColors.green),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: home,
    );

/// Tabs of MainShell by logical index.
abstract final class MainShellTab {
  static const int messages = 0;
  static const int map = 1;
  static const int nodes = 2;
  static const int dashboard = 3;
}

/// Pumps MainShell showing [landingTab] (default Nodes) and settles one
/// second.
Future<void> pumpMainShell(
  WidgetTester tester, {
  Map<int, MeshNode> nodes = const {},
  int landingTab = MainShellTab.nodes,
  Brightness brightness = Brightness.dark,
  Locale? locale,
}) async {
  await loadAppFonts();
  final settings = await _freshSettings();

  final container = ProviderContainer(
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
      mainShellIndexProvider.overrideWith(() => _Tab(landingTab)),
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
  );
  _own(container);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: _app(const MainShell(), brightness, locale),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(seconds: 1));
}

/// Pumps MeshCoreShell (no radio session) on its first tab and settles one
/// second. All four tabs are mounted, as in the app (IndexedStack).
Future<void> pumpMeshCoreShell(
  WidgetTester tester, {
  Brightness brightness = Brightness.dark,
}) async {
  await loadAppFonts();
  final settings = await _freshSettings();

  final container = ProviderContainer(
    overrides: [
      settingsServiceProvider.overrideWith((ref) async => settings),
      purchaseStateProvider.overrideWith(_Purchases.new),
    ],
  );
  _own(container);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: _app(const MeshCoreShell(), brightness),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(seconds: 1));
}

/// Pumps [home] on its own with fresh settings and the purchase override,
/// for screens shown outside the shells (onboarding, scanner).
Future<void> pumpStandaloneScreen(
  WidgetTester tester,
  Widget home, {
  Brightness brightness = Brightness.dark,
  Locale? locale,
}) async {
  await loadAppFonts();
  final settings = await _freshSettings();
  final container = ProviderContainer(
    overrides: [
      settingsServiceProvider.overrideWith((ref) async => settings),
      purchaseStateProvider.overrideWith(_Purchases.new),
    ],
  );
  _own(container);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: _app(home, brightness, locale),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(seconds: 1));
}

/// Unmounts the widget tree and lets timers started by providers (reconnect
/// and recovery timers) run out, so no timer is pending when the test ends.
/// The provider container outlives the widgets by one frame and is then
/// disposed, as in the app, where the scope outlives every screen.
Future<void> unmountShell(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump();
  _disposeOwned();
  await tester.pump(const Duration(seconds: 5));
}
