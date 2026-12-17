// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)
import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';

// Viewport matrix for layout tests (docs/research/adaptive-ui/README.md,
// sections 9 and 11). Sizes are logical points from the installed simulator
// display profiles. Safe-area padding is provisional: `measured` is false
// until the simulator probes (PoC-5, PoC-6) replace the value.

class Viewport {
  const Viewport(
    this.name,
    this.size, {
    required this.dpr,
    this.padding = EdgeInsets.zero,
    this.measured = false,
    this.compact = false,
  });

  final String name;
  final Size size;
  final double dpr;
  final EdgeInsets padding;

  /// True when [padding] was measured on a device or simulator.
  final bool measured;

  /// True for phone-sized windows, where today's layout must stay unchanged.
  final bool compact;

  /// Applies this viewport to the test view and resets it on tear-down.
  void applyTo(WidgetTester tester) {
    tester.view.physicalSize = size * dpr;
    tester.view.devicePixelRatio = dpr;
    final physical = FakeViewPadding(
      left: padding.left * dpr,
      top: padding.top * dpr,
      right: padding.right * dpr,
      bottom: padding.bottom * dpr,
    );
    tester.view.padding = physical;
    tester.view.viewPadding = physical;
    addTearDown(tester.view.reset);
  }

  @override
  String toString() => '$name ${size.width}x${size.height}@$dpr';
}

const phoneViewports = <Viewport>[
  Viewport(
    'iPhone SE portrait',
    Size(375, 667),
    dpr: 2,
    padding: EdgeInsets.only(top: 20),
    compact: true,
  ),
  Viewport(
    'iPhone Pro Max portrait',
    Size(440, 956),
    dpr: 3,
    padding: EdgeInsets.only(top: 62, bottom: 34),
    compact: true,
  ),
  Viewport(
    'iPhone Pro Max landscape',
    Size(956, 440),
    dpr: 3,
    padding: EdgeInsets.only(left: 62, right: 62, bottom: 20),
    measured: true,
    compact: true,
  ),
  Viewport(
    'Android phone portrait',
    Size(412, 915),
    dpr: 2.625,
    padding: EdgeInsets.only(top: 32, bottom: 24),
    compact: true,
  ),
  // Measured on the iPhone Duo simulator (iOS 27.2): the status bar and
  // camera area sit on the right edge of the outer display.
  Viewport(
    'Duo outer portrait',
    Size(466, 678),
    dpr: 3,
    padding: EdgeInsets.only(right: 84, bottom: 34),
    measured: true,
    compact: true,
  ),
];

const largeViewports = <Viewport>[
  Viewport('Duo inner portrait', Size(669, 951), dpr: 3),
  Viewport('Duo inner landscape', Size(951, 669), dpr: 3),
  Viewport('iPad mini portrait', Size(756, 1158), dpr: 2),
  Viewport('iPad mini landscape', Size(1158, 756), dpr: 2),
  Viewport('iPad Air 11 portrait', Size(820, 1180), dpr: 2),
  Viewport('iPad Air 11 landscape', Size(1180, 820), dpr: 2),
  Viewport('iPad Pro 13 portrait', Size(1032, 1376), dpr: 2),
  Viewport('iPad Pro 13 landscape', Size(1376, 1032), dpr: 2),
  Viewport('Half Split View 13-inch', Size(683, 1032), dpr: 2),
  Viewport('Android tablet landscape', Size(1280, 800), dpr: 2),
  Viewport('Android square foldable', Size(802, 802), dpr: 2.625),
];

const allViewports = <Viewport>[...phoneViewports, ...largeViewports];
