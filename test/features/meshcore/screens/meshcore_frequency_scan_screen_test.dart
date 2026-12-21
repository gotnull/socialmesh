// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

import 'dart:ui' show SemanticsAction;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:socialmesh/core/meshcore_constants.dart';
import 'package:socialmesh/core/widgets/primary_gradient_button.dart';
import 'package:socialmesh/features/meshcore/providers/meshcore_frequency_scan_provider.dart';
import 'package:socialmesh/features/meshcore/screens/meshcore_frequency_scan_screen.dart';
import 'package:socialmesh/l10n/app_localizations.dart';
import 'package:socialmesh/l10n/app_localizations_en.dart';
import 'package:socialmesh/providers/meshcore_providers.dart';
import 'package:socialmesh/services/meshcore/meshcore_frequency_scan_service.dart';
import 'package:socialmesh/services/meshcore/protocol/meshcore_messages.dart';

final _l10n = AppLocalizationsEn();

MeshCoreRegionPreset _preset(String id) =>
    kMeshCoreRegionPresets.firstWhere((p) => p.id == id);

class _Scan extends MeshCoreFrequencyScanNotifier {
  List<MeshCoreRegionPreset>? startedPresets;
  Duration? startedListenTime;
  int retries = 0;
  int stops = 0;

  @override
  MeshCoreFrequencyScanState build() => const MeshCoreFrequencyScanState.idle();

  @override
  bool start({
    required List<MeshCoreRegionPreset> presets,
    required Duration listenTime,
  }) {
    startedPresets = presets;
    startedListenTime = listenTime;
    return true;
  }

  @override
  void stop() => stops++;

  @override
  Future<void> retryRestore() async => retries++;

  void show(MeshCoreScanPhase phase, List<MeshCoreScanStep> steps) {
    state = MeshCoreFrequencyScanState(phase: phase, steps: steps);
  }
}

