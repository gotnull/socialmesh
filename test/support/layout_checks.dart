// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

// Layout checks shared by the layout tests (docs/research/adaptive-ui/
// README.md, section 11): layout-error capture and geometry snapshots.

bool _fontsLoaded = false;

/// Loads the app's bundled fonts, so text in layout tests measures as it
/// does in the app instead of in the wider default test font.
///
/// The engine answers each loaded font file with a system font change
/// message, delivered on the real clock. Loading runs outside the test's fake
/// clock and waits for every answer, then pumps the frame they schedule, so
/// no frame callback is left pending when the test ends.
Future<void> loadAppFonts(WidgetTester tester) async {
  if (_fontsLoaded) return;
  const families = {
    'JetBrainsMono': ['Regular', 'Medium', 'SemiBold', 'Bold'],
    'Inter': ['Regular', 'Medium', 'SemiBold', 'Bold'],
  };
  final files = families.values.fold(0, (n, weights) => n + weights.length);
  var announced = 0;
  void onFontsChanged() => announced++;

  PaintingBinding.instance.systemFonts.addListener(onFontsChanged);
  try {
    await tester.runAsync(() async {
      for (final entry in families.entries) {
        final loader = FontLoader(entry.key);
        for (final weight in entry.value) {
          loader.addFont(
            rootBundle.load('assets/fonts/${entry.key}-$weight.ttf'),
          );
        }
        await loader.load();
      }
      // A completer created in the test's zone would not deliver its result
      // inside runAsync, so this checks the count on the real clock instead.
      final deadline = DateTime.now().add(const Duration(seconds: 10));
      while (announced < files) {
        if (DateTime.now().isAfter(deadline)) {
          throw StateError('Font change messages: $announced of $files');
        }
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    });
  } finally {
    PaintingBinding.instance.systemFonts.removeListener(onFontsChanged);
  }
  await tester.pump();
  _fontsLoaded = true;
}

/// Runs [body] while collecting every FlutterError it raises, and returns
/// them. The previous handler is restored before returning, even on failure.
Future<List<FlutterErrorDetails>> captureLayoutErrors(
  Future<void> Function() body,
) async {
  final errors = <FlutterErrorDetails>[];
  final previous = FlutterError.onError;
  FlutterError.onError = errors.add;
  try {
    await body();
  } finally {
    FlutterError.onError = previous;
  }
  return errors;
}

/// One-line summaries of [errors], for assertion messages and reports. Each
/// names the app source line of the widget that caused it, when the error
/// reports one (overflows do, through their creator chain).
List<String> summariseErrors(List<FlutterErrorDetails> errors) => [
  for (final e in errors)
    [
      e.exceptionAsString().split('\n').first,
      if (_appSource.firstMatch(e.toString()) case final m?) 'at ${m[1]}',
    ].join(' '),
];

final _appSource = RegExp(r'/(lib/[^\s:]+\.dart:\d+:\d+)');

/// Rectangles of the widgets [targets] find, in logical pixels to one
/// decimal place.
Map<String, List<List<double>>> captureGeometry(Map<String, Finder> targets) {
  double r(double v) => (v * 10).roundToDouble() / 10;
  return {
    for (final entry in targets.entries)
      entry.key: [
        for (final element in entry.value.evaluate())
          if (element.renderObject case final RenderBox box)
            [
              r(box.localToGlobal(Offset.zero).dx),
              r(box.localToGlobal(Offset.zero).dy),
              r(box.size.width),
              r(box.size.height),
            ],
      ],
  };
}

/// Compares [geometry] with the snapshot file [name] under
/// test/layout/geometry/. With `flutter test --update-goldens` the file is
/// written instead, so intentional changes are reviewed as a diff.
void expectGeometrySnapshot(
  String name,
  Map<String, List<List<double>>> geometry,
) {
  final file = File('test/layout/geometry/$name.json');
  const encoder = JsonEncoder.withIndent('  ');
  final actual = '${encoder.convert(geometry)}\n';
  if (autoUpdateGoldenFiles) {
    file.parent.createSync(recursive: true);
    file.writeAsStringSync(actual);
    return;
  }
  expect(
    file.existsSync(),
    isTrue,
    reason: 'Missing ${file.path}; record it with --update-goldens',
  );
  final expected = (jsonDecode(file.readAsStringSync()) as Map<String, dynamic>)
      .map(
        (key, rects) => MapEntry(key, [
          for (final rect in rects as List)
            [for (final v in rect as List) (v as num).toDouble()],
        ]),
      );
  expect(
    _geometryMatches(geometry, expected),
    isTrue,
    reason:
        'Geometry of $name changed.\nExpected: $expected\nActual: $geometry',
  );
}

// Text shaping differs between platforms by fractions of a pixel, so values
// match within half a pixel. A layout change of a whole pixel still fails.
const _geometryTolerance = 0.5;

bool _geometryMatches(
  Map<String, List<List<double>>> actual,
  Map<String, List<List<double>>> expected,
) {
  if (actual.keys.toSet().difference(expected.keys.toSet()).isNotEmpty ||
      actual.length != expected.length) {
    return false;
  }
  for (final key in expected.keys) {
    final a = actual[key]!;
    final e = expected[key]!;
    if (a.length != e.length) return false;
    for (var i = 0; i < e.length; i++) {
      if (a[i].length != e[i].length) return false;
      for (var j = 0; j < e[i].length; j++) {
        if ((a[i][j] - e[i][j]).abs() > _geometryTolerance) return false;
      }
    }
  }
  return true;
}

/// Writes a JSON report to build/qa/adaptive-layout/ when the
/// LAYOUT_REPORT environment variable is set; otherwise does nothing, so
/// ordinary test runs leave no files behind.
void writeLayoutReport(String name, Object report) {
  if (!Platform.environment.containsKey('LAYOUT_REPORT')) return;
  final file = File('build/qa/adaptive-layout/$name.json');
  file.parent.createSync(recursive: true);
  file.writeAsStringSync(
    '${const JsonEncoder.withIndent('  ').convert(report)}\n',
  );
}
