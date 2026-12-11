// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)
import 'package:flutter/material.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:socialmesh/core/accessibility_theme_adapter.dart';
import 'package:socialmesh/core/routing/tagged_route_observer.dart';
import 'package:socialmesh/core/theme.dart';
import 'package:socialmesh/core/transport.dart';
import 'package:socialmesh/features/incidents/providers/mesh_incident_providers.dart';
import 'package:socialmesh/features/navigation/main_shell.dart';
import 'package:socialmesh/features/navigation/meshcore_shell.dart';
import 'package:socialmesh/features/nodedex/providers/node_groups_provider.dart';
import 'package:socialmesh/l10n/app_localizations.dart';
import 'package:socialmesh/models/accessibility_preferences.dart';
import 'package:socialmesh/models/mesh_models.dart';
import 'package:socialmesh/models/subscription_models.dart';
import 'package:socialmesh/providers/accessibility_providers.dart';
import 'package:socialmesh/providers/app_providers.dart';
import 'package:socialmesh/providers/connection_providers.dart';
import 'package:socialmesh/providers/open_routes_providers.dart';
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
  _Device(this._state);

  final DevicePairingState _state;

  @override
  DeviceConnectionState2 build() => DeviceConnectionState2(state: _state);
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

class _Accessibility extends AccessibilityPreferencesNotifier {
  _Accessibility(this._preferences);
  final AccessibilityPreferences _preferences;
  @override
  AccessibilityPreferences build() => _preferences;
}

class _Peers extends NewMeshPeerCountNotifier {
  @override
  int build() => 0;
}

/// Synthetic nodes: fixed numbers, invented names (one at the 39-character
/// long-name limit), no positions and no last-heard time, so every pump
/// renders the same text.
Map<int, MeshNode> fixtureNodes({int count = 12, bool detailed = false}) {
  final nodes = <int, MeshNode>{};
  final heard = DateTime(2026, 1, 1, 12);
  for (var i = 0; i < count; i++) {
    final num = 0x10000000 + i;
    final name = i == 0
        ? 'Fixture Node With A Very Long Name 0000'
        : 'Fixture Node $i';
    final shortName = 'FX${i.toString().padLeft(2, '0')}';
    // Detailed nodes carry every commonly shown field, at synthetic values
    // (a position in open ocean, a fixed date), so detail screens lay out
    // their full content.
    nodes[num] = detailed
        ? MeshNode(
            nodeNum: num,
            longName: name,
            shortName: shortName,
            userId: '!${num.toRadixString(16)}',
            latitude: -10.5 - i / 100,
            longitude: 160.25 + i / 100,
            altitude: 120,
            lastHeard: heard,
            firstHeard: heard.subtract(const Duration(days: 30)),
            snr: -7,
            rssi: -112,
            batteryLevel: 87,
            voltage: 4.05,
            channelUtilization: 18.4,
            airUtilTx: 3.2,
            uptimeSeconds: 987654,
            temperature: 21.5,
            humidity: 48,
            barometricPressure: 1013.2,
            firmwareVersion: '2.7.15.567b8ea',
            hardwareModel: 'HELTEC_V3',
            role: 'CLIENT',
            distance: 4321,
            hasPublicKey: true,
            lastHeardChannel: 0,
          )
        : MeshNode(nodeNum: num, longName: name, shortName: shortName);
  }
  return nodes;
}

ProviderContainer? _owned;

/// The provider container of the shell or screen the current test pumped.
ProviderContainer get fixtureContainer => _owned!;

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

Future<SettingsService> _freshSettings({bool adaptiveLayout = false}) async {
  SharedPreferences.setMockInitialValues({});
  dotenv.loadFromString(
    envString: 'AETHER_ENABLED=false\nADAPTIVE_LAYOUT_ENABLED=$adaptiveLayout',
  );
  final settings = SettingsService();
  await settings.init();
  return settings;
}

