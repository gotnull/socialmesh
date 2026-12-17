// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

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
import 'package:socialmesh/providers/connection_providers.dart';
import 'package:socialmesh/providers/mdns_providers.dart';

class _ConnectedDevice extends DeviceConnectionNotifier {
  @override
  DeviceConnectionState2 build() =>
      const DeviceConnectionState2(state: DevicePairingState.connected);
}

class _NoMdnsDiscovery extends MdnsDiscoveryNotifier {
  @override
  Future<void> startScan() => Future<void>.value();
}

void main() {
  testWidgets('Devices shows and removes an attached USB serial row', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final devices = StreamController<List<DeviceInfo>>();
    addTearDown(devices.close);
    final container = ProviderContainer.test(
      overrides: [
        platformCapabilitiesProvider.overrideWithValue(
          PlatformCapabilities.forTesting(
            platformFamily: PlatformFamily.mobile,
            supportsBle: false,
            supportsTcp: false,
            supportsMqtt: false,
            supportsSerial: true,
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
        usbDevicesProvider.overrideWith((ref) => devices.stream),
        deviceConnectionProvider.overrideWith(_ConnectedDevice.new),
        mdnsDiscoveryProvider.overrideWith(_NoMdnsDiscovery.new),
        appVersionProvider.overrideWith((ref) async => '1.89.0'),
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

    const radioName = 'USB JTAG/serial debug unit';
    expect(find.text(radioName), findsNothing);

    devices.add([
      DeviceInfo(id: '12346:4097:4', name: radioName, type: TransportType.usb),
    ]);
    await tester.pump();
    await tester.pump();
    expect(find.text(radioName), findsOneWidget);
    expect(find.byIcon(Icons.usb), findsOneWidget);
    expect(find.text('Unknown Protocol'), findsNothing);

    devices.add([]);
    await tester.pump();
    await tester.pump();
    expect(find.text(radioName), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
