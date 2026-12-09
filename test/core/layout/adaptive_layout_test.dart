// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)
import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:socialmesh/core/layout/adaptive_layout.dart';

// Table test L1 for docs/research/adaptive-ui/README.md section 9.
//
// Window sizes come from the installed simulator display profiles (logical
// points). Horizontal safe insets are zero unless a measured value exists;
// the measured values replace these entries once the probe runs (PoC-5/6).

class _Case {
  const _Case(
    this.name,
    this.size, {
    this.left = 0,
    this.right = 0,
    required this.panes,
  });

  final String name;
  final Size size;
  final double left;
  final double right;
  final int panes;
}

const _cases = <_Case>[
  // Phones: always today's single-pane layout.
  _Case('iPhone SE portrait', Size(375, 667), panes: 1),
  _Case('iPhone SE landscape', Size(667, 375), panes: 1),
  _Case(
    'iPhone Pro Max landscape',
    Size(956, 440),
    left: 62,
    right: 62,
    panes: 1,
  ),
  _Case('Android phone portrait', Size(412, 915), panes: 1),
  _Case('Android phone landscape', Size(915, 412), panes: 1),

  // iPhone Duo: outer display is compact; inner is single pane in portrait
  // and two panes in landscape.
  _Case('Duo outer portrait', Size(466, 678), panes: 1),
  _Case('Duo outer landscape', Size(678, 466), panes: 1),
  _Case('Duo inner portrait', Size(669, 951), panes: 1),
  _Case('Duo inner landscape', Size(951, 669), panes: 2),
  _Case(
    'Duo inner landscape, right status bar 50',
    Size(951, 669),
    right: 50,
    panes: 2,
  ),
  _Case(
    'Duo inner landscape, right inset above the two-pane limit',
    Size(951, 669),
    right: 162,
    panes: 1,
  ),

  // iPads: portrait windows narrower than 1000 stay single pane.
  _Case('iPad mini portrait', Size(756, 1158), panes: 1),
  _Case('iPad mini landscape', Size(1158, 756), panes: 2),
  _Case('iPad Air 11 portrait', Size(820, 1180), panes: 1),
  _Case('iPad Air 11 landscape', Size(1180, 820), panes: 2),
  _Case('iPad Pro 11 portrait', Size(834, 1210), panes: 1),
  _Case('iPad Pro 11 landscape', Size(1210, 834), panes: 2),
  _Case('iPad Air 13 portrait', Size(1024, 1366), panes: 2),
  _Case('iPad Air 13 landscape', Size(1366, 1024), panes: 2),
  _Case('iPad Pro 13 portrait', Size(1032, 1376), panes: 2),
  _Case('iPad Pro 13 landscape', Size(1376, 1032), panes: 2),
  _Case('Half Split View, 13-inch landscape', Size(683, 1032), panes: 1),
  _Case('Half Split View, 11-inch landscape', Size(590, 834), panes: 1),

  // Android large screens.
  _Case('Android square foldable', Size(802, 802), panes: 1),
  _Case('Android tablet landscape', Size(1280, 800), panes: 2),
  _Case('Android tablet portrait', Size(800, 1280), panes: 1),

  // Boundaries.
  _Case('Wide but short window', Size(1100, 440), panes: 1),
  _Case('Smallest landscape two-pane host', Size(790, 480), panes: 2),
  _Case('Landscape just under the host minimum', Size(789, 480), panes: 1),
  _Case('Landscape just under the height floor', Size(900, 479), panes: 1),
  _Case('Portrait at the wide-window width', Size(1000, 1300), panes: 2),
  _Case('Portrait just under the wide-window width', Size(999, 1300), panes: 1),
];

AdaptiveLayoutDecision _decide(_Case c) => AdaptiveLayout.compute(
  windowSize: c.size,
  horizontalInsets: EdgeInsets.only(left: c.left, right: c.right),
);