class _SelfInfo extends MeshCoreSelfInfoNotifier {
  @override
  MeshCoreSelfInfoState build() => MeshCoreSelfInfoState.loaded(
    MeshCoreSelfInfo(
      advType: 1,
      txPowerDbm: 20,
      maxLoraTxPower: 22,
      pubKey: Uint8List.fromList(List.generate(32, (i) => 0x40 + (i % 16))),
      freqKhz: 915800,
      bandwidthHz: 250000,
      spreadingFactor: 10,
      codingRate: 5,
      nodeName: 'Bench',
      rawPayload: Uint8List(0),
    ),
  );
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  Future<_Scan> pumpScreen(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1080, 5000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    final container = ProviderContainer(
      overrides: [
        meshCoreFrequencyScanProvider.overrideWith(_Scan.new),
        meshCoreSelfInfoProvider.overrideWith(_SelfInfo.new),
        meshCoreSessionProvider.overrideWithValue(null),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          theme: ThemeData.dark(),
          home: const MeshCoreFrequencyScanScreen(),
        ),
      ),
    );
    await tester.pump();
    return container.read(meshCoreFrequencyScanProvider.notifier) as _Scan;
  }

  testWidgets('lists every preset selected and estimates the total', (
    tester,
  ) async {
    await pumpScreen(tester);

    expect(find.text(_l10n.meshcoreFrequencyScanNotice), findsOneWidget);
    // EU/UK (Narrow) and Switzerland share one setting and one row.
    expect(
      find.byType(Checkbox),
      findsNWidgets(kMeshCoreRegionPresets.length - 1),
    );
    // 18 settings at the default two minutes each, plus the five seconds
    // the radio is given to resume receiving after each retune.
    expect(
      find.text(_l10n.meshcoreFrequencyScanEstimatedTotal(38)),
      findsOneWidget,
    );

    await tester.tap(find.text(_preset('cz').label));
    await tester.pump();
    expect(
      find.text(_l10n.meshcoreFrequencyScanEstimatedTotal(36)),
      findsOneWidget,
    );

    await tester.tap(find.text(_l10n.meshcoreRadioStatsDurationSeconds(30)));
    await tester.pump();
    expect(
      find.text(_l10n.meshcoreFrequencyScanEstimatedTotal(10)),
      findsOneWidget,
    );
  });

  testWidgets('presets that share a setting are one row, selected together', (
    tester,
  ) async {
    final scan = await pumpScreen(tester);
    final shared = '${_preset('eu_uk_narrow').label}, ${_preset('ch').label}';

    expect(find.text(shared), findsOneWidget);
    expect(find.text(_preset('ch').label), findsNothing);

    await tester.tap(find.text(shared));
    await tester.pump();
    await tester.tap(find.text(_l10n.meshcoreFrequencyScanStart));
    await tester.pump();

    expect(
      scan.startedPresets!.map((p) => p.id),
      kMeshCoreRegionPresets
          .map((p) => p.id)
          .where((id) => id != 'eu_uk_narrow' && id != 'ch'),
    );
  });

  testWidgets('start passes the selected presets and listening time', (
    tester,
  ) async {
    final scan = await pumpScreen(tester);

    await tester.tap(find.text(_preset('cz').label));
    await tester.tap(find.text(_l10n.meshcoreFrequencyScanMinutes(5)));
    await tester.pump();
    await tester.tap(find.text(_l10n.meshcoreFrequencyScanStart));
    await tester.pump();

    expect(scan.startedListenTime, const Duration(minutes: 5));
    expect(
      scan.startedPresets!.map((p) => p.id),
      kMeshCoreRegionPresets.map((p) => p.id).where((id) => id != 'cz'),
    );
  });

  testWidgets('start is off with no preset selected', (tester) async {
    await pumpScreen(tester);

    final boxes = find.byType(Checkbox);
    for (var i = 0; i < boxes.evaluate().length; i++) {
      await tester.tap(boxes.at(i));
    }
    await tester.pump();

    final start = tester.widget<PrimaryGradientButton>(
      find.widgetWithText(
        PrimaryGradientButton,
        _l10n.meshcoreFrequencyScanStart,
      ),
    );
    expect(start.enabled, isFalse);
  });

  testWidgets('a running scan shows its position and the live count', (
    tester,
  ) async {
    final scan = await pumpScreen(tester);
    scan.show(MeshCoreScanPhase.scanning, [
      MeshCoreScanStep(
        presets: [_preset('cz')],
        status: MeshCoreScanStepStatus.done,
        packets: 4,
      ),
      MeshCoreScanStep(
        presets: [_preset('eu_uk_narrow'), _preset('ch')],
        status: MeshCoreScanStepStatus.listening,
        packets: 1,
      ),
      MeshCoreScanStep(presets: [_preset('vn')]),
    ]);
    await tester.pump();

    expect(
      find.text(_l10n.meshcoreFrequencyScanProgress(2, 3)),
      findsOneWidget,
    );
    expect(find.text(_l10n.meshcoreFrequencyScanListening), findsOneWidget);
    expect(find.text(_l10n.meshcoreFrequencyScanPackets(4)), findsOneWidget);
    expect(find.text(_l10n.meshcoreFrequencyScanPackets(1)), findsOneWidget);
    expect(find.text(_preset('vn').label), findsOneWidget);
    expect(
      find.text('${_preset('eu_uk_narrow').label}, ${_preset('ch').label}'),
      findsOneWidget,
    );
    // Only the preset being listened to carries the progress bar.
    expect(find.byType(LinearProgressIndicator), findsOneWidget);

    await tester.tap(find.text(_l10n.meshcoreFrequencyScanStop));
    expect(scan.stops, 1);
  });

  testWidgets('an ended scan lists scanned presets, busiest first', (
    tester,
  ) async {
    final scan = await pumpScreen(tester);
    scan.show(MeshCoreScanPhase.stopped, [
      MeshCoreScanStep(
        presets: [_preset('cz')],
        status: MeshCoreScanStepStatus.done,
      ),
      MeshCoreScanStep(
        presets: [_preset('ch')],
        status: MeshCoreScanStepStatus.done,
        packets: 7,
      ),
      MeshCoreScanStep(presets: [_preset('vn')]),
    ]);
    await tester.pump();

    // The preset the scan never reached shows no result at all.
    expect(find.text(_preset('vn').label), findsNothing);
    expect(find.text(_l10n.meshcoreFrequencyScanPackets(0)), findsOneWidget);
    expect(
      tester.getTopLeft(find.text(_preset('ch').label)).dy,
      lessThan(tester.getTopLeft(find.text(_preset('cz').label)).dy),
    );
    expect(find.text(_l10n.meshcoreFrequencyScanNew), findsOneWidget);

    // Each row is its own accessibility element, so the one with traffic
    // can be reached and activated on its own.
    final semantics = tester.ensureSemantics();
    final busy = tester.getSemantics(find.text(_preset('ch').label));
    final quiet = tester.getSemantics(find.text(_preset('cz').label));
    expect(busy.id, isNot(quiet.id));
    expect(busy.getSemanticsData().hasAction(SemanticsAction.tap), isTrue);
    expect(quiet.getSemanticsData().hasAction(SemanticsAction.tap), isFalse);
    semantics.dispose();
  });

  testWidgets('a preset with traffic opens Radio Settings on its values', (
    tester,
  ) async {
    final scan = await pumpScreen(tester);
    scan.show(MeshCoreScanPhase.completed, [
      MeshCoreScanStep(
        presets: [_preset('cz')],
        status: MeshCoreScanStepStatus.done,
        packets: 3,
      ),
    ]);
    await tester.pump();

    await tester.tap(find.text(_preset('cz').label));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text(_l10n.meshcoreRadioSettingsTitle), findsOneWidget);
    expect(find.text('869.432'), findsOneWidget);
  });

  testWidgets('an unconfirmed restore offers a retry', (tester) async {
    final scan = await pumpScreen(tester);
    scan.show(MeshCoreScanPhase.restoreFailed, const []);
    await tester.pump();

    expect(
      find.text(_l10n.meshcoreFrequencyScanRestoreUnconfirmed),
      findsOneWidget,
    );
    await tester.tap(find.text(_l10n.commonRetry));
    expect(scan.retries, 1);
  });

  testWidgets('a radio without packet counts is reported', (tester) async {
    final scan = await pumpScreen(tester);
    scan.show(MeshCoreScanPhase.failed, const []);
    await tester.pump();

    expect(
      find.text(_l10n.meshcoreFrequencyScanCountsUnavailable),
      findsOneWidget,
    );
  });
}