// The theme goes through AccessibilityThemeAdapter as in the app root, so
// density and contrast preferences reach the screens under test.
Widget _app(
  Widget home,
  Brightness brightness,
  AccessibilityPreferences accessibility, [
  Locale? locale,
  List<NavigatorObserver> navigatorObservers = const [],
]) => MaterialApp(
  locale: locale,
  navigatorObservers: navigatorObservers,
  theme: AccessibilityThemeAdapter.applyPreferences(
    baseTheme: brightness == Brightness.dark
        ? AppTheme.darkTheme(AccentColors.green)
        : AppTheme.lightTheme(AccentColors.green),
    preferences: accessibility,
  ),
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
  bool connected = true,
  bool countdowns = false,
  bool adaptiveLayout = false,
  List<Override> overrides = const [],
  Brightness brightness = Brightness.dark,
  AccessibilityPreferences accessibility = AccessibilityPreferences.defaults,
  Locale? locale,
}) async {
  await loadAppFonts(tester);
  final settings = await _freshSettings(adaptiveLayout: adaptiveLayout);

  final container = ProviderContainer(
    overrides: [
      settingsServiceProvider.overrideWith((ref) async => settings),
      connectionStateProvider.overrideWith(
        (ref) => Stream.value(
          connected
              ? DeviceConnectionState.connected
              : DeviceConnectionState.disconnected,
        ),
      ),
      deviceConnectionProvider.overrideWith(
        () => _Device(
          connected
              ? DevicePairingState.connected
              : DevicePairingState.disconnected,
        ),
      ),
      needsRegionSetupProvider.overrideWithValue(false),
      firestoreConfigWatcherProvider.overrideWith((ref) => Stream.empty()),
      clientNotificationStreamProvider.overrideWith((ref) => Stream.empty()),
      activeHelpRequestsProvider.overrideWith((ref) async => []),
      hasActiveCountdownsProvider.overrideWithValue(countdowns),
      nodesProvider.overrideWith(() => _Nodes(nodes)),
      mainShellIndexProvider.overrideWith(() => _Tab(landingTab)),
      myNodeNumProvider.overrideWith(_MyNode.new),
      nodeGroupsProvider.overrideWith(_Groups.new),
      presenceMapProvider.overrideWith(_Presence.new),
      linkedNodeIdsProvider.overrideWith((ref) => Stream.value([])),
      newMeshPeerCountProvider.overrideWith(_Peers.new),
      purchaseStateProvider.overrideWith(_Purchases.new),
      accessibilityPreferencesProvider.overrideWith(
        () => _Accessibility(accessibility),
      ),
      whatsNewHasUnseenProvider.overrideWithValue(false),
      splashMeshConfigProvider.overrideWith(
        (ref) async => SplashMeshConfig.defaultConfig,
      ),
      ...overrides,
    ],
  );
  _own(container);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: _app(const MainShell(), brightness, accessibility, locale, [
        _taggedRoutes(container),
      ]),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(seconds: 1));
}

/// Pumps MeshCoreShell (no radio session) on its first tab and settles one
/// second. All four tabs are mounted, as in the app (IndexedStack).
Future<void> pumpMeshCoreShell(
  WidgetTester tester, {
  bool adaptiveLayout = false,
  Brightness brightness = Brightness.dark,
  AccessibilityPreferences accessibility = AccessibilityPreferences.defaults,
  List<Override> overrides = const [],
}) async {
  await loadAppFonts(tester);
  final settings = await _freshSettings(adaptiveLayout: adaptiveLayout);

  final container = ProviderContainer(
    overrides: [
      settingsServiceProvider.overrideWith((ref) async => settings),
      purchaseStateProvider.overrideWith(_Purchases.new),
      accessibilityPreferencesProvider.overrideWith(
        () => _Accessibility(accessibility),
      ),
      ...overrides,
    ],
  );
  _own(container);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: _app(const MeshCoreShell(), brightness, accessibility, null, [
        _taggedRoutes(container),
      ]),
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
  AccessibilityPreferences accessibility = AccessibilityPreferences.defaults,
  Locale? locale,
  bool adaptiveLayout = false,
  List<Override> overrides = const [],
}) async {
  await loadAppFonts(tester);
  final settings = await _freshSettings(adaptiveLayout: adaptiveLayout);
  final container = ProviderContainer(
    overrides: [
      settingsServiceProvider.overrideWith((ref) async => settings),
      purchaseStateProvider.overrideWith(_Purchases.new),
      accessibilityPreferencesProvider.overrideWith(
        () => _Accessibility(accessibility),
      ),
      ...overrides,
    ],
  );
  _own(container);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: _app(home, brightness, accessibility, locale, [
        _taggedRoutes(container),
      ]),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(seconds: 1));
}

// As in the app root: lets a list's detail pane see which items are open
// full screen.
TaggedRouteObserver _taggedRoutes(ProviderContainer container) =>
    TaggedRouteObserver(
      onOpened: (name) =>
          container.read(openTaggedRoutesProvider.notifier).opened(name),
      onClosed: (name) =>
          container.read(openTaggedRoutesProvider.notifier).closed(name),
    );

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
