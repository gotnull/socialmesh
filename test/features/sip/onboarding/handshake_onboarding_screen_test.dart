// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

// The Handshake introduction: two or three steps, notifications only when
// not yet allowed (read from the system setting on iOS and Android), the
// seen flag written on any exit including system back, the product name
// leading a centred brand step, no encryption wording in any locale, and
// every step laid out at the largest text size on a 375pt phone.

import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:socialmesh/core/theme.dart';
import 'package:socialmesh/features/sip/onboarding/handshake_onboarding_permission.dart';
import 'package:socialmesh/features/sip/onboarding/handshake_onboarding_screen.dart';
import 'package:socialmesh/l10n/app_localizations.dart';
import 'package:socialmesh/providers/accessibility_providers.dart';
import 'package:socialmesh/providers/app_providers.dart';
import 'package:socialmesh/providers/sip_providers.dart';
import 'package:socialmesh/services/storage/storage_service.dart';

import '../widgets/handshake_test_harness.dart';
import 'onboarding_test_support.dart';

/// A host screen with a button that opens the introduction the way the
/// Handshake screen does. Without [permission] the real permission read
/// runs against the platform plugin.
Future<void> pumpHost(
  WidgetTester tester, {
  required SettingsService settings,
  FakeNotificationPermission? permission,
  TextScaler textScaler = TextScaler.noScaling,
  ThemeData? theme,
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        settingsServiceProvider.overrideWith((_) async => settings),
        if (permission != null)
          handshakeNotificationPermissionProvider.overrideWithValue(permission),
        useSystemTextScaleProvider.overrideWith((_) => false),
      ],
      child: MaterialApp(
        theme: theme,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: textScaler, disableAnimations: true),
          child: child!,
        ),
        home: Consumer(
          builder: (context, ref, _) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () => HandshakeOnboardingScreen.open(context, ref),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
}

