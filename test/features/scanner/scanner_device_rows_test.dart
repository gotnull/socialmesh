// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

// Each radio is one row: no details table under it, and its signal
// reading sits beside the bars. Rows keep the order radios were first
// heard, not their ids, so a radio heard later never lands above another.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:socialmesh/core/ble_system_devices.dart';
import 'package:socialmesh/core/platform/platform_capabilities.dart';
import 'package:socialmesh/core/platform/platform_capabilities_provider.dart';
import 'package:socialmesh/core/theme.dart';
import 'package:socialmesh/core/transport.dart';
import 'package:socialmesh/features/scanner/scanner_screen.dart';
import 'package:socialmesh/l10n/app_localizations.dart';
import 'package:socialmesh/l10n/app_localizations_en.dart';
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

final _l10n = AppLocalizationsEn();

DeviceInfo _radio(String id, String name, int rssi) => DeviceInfo(
  id: id,
  name: name,
  type: TransportType.ble,
  rssi: rssi,
  serviceUuids: const [MeshtasticBleUuids.serviceUuid],
);

void main() {
  test('rows keep first-heard order within a protocol', () {
    final early = _radio('ZZ', 'Heard first', -50);
    final late = _radio('AA', 'Heard second', -50);
    final unheard = _radio('BB', 'Never heard', -50);
    final order = {early: 0, late: 1};

    final rows = [late, unheard, early]
      ..sort((a, b) => scannerCompareFirstHeard(a, b, order));
    expect(rows.map((d) => d.name), [
      'Heard first',
      'Heard second',
      'Never heard',
    ]);
  });

  testWidgets('each radio is one row with its signal reading', (tester) async {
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
        // Scan order: ZZ first, AA second. Sorting by id would swap them.
        bleScanTransportProvider.overrideWithValue(
          _ScanTransport([
            _radio('ZZ:00', 'Radio Zulu', -49),
            _radio('AA:00', 'Radio Alpha', -72),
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

    expect(find.text('Radio Zulu'), findsOneWidget);
    expect(
      find.text(_l10n.deviceSheetSignalStrengthValue('-49')),
      findsOneWidget,
    );
    expect(
      find.text(_l10n.deviceSheetSignalStrengthValue('-72')),
      findsOneWidget,
    );
    expect(find.text(_l10n.scannerDetailDeviceName), findsNothing);
    expect(find.text(_l10n.scannerDetailAddress), findsNothing);
    expect(
      tester.getTopLeft(find.text('Radio Zulu')).dy,
      lessThan(tester.getTopLeft(find.text('Radio Alpha')).dy),
    );

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 15));
  });
}
