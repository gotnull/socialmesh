// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

// The Bluetooth search banner counts the radios the list shows. A scan
// result the list filters out (no radio service advertised) must not turn
// the banner into "1 devices found" above an empty list.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:socialmesh/core/platform/platform_capabilities.dart';
import 'package:socialmesh/core/platform/platform_capabilities_provider.dart';
import 'package:socialmesh/core/theme.dart';
import 'package:socialmesh/core/transport.dart';
import 'package:socialmesh/features/scanner/scanner_screen.dart';
import 'package:socialmesh/l10n/app_localizations.dart';
import 'package:socialmesh/providers/app_providers.dart';
import 'package:socialmesh/providers/mdns_providers.dart';

class _ScanTransport extends DeviceTransport {
  _ScanTransport(this.results);

  final List<DeviceInfo> results;

  @override
  TransportType get type => TransportType.ble;

  @override
  bool get requiresFraming => false;

  @override
  bool get requiresWakeSequence => false;

  @override
  TransportReconnectMode get reconnectMode => TransportReconnectMode.scanBased;

  @override
  DeviceConnectionState get state => DeviceConnectionState.disconnected;

  @override
  Stream<DeviceConnectionState> get stateStream => const Stream.empty();

  @override
  Stream<List<int>> get dataStream => const Stream.empty();

  @override
  Stream<DeviceInfo> scan({Duration? timeout, bool scanAll = false}) =>
      Stream.fromIterable(results);

  @override
  Future<void> connect(DeviceInfo device) async {}

  @override
  Future<void> disconnect() async {}

  @override
  Future<void> enableNotifications() async {}

  @override
  Future<void> pollOnce() async {}

  @override
  Future<void> send(List<int> data) async {}

  @override
  Future<int?> readRssi() async => null;

  @override
  Future<void> dispose() async {}
}

class _NoMdnsDiscovery extends MdnsDiscoveryNotifier {
  @override
  Future<void> startScan() => Future<void>.value();
}

void main() {
  testWidgets('a filtered-out scan result is not counted in the banner', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final container = ProviderContainer.test(
      overrides: [
        platformCapabilitiesProvider.overrideWithValue(
          PlatformCapabilities.forTesting(
            platformFamily: PlatformFamily.mobile,
            supportsBle: true,
            supportsTcp: false,
            supportsMqtt: false,
            supportsSerial: false,
            supportsNotifications: false,
            supportsBackgroundLocation: false,
            supportsForegroundService: false,
            supportsFileExport: false,
            supportsSecureStorage: false,
            supportsLocalDatabase: false,
            supportsWebBridge: false,
            supportsBackupExclusion: false,
            supportsAppleWatchAndCarPlay: false,
          ),
        ),
        bleScanTransportProvider.overrideWithValue(
          _ScanTransport([
            DeviceInfo(
              id: 'AA:BB:CC:DD:EE:FF',
              name: 'Headphones',
              type: TransportType.ble,
              rssi: -50,
            ),
          ]),
        ),
        mdnsDiscoveryProvider.overrideWith(_NoMdnsDiscovery.new),
        appVersionProvider.overrideWith((ref) async => '1.90.0'),
      ],
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.darkTheme(AccentColors.magenta),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const ScannerScreen(isInline: true),
        ),
      ),
    );
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }

    expect(find.text('Headphones'), findsNothing);
    expect(find.text('1 devices found'), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 15));
  });
}