void main() {
  group('shouldOfferHandshakeOnboarding', () {
    test('offers it on a first visit with nothing pending', () {
      expect(
        shouldOfferHandshakeOnboarding(
          seen: false,
          requestPending: false,
          openedFromRequest: false,
        ),
        isTrue,
      );
    });

    test('waits while an incoming request is pending', () {
      expect(
        shouldOfferHandshakeOnboarding(
          seen: false,
          requestPending: true,
          openedFromRequest: false,
        ),
        isFalse,
      );
    });

    test('waits when opened from a request notification', () {
      expect(
        shouldOfferHandshakeOnboarding(
          seen: false,
          requestPending: false,
          openedFromRequest: true,
        ),
        isFalse,
      );
    });

    test('never repeats once seen', () {
      expect(
        shouldOfferHandshakeOnboarding(
          seen: true,
          requestPending: false,
          openedFromRequest: false,
        ),
        isFalse,
      );
    });
  });

  group('steps', () {
    testWidgets('notifications already allowed: two steps, ends with Done', (
      tester,
    ) async {
      usePhoneSurface(tester);
      final settings = await freshSettings();
      final permission = FakeNotificationPermission(granted: true);
      await pumpHost(tester, settings: settings, permission: permission);

      expect(find.text('Step 1 of 2'), findsOneWidget);
      expect(find.text('Beyond the channel.'), findsOneWidget);
      expect(find.text('EXCLUSIVE TO SOCIALMESH'), findsOneWidget);
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();

      expect(find.text('Step 2 of 2'), findsOneWidget);
      expect(find.text('How it works'), findsOneWidget);
      expect(find.text('Allow notifications'), findsNothing);
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();

      expect(find.text('open'), findsOneWidget);
      expect(settings.handshakeOnboardingSeen, isTrue);
      expect(permission.requests, 0);
    });

    testWidgets('notifications not allowed: third step asks once', (
      tester,
    ) async {
      usePhoneSurface(tester);
      final settings = await freshSettings();
      final permission = FakeNotificationPermission(granted: false);
      await pumpHost(tester, settings: settings, permission: permission);

      expect(find.text('Step 1 of 3'), findsOneWidget);
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();

      expect(find.text('Step 3 of 3'), findsOneWidget);
      expect(find.text('Not now'), findsOneWidget);
      await tester.tap(find.text('Allow notifications'));
      await tester.pumpAndSettle();

      expect(permission.requests, 1);
      expect(find.text('open'), findsOneWidget);
      expect(settings.handshakeOnboardingSeen, isTrue);
    });

    testWidgets('system back on the first step counts as seen', (tester) async {
      usePhoneSurface(tester);
      final settings = await freshSettings();
      await pumpHost(
        tester,
        settings: settings,
        permission: FakeNotificationPermission(granted: true),
      );
      expect(find.text('Step 1 of 2'), findsOneWidget);

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();

      expect(find.text('open'), findsOneWidget);
      expect(settings.handshakeOnboardingSeen, isTrue);
    });

    group('a request arriving', () {
      final pendingNow = NotifierProvider<_Pending, List<int>>(_Pending.new);

      Future<ProviderContainer> openFirstVisit(
        WidgetTester tester,
        SettingsService settings, {
        bool firstVisit = true,
        List<int> pendingAtOpen = const [],
      }) async {
        usePhoneSurface(tester);
        final container = ProviderContainer(
          overrides: [
            settingsServiceProvider.overrideWith((_) async => settings),
            handshakeNotificationPermissionProvider.overrideWithValue(
              FakeNotificationPermission(granted: true),
            ),
            useSystemTextScaleProvider.overrideWith((_) => false),
            sipPendingHandshakeProvider.overrideWith(
              (ref) => ref.watch(pendingNow),
            ),
          ],
        );
        addTearDown(container.dispose);
        container.read(pendingNow.notifier).set(pendingAtOpen);
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(disableAnimations: true),
                child: child!,
              ),
              home: Consumer(
                builder: (context, ref, _) => Scaffold(
                  body: Center(
                    child: TextButton(
                      onPressed: () => HandshakeOnboardingScreen.open(
                        context,
                        ref,
                        firstVisit: firstVisit,
                      ),
                      child: const Text('open'),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('open'));
        await tester.pumpAndSettle();
        return container;
      }

      testWidgets('closes the first-visit introduction without counting it '
          'as seen', (tester) async {
        final settings = await freshSettings();
        final container = await openFirstVisit(tester, settings);
        expect(find.text('Step 1 of 2'), findsOneWidget);
        container.read(pendingNow.notifier).set(const [0xA1]);
        await tester.pumpAndSettle();
        expect(find.text('open'), findsOneWidget);
        expect(settings.handshakeOnboardingSeen, isFalse);
      });

      testWidgets('one already waiting when the introduction would open keeps '
          'it closed', (tester) async {
        final settings = await freshSettings();
        await openFirstVisit(tester, settings, pendingAtOpen: const [0xA1]);
        expect(find.text('Step 1 of 2'), findsNothing);
        expect(settings.handshakeOnboardingSeen, isFalse);
      });

      testWidgets('does not close the introduction the user opened from the '
          'menu', (tester) async {
        final settings = await freshSettings();
        final container = await openFirstVisit(
          tester,
          settings,
          firstVisit: false,
        );
        container.read(pendingNow.notifier).set(const [0xA1]);
        await tester.pumpAndSettle();
        expect(find.text('Step 1 of 2'), findsOneWidget);
      });
    });

    testWidgets('step headings are live-region headers; actions are buttons', (
      tester,
    ) async {
      usePhoneSurface(tester);
      final handle = tester.ensureSemantics();
      final settings = await freshSettings();
      await pumpHost(
        tester,
        settings: settings,
        permission: FakeNotificationPermission(granted: false),
      );

      expect(
        tester.getSemantics(find.text('Handshake')),
        containsSemantics(isHeader: true, isLiveRegion: true),
      );
      expect(
        tester.getSemantics(find.text('Continue')),
        containsSemantics(isButton: true, isEnabled: true),
      );
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
      expect(
        tester.getSemantics(find.text('How it works')),
        containsSemantics(isHeader: true, isLiveRegion: true),
      );
      handle.dispose();
    });
  });

  group('notification state from the system', () {
    const pluginChannel = MethodChannel(
      'dexterous.com/flutter/local_notifications',
    );

    void systemSays({required TargetPlatform platform, required bool on}) {
      debugDefaultTargetPlatformOverride = platform;
      FlutterLocalNotificationsPlatform.instance =
          platform == TargetPlatform.iOS
          ? IOSFlutterLocalNotificationsPlugin()
          : AndroidFlutterLocalNotificationsPlugin();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(pluginChannel, (call) async {
            return switch (call.method) {
              'checkPermissions' => {'isEnabled': on},
              'areNotificationsEnabled' => on,
              _ => null,
            };
          });
      addTearDown(() {
        debugDefaultTargetPlatformOverride = null;
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(pluginChannel, null);
      });
    }

    for (final platform in [TargetPlatform.iOS, TargetPlatform.android]) {
      testWidgets('${platform.name}: allowed, so two steps, also on replay', (
        tester,
      ) async {
        usePhoneSurface(tester);
        systemSays(platform: platform, on: true);
        final settings = await freshSettings();
        await settings.setHandshakeOnboardingSeen(true);
        await pumpHost(tester, settings: settings);
        expect(find.text('Step 1 of 2'), findsOneWidget);
        await tester.tap(find.text('Continue'));
        await tester.pumpAndSettle();
        expect(find.text('Step 2 of 2'), findsOneWidget);
        expect(find.text('Done'), findsOneWidget);
        // Restore before the next frame so the theme reads the host
        // platform again.
        debugDefaultTargetPlatformOverride = null;
      });

      testWidgets('${platform.name}: not allowed, so three steps', (
        tester,
      ) async {
        usePhoneSurface(tester);
        systemSays(platform: platform, on: false);
        final settings = await freshSettings();
        await pumpHost(tester, settings: settings);
        expect(find.text('Step 1 of 3'), findsOneWidget);
        debugDefaultTargetPlatformOverride = null;
      });
    }
  });

  group('brand step', () {
    testWidgets('the product name is the largest text on the step', (
      tester,
    ) async {
      usePhoneSurface(tester);
      final settings = await freshSettings();
      await pumpHost(
        tester,
        settings: settings,
        permission: FakeNotificationPermission(granted: true),
        theme: AppTheme.darkTheme(AccentColors.magenta),
      );
      double sizeOf(String text) => tester
          .widget<RichText>(
            find.descendant(
              of: find.text(text),
              matching: find.byType(RichText),
            ),
          )
          .text
          .style!
          .fontSize!;
      final name = sizeOf('Handshake');
      for (final other in [
        'EXCLUSIVE TO SOCIALMESH',
        'Beyond the channel.',
        'Chat. Sketch. Play. Send Morse and tunes.',
        'No internet required. Compatible SocialMesh peers and radio '
            'settings required.',
      ]) {
        expect(name, greaterThan(sizeOf(other)), reason: other);
      }
    });

    testWidgets('the content block sits in the middle of the space', (
      tester,
    ) async {
      usePhoneSurface(tester);
      tester.view.physicalSize = const Size(375, 812);
      final settings = await freshSettings();
      await pumpHost(
        tester,
        settings: settings,
        permission: FakeNotificationPermission(granted: true),
        theme: AppTheme.darkTheme(AccentColors.magenta),
      );
      final top = tester.getTopLeft(find.text('Handshake')).dy;
      final bottom = tester
          .getBottomLeft(
            find.text(
              'No internet required. Compatible SocialMesh peers and radio '
              'settings required.',
            ),
          )
          .dy;
      final viewport = tester.getRect(find.byType(SingleChildScrollView));
      final above = top - viewport.top;
      final below = viewport.bottom - bottom;
      expect(above, greaterThan(AppTheme.spacing24));
      expect((above - below).abs(), lessThan(1));
    });
  });

  group('largest text size on a 375pt phone', () {
    testWidgets('every step lays out without overflow', (tester) async {
      usePhoneSurface(tester);
      final settings = await freshSettings();
      await pumpHost(
        tester,
        settings: settings,
        permission: FakeNotificationPermission(granted: false),
        textScaler: largestTextScaler,
      );
      expect(tester.takeException(), isNull);

      for (var step = 0; step < 2; step++) {
        await tester.ensureVisible(find.text('Continue'));
        await tester.tap(find.text('Continue'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }
      expect(find.text('Allow notifications'), findsOneWidget);
      expect(find.text('Not now'), findsOneWidget);
      expect(
        tester
            .getSize(
              find.ancestor(
                of: find.text('Not now'),
                matching: find.byType(TextButton),
              ),
            )
            .height,
        greaterThanOrEqualTo(kMinInteractiveDimension),
      );
    });
  });

  group('copy', () {
    test('no onboarding string in any locale claims encryption', () {
      const banned = [
        'encrypt',
        'verschl',
        'cifr',
        'chiffr',
        'critt',
        'cript',
        'шифр',
      ];
      for (final locale in ['en', 'de', 'es', 'fr', 'it', 'pt', 'ru', 'uk']) {
        final arb = jsonDecode(
          File('lib/l10n/app_$locale.arb').readAsStringSync(),
        ) as Map<String, dynamic>;
        final values = arb.entries
            .where(
              (e) =>
                  e.key.startsWith('handshakeOnboarding') && e.value is String,
            )
            .map((e) => (e.value as String).toLowerCase())
            .toList();
        expect(values, isNotEmpty, reason: locale);
        for (final value in values) {
          for (final word in banned) {
            expect(value.contains(word), isFalse, reason: '$locale: $value');
          }
        }
      }
    });

    test('the brand step carries the approved English copy verbatim', () {
      final arb = jsonDecode(
        File('lib/l10n/app_en.arb').readAsStringSync(),
      ) as Map<String, dynamic>;
      expect(arb['handshakeOnboardingBrandName'], 'Handshake');
      expect(
        (arb['handshakeOnboardingBrandExclusive'] as String).toUpperCase(),
        'EXCLUSIVE TO SOCIALMESH',
      );
      expect(arb['handshakeOnboardingBrandTagline'], 'Beyond the channel.');
      expect(
        arb['handshakeOnboardingBrandFeatures'],
        'Chat. Sketch. Play. Send Morse and tunes.',
      );
      expect(
        arb['handshakeOnboardingBrandRequirements'],
        'No internet required. Compatible SocialMesh peers and radio '
        'settings required.',
      );
    });
  });
}

/// Incoming requests waiting for an answer, set by the test.
class _Pending extends Notifier<List<int>> {
  @override
  List<int> build() => const [];

  void set(List<int> pending) => state = pending;
}
