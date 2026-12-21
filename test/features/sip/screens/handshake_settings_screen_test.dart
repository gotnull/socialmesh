// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

// Handshake settings: each setting is one row a screen reader hears as a
// single switch with its title, the whole row toggles it, and the screen
// lays out at the largest text size on a 375pt phone.

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:socialmesh/features/sip/screens/handshake_settings_screen.dart';
import 'package:socialmesh/l10n/app_localizations.dart';
import 'package:socialmesh/providers/accessibility_providers.dart';
import 'package:socialmesh/providers/sip_providers.dart';

import '../widgets/handshake_test_harness.dart';

class _DiscoverableStub extends MeshPrivacyDiscoverableNotifier {
  @override
  bool build() => true;
  @override
  Future<void> setEnabled(bool value) async => state = value;
}

class _ProfileSharingStub extends MeshPrivacyProfileSharingNotifier {
  @override
  bool build() => false;
  @override
  Future<void> setEnabled(bool value) async => state = value;
}

class _RequestsStub extends MeshPrivacyDmAvailableNotifier {
  @override
  bool build() => true;
  @override
  Future<void> setEnabled(bool value) async => state = value;
}

Future<ProviderContainer> _pump(
  WidgetTester tester, {
  double width = 1200,
  TextScaler textScaler = TextScaler.noScaling,
}) async {
  usePhoneSurface(tester, width: width);
  final container = ProviderContainer(
    overrides: [
      useSystemTextScaleProvider.overrideWith((_) => false),
      meshPrivacyDiscoverableProvider.overrideWith(_DiscoverableStub.new),
      meshPrivacyProfileSharingProvider.overrideWith(_ProfileSharingStub.new),
      meshPrivacyDmAvailableProvider.overrideWith(_RequestsStub.new),
      // Discovery is off, as with Handshake turned off.
      sipDiscoveryProvider.overrideWith((_) => null),
    ],
  );
  addTearDown(container.dispose);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: textScaler),
          child: child!,
        ),
        home: const HandshakeSettingsScreen(),
      ),
    ),
  );
  await tester.pump();
  return container;
}

void main() {
  testWidgets('tapping anywhere on a setting row toggles it', (tester) async {
    final container = await _pump(tester);
    expect(container.read(meshPrivacyProfileSharingProvider), isFalse);
    await tester.tap(find.text('Share your profile'));
    await tester.pump();
    expect(container.read(meshPrivacyProfileSharingProvider), isTrue);
  });

  testWidgets('a screen reader hears each setting as one switch with its '
      'title and state', (tester) async {
    final handle = tester.ensureSemantics();
    await _pump(tester);
    final node = tester.getSemantics(
      find.bySemanticsLabel(RegExp('^Handshake requests')),
    );
    expect(node.label, startsWith('Handshake requests'));
    expect(node.label, contains('Send and receive requests'));
    expect(
      node,
      containsSemantics(
        hasToggledState: true,
        isToggled: true,
        hasTapAction: true,
      ),
    );
    handle.dispose();
  });

  testWidgets('Clear people nearby reports a failure, not success, when '
      'there is nothing it could clear', (tester) async {
    await _pump(tester, width: 375);
    await tester.scrollUntilVisible(
      find.text('Clear people nearby'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('Clear people nearby'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Clear').last);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Unable to clear people nearby'), findsOneWidget);
    expect(find.text('People nearby cleared'), findsNothing);
  });

  testWidgets('lays out at the largest text size on a 375pt phone', (
    tester,
  ) async {
    await _pump(tester, width: 375, textScaler: largestTextScaler);
    expect(tester.takeException(), isNull);
    await tester.scrollUntilVisible(
      find.text('Clear people nearby'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(tester.takeException(), isNull);
  });
}