void main() {
  group('AdaptiveLayout.compute pane decisions', () {
    for (final c in _cases) {
      test(c.name, () {
        final decision = _decide(c);
        expect(decision.panes, c.panes, reason: '${c.size}');
        expect(
          decision.nav,
          c.panes == 2 ? AdaptiveNav.rail : AdaptiveNav.bottomBar,
          reason: 'two panes always come with the rail',
        );
      });
    }
  });

  group('readable width', () {
    test('compact phones keep their full width', () {
      final decision = AdaptiveLayout.compute(
        windowSize: const Size(440, 956),
        horizontalInsets: EdgeInsets.zero,
      );
      expect(decision.contentMaxWidth, isNull);
    });

    test('phones in landscape keep their full width', () {
      final decision = AdaptiveLayout.compute(
        windowSize: const Size(956, 440),
        horizontalInsets: const EdgeInsets.only(left: 62, right: 62),
      );
      expect(decision.contentMaxWidth, isNull);
    });

    test('single-pane windows from 600 wide get a readable width', () {
      final decision = AdaptiveLayout.compute(
        windowSize: const Size(820, 1180),
        horizontalInsets: EdgeInsets.zero,
      );
      expect(decision.contentMaxWidth, AdaptiveLayout.readableMaxWidth);
    });

    test('two-pane windows leave width to the panes', () {
      final decision = AdaptiveLayout.compute(
        windowSize: const Size(1376, 1032),
        horizontalInsets: EdgeInsets.zero,
      );
      expect(decision.contentMaxWidth, isNull);
    });
  });

  group('keyboard sensitivity', () {
    // The decision takes the window size, never the size left over by the
    // software keyboard. A portrait iPad window shortened by a tall keyboard
    // turns landscape-shaped and would flip to two panes, which is why
    // callers must not subtract viewInsets (T14 in the spec). The keyboard
    // height here is illustrative until the probe measures it.
    test('a keyboard-shortened iPad portrait window decides differently', () {
      final full = AdaptiveLayout.compute(
        windowSize: const Size(820, 1180),
        horizontalInsets: EdgeInsets.zero,
      );
      final shortened = AdaptiveLayout.compute(
        windowSize: const Size(820, 1180 - 400),
        horizontalInsets: EdgeInsets.zero,
      );
      expect(full.panes, 1);
      expect(shortened.panes, 2);
    });

    test('Duo inner portrait is not keyboard-sensitive', () {
      // 669 wide leaves a 589 host beside the rail, under the two-pane
      // minimum, so no keyboard height can flip it.
      final shortened = AdaptiveLayout.compute(
        windowSize: const Size(669, 951 - 400),
        horizontalInsets: EdgeInsets.zero,
      );
      expect(shortened.panes, 1);
    });
  });

  group('fold division', () {
    test('a vertical division with room on both sides sets the split', () {
      final decision = AdaptiveLayout.compute(
        windowSize: const Size(951, 669),
        horizontalInsets: EdgeInsets.zero,
        divisions: const [Rect.fromLTWH(461, 0, 28, 669)],
      );
      expect(decision.panes, 2);
      expect(decision.splitX, 475);
    });

    test('a vertical division too close to the rail is ignored', () {
      final decision = AdaptiveLayout.compute(
        windowSize: const Size(951, 669),
        horizontalInsets: EdgeInsets.zero,
        divisions: const [Rect.fromLTWH(300, 0, 28, 669)],
      );
      expect(decision.panes, 2);
      expect(decision.splitX, isNull);
    });

    test('a vertical division too close to the trailing edge is ignored', () {
      final decision = AdaptiveLayout.compute(
        windowSize: const Size(951, 669),
        horizontalInsets: EdgeInsets.zero,
        divisions: const [Rect.fromLTWH(700, 0, 28, 669)],
      );
      expect(decision.splitX, isNull);
    });

    test('a horizontal division never sets a split', () {
      final decision = AdaptiveLayout.compute(
        windowSize: const Size(951, 669),
        horizontalInsets: EdgeInsets.zero,
        divisions: const [Rect.fromLTWH(0, 320, 951, 28)],
      );
      expect(decision.splitX, isNull);
    });

    test('a division in a single-pane window never sets a split', () {
      final decision = AdaptiveLayout.compute(
        windowSize: const Size(669, 951),
        horizontalInsets: EdgeInsets.zero,
        divisions: const [Rect.fromLTWH(320, 0, 28, 951)],
      );
      expect(decision.panes, 1);
      expect(decision.splitX, isNull);
    });
  });

  group('list pane width', () {
    test('is the preferred 360 on a roomy window', () {
      final decision = AdaptiveLayout.compute(
        windowSize: const Size(1180, 820),
        horizontalInsets: EdgeInsets.zero,
      );
      expect(decision.listPaneWidth, AdaptiveLayout.listPreferredWidth);
    });

    test('shrinks to the list minimum on the smallest two-pane window', () {
      final decision = AdaptiveLayout.compute(
        windowSize: const Size(790, 480),
        horizontalInsets: EdgeInsets.zero,
      );
      expect(decision.panes, 2);
      expect(decision.listPaneWidth, AdaptiveLayout.listMinWidth);
      expect(
        790 - AdaptiveLayout.railWidth - decision.listPaneWidth!,
        AdaptiveLayout.detailMinWidth,
      );
    });

    test('follows a fold division when one sets the split', () {
      final decision = AdaptiveLayout.compute(
        windowSize: const Size(951, 669),
        horizontalInsets: EdgeInsets.zero,
        divisions: const [Rect.fromLTWH(461, 0, 28, 669)],
      );
      expect(decision.listPaneWidth, 475 - AdaptiveLayout.railWidth);
    });

    test('is null for one pane', () {
      final decision = AdaptiveLayout.compute(
        windowSize: const Size(820, 1180),
        horizontalInsets: EdgeInsets.zero,
      );
      expect(decision.listPaneWidth, isNull);
    });
  });
}
