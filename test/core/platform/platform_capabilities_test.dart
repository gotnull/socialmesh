// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:socialmesh/core/platform/platform_capabilities.dart';

void main() {
  group('PlatformCapabilities.detect', () {
    // The mobile bundles are regression pins: any drift here means
    // a multi-platform pass accidentally changed iOS/Android behaviour.
    // Treat failures here as critical.

    test('iOS bundle is the mobile baseline', () {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);

      final caps = PlatformCapabilities.detect();

      expect(caps.platformFamily, PlatformFamily.mobile);
      expect(caps.supportsBle, isTrue);
      expect(caps.supportsTcp, isTrue);
      expect(caps.supportsMqtt, isTrue);
      expect(
        caps.supportsSerial,
        isFalse,
        reason: 'iOS does not expose USB serial',
      );
      expect(caps.supportsNotifications, isTrue);
      expect(caps.supportsBackgroundLocation, isTrue);
      expect(
        caps.supportsForegroundService,
        isFalse,
        reason: 'the foreground service is Android only',
      );
      expect(caps.supportsFileExport, isTrue);
      expect(caps.supportsSecureStorage, isTrue);
      expect(caps.supportsLocalDatabase, isTrue);
      expect(caps.supportsWebBridge, isFalse);
      expect(caps.supportsBackupExclusion, isTrue);
      expect(caps.supportsAppleWatchAndCarPlay, isTrue);
    });

    test('Android bundle adds USB serial to the mobile baseline', () {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);

      final caps = PlatformCapabilities.detect();

      expect(caps.platformFamily, PlatformFamily.mobile);
      expect(caps.supportsBle, isTrue);
      expect(caps.supportsTcp, isTrue);
      expect(caps.supportsMqtt, isTrue);
      expect(caps.supportsSerial, isTrue, reason: 'Android exposes USB serial');
      expect(caps.supportsNotifications, isTrue);
      expect(caps.supportsBackgroundLocation, isTrue);
      expect(caps.supportsForegroundService, isTrue);
      expect(caps.supportsFileExport, isTrue);
      expect(caps.supportsSecureStorage, isTrue);
      expect(caps.supportsLocalDatabase, isTrue);
      expect(caps.supportsWebBridge, isFalse);
      expect(
        caps.supportsBackupExclusion,
        isFalse,
        reason: 'app backup is off in the Android manifest',
      );
      expect(
        caps.supportsAppleWatchAndCarPlay,
        isFalse,
        reason: 'Apple Watch and CarPlay pair only with an iPhone',
      );
    });

    test(
      'macOS bundle is the desktop baseline (TCP + MQTT, no BLE/serial)',
      () {
        debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);

        final caps = PlatformCapabilities.detect();

        expect(caps.platformFamily, PlatformFamily.desktop);
        expect(caps.supportsBle, isFalse);
        expect(caps.supportsTcp, isTrue);
        expect(caps.supportsMqtt, isTrue);
        expect(
          caps.supportsSerial,
          isFalse,
          reason: 'foundation pass defers desktop USB serial',
        );
        expect(
          caps.supportsNotifications,
          isFalse,
          reason: 'foundation pass defers desktop notification wiring',
        );
        expect(caps.supportsBackgroundLocation, isFalse);
        expect(caps.supportsForegroundService, isFalse);
        expect(caps.supportsFileExport, isTrue);
        expect(caps.supportsSecureStorage, isTrue);
        expect(caps.supportsLocalDatabase, isTrue);
        expect(caps.supportsWebBridge, isFalse);
        expect(caps.supportsAppleWatchAndCarPlay, isFalse);
      },
    );

    test('Windows bundle matches the desktop baseline', () {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);

      final caps = PlatformCapabilities.detect();

      expect(caps.platformFamily, PlatformFamily.desktop);
      expect(caps.supportsTcp, isTrue);
      expect(caps.supportsMqtt, isTrue);
      expect(caps.supportsBle, isFalse);
      expect(caps.supportsSerial, isFalse);
    });

    test('Linux bundle matches the desktop baseline', () {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);

      final caps = PlatformCapabilities.detect();

      expect(caps.platformFamily, PlatformFamily.desktop);
      expect(caps.supportsTcp, isTrue);
      expect(caps.supportsMqtt, isTrue);
      expect(caps.supportsBle, isFalse);
      expect(caps.supportsSerial, isFalse);
    });
  });

  group('PlatformCapabilities.forAppleDevice', () {
    PlatformCapabilities ios() {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      try {
        return PlatformCapabilities.detect();
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    }

    test('an iPhone keeps Apple Watch and CarPlay', () {
      final base = ios();
      final caps = base.forAppleDevice(model: 'iPhone', isiOSAppOnMac: false);
      expect(caps.supportsAppleWatchAndCarPlay, isTrue);
      expect(caps, base);
    });

    test('an iPad has neither Apple Watch nor CarPlay', () {
      final base = ios();
      final caps = base.forAppleDevice(model: 'iPad', isiOSAppOnMac: false);
      expect(caps.supportsAppleWatchAndCarPlay, isFalse);
      expect(
        caps,
        PlatformCapabilities.forTesting(
          platformFamily: base.platformFamily,
          supportsBle: base.supportsBle,
          supportsTcp: base.supportsTcp,
          supportsMqtt: base.supportsMqtt,
          supportsSerial: base.supportsSerial,
          supportsNotifications: base.supportsNotifications,
          supportsBackgroundLocation: base.supportsBackgroundLocation,
          supportsForegroundService: base.supportsForegroundService,
          supportsFileExport: base.supportsFileExport,
          supportsSecureStorage: base.supportsSecureStorage,
          supportsLocalDatabase: base.supportsLocalDatabase,
          supportsWebBridge: base.supportsWebBridge,
          supportsBackupExclusion: base.supportsBackupExclusion,
          supportsAppleWatchAndCarPlay: false,
        ),
        reason: 'only the Apple Watch and CarPlay capability changes',
      );
    });

    test('a Mac running the iOS app has neither', () {
      final caps = ios().forAppleDevice(model: 'iPhone', isiOSAppOnMac: true);
      expect(caps.supportsAppleWatchAndCarPlay, isFalse);
    });
  });

  group('PlatformCapabilities.forTesting', () {
    test('returns the exact bundle the test author specified', () {
      final caps = PlatformCapabilities.forTesting(
        platformFamily: PlatformFamily.web,
        supportsBle: false,
        supportsTcp: false,
        supportsMqtt: false,
        supportsSerial: false,
        supportsNotifications: false,
        supportsBackgroundLocation: false,
        supportsForegroundService: false,
        supportsFileExport: true,
        supportsSecureStorage: false,
        supportsLocalDatabase: false,
        supportsWebBridge: false,
        supportsBackupExclusion: false,
        supportsAppleWatchAndCarPlay: false,
      );

      expect(caps.platformFamily, PlatformFamily.web);
      expect(caps.supportsBle, isFalse);
      expect(caps.supportsTcp, isFalse);
      expect(caps.supportsFileExport, isTrue);
    });

    test('two bundles with identical fields are equal', () {
      final a = PlatformCapabilities.forTesting(
        platformFamily: PlatformFamily.desktop,
        supportsBle: false,
        supportsTcp: true,
        supportsMqtt: true,
        supportsSerial: false,
        supportsNotifications: false,
        supportsBackgroundLocation: false,
        supportsForegroundService: false,
        supportsFileExport: true,
        supportsSecureStorage: true,
        supportsLocalDatabase: true,
        supportsWebBridge: false,
        supportsBackupExclusion: false,
        supportsAppleWatchAndCarPlay: false,
      );
      final b = PlatformCapabilities.forTesting(
        platformFamily: PlatformFamily.desktop,
        supportsBle: false,
        supportsTcp: true,
        supportsMqtt: true,
        supportsSerial: false,
        supportsNotifications: false,
        supportsBackgroundLocation: false,
        supportsForegroundService: false,
        supportsFileExport: true,
        supportsSecureStorage: true,
        supportsLocalDatabase: true,
        supportsWebBridge: false,
        supportsBackupExclusion: false,
        supportsAppleWatchAndCarPlay: false,
      );

      expect(a, equals(b));
      expect(a.hashCode, b.hashCode);
    });
  });
}
