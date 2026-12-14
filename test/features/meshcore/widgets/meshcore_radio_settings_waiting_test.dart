// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

// The radio settings sheet never shows or applies placeholder defaults: until
// the radio reports its settings it waits with Apply off, and it fills in
// from SELF_INFO that arrives after it opened.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:socialmesh/core/widgets/primary_gradient_button.dart';
import 'package:socialmesh/features/meshcore/widgets/meshcore_radio_settings_sheet.dart';
import 'package:socialmesh/l10n/app_localizations.dart';
import 'package:socialmesh/l10n/app_localizations_en.dart';
import 'package:socialmesh/providers/meshcore_providers.dart';
import 'package:socialmesh/services/meshcore/protocol/meshcore_messages.dart';

final _l10n = AppLocalizationsEn();

final _live = MeshCoreSelfInfo(
  advType: 1,
  txPowerDbm: 20,
  maxLoraTxPower: 22,
  pubKey: Uint8List.fromList(List.generate(32, (i) => 0x40 + (i % 16))),
  freqKhz: 918000,
  bandwidthHz: 250000,
  spreadingFactor: 10,
  codingRate: 5,
  nodeName: 'Bench',
  rawPayload: Uint8List(0),
);

class _SelfInfo extends MeshCoreSelfInfoNotifier {
  @override
  MeshCoreSelfInfoState build() => const MeshCoreSelfInfoState.initial();

  void arrive(MeshCoreSelfInfo info) =>
      state = MeshCoreSelfInfoState.loaded(info);
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  testWidgets('waits for the radio, then fills in from SELF_INFO', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1080, 4000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    final container = ProviderContainer(
      overrides: [meshCoreSelfInfoProvider.overrideWith(_SelfInfo.new)],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          theme: ThemeData.dark(),
          home: Builder(
            builder: (ctx) => Material(
              child: Center(
                child: TextButton(
                  onPressed: () => showMeshCoreRadioSettingsSheet(
                    context: ctx,
                    currentSelfInfo: null,
                  ),
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    PrimaryGradientButton apply() => tester.widget<PrimaryGradientButton>(
      find.widgetWithText(
        PrimaryGradientButton,
        _l10n.meshcoreRadioSettingsApply,
      ),
    );
    expect(
      find.text(_l10n.meshcoreRadioSettingsWaitingForRadio),
      findsOneWidget,
    );
    // No placeholder values on show, and nothing to apply.
    expect(find.text(_l10n.meshcoreRadioSettingsFrequencyLabel), findsNothing);
    expect(apply().onPressed, isNull);

    (container.read(meshCoreSelfInfoProvider.notifier) as _SelfInfo).arrive(
      _live,
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.text(_l10n.meshcoreRadioSettingsWaitingForRadio), findsNothing);
    expect(find.text('918.000'), findsOneWidget);
    expect(find.text('20'), findsOneWidget);
    expect(apply().onPressed, isNotNull);
  });

  testWidgets('the region label follows a typed frequency', (tester) async {
    tester.view.physicalSize = const Size(1080, 4000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    final australia = MeshCoreSelfInfo(
      advType: 1,
      txPowerDbm: 20,
      maxLoraTxPower: 22,
      pubKey: Uint8List.fromList(List.generate(32, (i) => i)),
      freqKhz: 915800,
      bandwidthHz: 250000,
      spreadingFactor: 10,
      codingRate: 5,
      nodeName: 'Bench',
      rawPayload: Uint8List(0),
    );
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          theme: ThemeData.dark(),
          home: Builder(
            builder: (ctx) => Material(
              child: Center(
                child: TextButton(
                  onPressed: () => showMeshCoreRadioSettingsSheet(
                    context: ctx,
                    currentSelfInfo: australia,
                  ),
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text(_l10n.meshcoreRadioSettingsRegionCustom), findsNothing);

    await tester.enterText(
      find.widgetWithText(TextFormField, '915.800'),
      '918.000',
    );
    await tester.pump();
    expect(find.text(_l10n.meshcoreRadioSettingsRegionCustom), findsOneWidget);
  });

  testWidgets('the region label follows a changed chip', (tester) async {
    tester.view.physicalSize = const Size(1080, 4000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    final australia = MeshCoreSelfInfo(
      advType: 1,
      txPowerDbm: 20,
      maxLoraTxPower: 22,
      pubKey: Uint8List.fromList(List.generate(32, (i) => i)),
      freqKhz: 915800,
      bandwidthHz: 250000,
      spreadingFactor: 10,
      codingRate: 5,
      nodeName: 'Bench',
      rawPayload: Uint8List(0),
    );
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          theme: ThemeData.dark(),
          home: Builder(
            builder: (ctx) => Material(
              child: Center(
                child: TextButton(
                  onPressed: () => showMeshCoreRadioSettingsSheet(
                    context: ctx,
                    currentSelfInfo: australia,
                  ),
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text(_l10n.meshcoreRegionPresetAuDefault), findsOneWidget);

    // Coding rate 4/8 matches no preset at 915.8 MHz, SF10.
    await tester.tap(find.text('4/8'));
    await tester.pump();
    expect(find.text(_l10n.meshcoreRadioSettingsRegionCustom), findsOneWidget);
    expect(find.text(_l10n.meshcoreRegionPresetAuDefault), findsNothing);
  });
}
