// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)
import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart' hide Viewport;
import 'package:flutter_test/flutter_test.dart';
import 'package:socialmesh/core/units/distance_format.dart';
import 'package:socialmesh/core/widgets/chart_legend_header.dart';
import 'package:socialmesh/features/telemetry/device_metrics_log_screen.dart';
import 'package:socialmesh/features/telemetry/environment_metrics_log_screen.dart';
import 'package:socialmesh/l10n/app_localizations.dart';
import 'package:socialmesh/models/mesh_models.dart';
import 'package:socialmesh/models/telemetry_log.dart';
import 'package:socialmesh/providers/app_providers.dart';
import 'package:socialmesh/providers/telemetry_providers.dart';

import '../../support/shell_fixture.dart';
import '../../support/viewports.dart';

// Telemetry logs on large windows (docs/research/adaptive-ui/README.md,
// K-C36): every metric gets its own chart, side by side, all over the same
// time range. Phones keep the single combined chart.

class _Nodes extends NodesNotifier {
  @override
  Map<int, MeshNode> build() => {};
}

final _l10n = lookupAppLocalizations(const Locale('en'));
final _start = DateTime(2026, 12, 10, 9);

DateTime _at(int hour) => _start.add(Duration(hours: hour));

// Pressure is missing from the first and last readings, so a chart fitted
// to its own readings would span less time than the others.
final _environment = [
  for (var h = 0; h < 4; h++)
    EnvironmentMetricsLog(
      nodeNum: 0x1234,
      timestamp: _at(h),
      temperature: 20.0 + h,
      humidity: 40.0 + h,
      barometricPressure: h == 0 || h == 3 ? null : 1010.0 + h,
    ),
];

final _device = [
  for (var h = 0; h < 4; h++)
    DeviceMetricsLog(
      nodeNum: 0x1234,
      timestamp: _at(h),
      batteryLevel: 90 - h,
      voltage: 4.1 - h * 0.05,
      channelUtilization: 10.0 + h,
      airUtilTx: 2.0 + h,
    ),
];

Future<void> _pump(WidgetTester tester, String viewport, Widget screen) async {
  allViewports.firstWhere((v) => v.name == viewport).applyTo(tester);
  await pumpStandaloneScreen(
    tester,
    screen,
    adaptiveLayout: true,
    overrides: [
      environmentMetricsLogsProvider.overrideWith((ref) async => _environment),
      deviceMetricsLogsProvider.overrideWith((ref) async => _device),
      nodesProvider.overrideWith(_Nodes.new),
      measurementUnitsProvider.overrideWithValue(MeasurementUnits.metric),
    ],
  );
  await tester.pump(const Duration(seconds: 1));
  expect(tester.takeException(), isNull);
}

// Chart names repeat the filter chip labels, so look only at chart names.
Finder _chartTitle(String label) => find.descendant(
  of: find.byType(ChartLegendItem),
  matching: find.text(label),
);

List<LineChart> _charts(WidgetTester tester) =>
    tester.widgetList<LineChart>(find.byType(LineChart)).toList();

List<Rect> _chartRects(WidgetTester tester) => [
  for (final element in find.byType(LineChart).evaluate())
    tester.getRect(find.byElementPredicate((e) => e == element)),
];

void main() {
  testWidgets('a large window gives each environment metric its own chart', (
    tester,
  ) async {
    await _pump(
      tester,
      'iPad Air 11 portrait',
      const EnvironmentMetricsLogScreen(),
    );

    expect(_charts(tester), hasLength(3));
    for (final label in [
      _l10n.telemetryEnvironmentLegendTemperature,
      _l10n.telemetryEnvironmentLegendHumidity,
      _l10n.telemetryEnvironmentLegendPressure,
    ]) {
      expect(_chartTitle(label), findsOneWidget);
    }

    // Two phone-width columns fit across 820 points.
    final rects = _chartRects(tester);
    expect(rects[1].top, rects[0].top);
    expect(rects[1].left, greaterThan(rects[0].right));
    expect(rects[2].top, greaterThan(rects[0].bottom));
    expect(rects[2].left, rects[0].left);
    await unmountShell(tester);
  });

  testWidgets('charts side by side span the same time range', (tester) async {
    await _pump(
      tester,
      'iPad Air 11 portrait',
      const EnvironmentMetricsLogScreen(),
    );

    final domains = {
      for (final chart in _charts(tester)) (chart.data.minX, chart.data.maxX),
    };
    expect(domains, hasLength(1));
    await unmountShell(tester);
  });

  testWidgets('a phone keeps one combined environment chart', (tester) async {
    await _pump(
      tester,
      'iPhone SE portrait',
      const EnvironmentMetricsLogScreen(),
    );

    expect(_charts(tester), hasLength(1));
    expect(_charts(tester).single.data.lineBarsData, hasLength(2));
    await unmountShell(tester);
  });

  testWidgets('a large window gives each device metric its own chart', (
    tester,
  ) async {
    await _pump(tester, 'iPad Air 11 portrait', const DeviceMetricsLogScreen());

    final charts = _charts(tester);
    expect(charts, hasLength(4));
    for (final label in [
      _l10n.telemetryDeviceLegendBattery,
      _l10n.telemetryDeviceLegendVoltage,
      _l10n.telemetryDeviceLegendChUtil,
      _l10n.telemetryDeviceLegendAirUtil,
    ]) {
      expect(_chartTitle(label), findsOneWidget);
    }
    // Percentages share one 0 to 100 axis so they compare across charts;
    // voltage gets an axis fitted to its readings.
    for (final i in [0, 2, 3]) {
      expect((charts[i].data.minY, charts[i].data.maxY), (0, 100));
    }
    expect(charts[1].data.minY, greaterThan(0));
    expect(charts[1].data.maxY, lessThan(5));
    await unmountShell(tester);
  });

  testWidgets('a phone keeps one combined device chart', (tester) async {
    await _pump(tester, 'iPhone SE portrait', const DeviceMetricsLogScreen());

    expect(_charts(tester), hasLength(1));
    expect(_charts(tester).single.data.lineBarsData, hasLength(4));
    await unmountShell(tester);
  });
}
