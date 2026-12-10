// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)
import 'dart:math' as math;

import 'package:flutter/painting.dart';

// The single place that decides how the app lays out for a window.
//
// Inputs are the window size and its horizontal safe-area insets. The
// software keyboard's insets are deliberately not an input: a portrait
// window shortened by the keyboard would otherwise turn landscape-shaped and
// rearrange itself while the user types.
//
// Two panes appear wherever the space beside the rail fits the list and
// detail minimums, in windows at least 480 tall; that includes an 11-inch
// iPad in portrait. Every other window keeps the phone layout at its full
// width. Phones never reach two panes: none is wide enough in portrait, and
// in landscape they are under 480 tall.
//
// Specification and evidence: docs/research/adaptive-ui/README.md (C11 and
// section 9). The pane minimums come from the content check (PoC-7); the
// window thresholds stay provisional until the simulator probes confirm them
// (PoC-5, PoC-6).

/// How the app shell presents its primary navigation.
enum AdaptiveNav { bottomBar, rail }

/// The layout chosen for one window.
class AdaptiveLayoutDecision {
  const AdaptiveLayoutDecision({
    required this.nav,
    required this.panes,
    this.splitX,
    this.listPaneWidth,
  });

  /// Bottom bar (phone layout) or navigation rail.
  final AdaptiveNav nav;

  /// 1 for the phone layout, 2 for list beside detail.
  final int panes;

  /// Window x coordinate where the list and detail panes meet, when a fold
  /// division dictates it. Null lets the list-detail host choose.
  final double? splitX;

  /// Width of the list pane beside the detail pane, for two panes; null for
  /// one pane.
  final double? listPaneWidth;

  @override
  bool operator ==(Object other) =>
      other is AdaptiveLayoutDecision &&
      other.nav == nav &&
      other.panes == panes &&
      other.splitX == splitX &&
      other.listPaneWidth == listPaneWidth;

  @override
  int get hashCode => Object.hash(nav, panes, splitX, listPaneWidth);

  @override
  String toString() =>
      'AdaptiveLayoutDecision(nav: $nav, panes: $panes, '
      'splitX: $splitX, listPaneWidth: $listPaneWidth)';
}

/// Pure layout decisions for the adaptive shell and list-detail hosts.
abstract final class AdaptiveLayout {
  /// Width of the navigation rail.
  static const double railWidth = 80;

  /// Narrowest list pane in a two-pane layout. The node list needs 350 for
  /// its rows to fit in every locale at text scale 1.3 (German is the
  /// widest); measured by test/layout/pane_content_test.dart.
  static const double listMinWidth = 350;

  /// Narrowest detail pane in a two-pane layout; node detail and chat fit
  /// it in every locale at text scale 1.3.
  static const double detailMinWidth = 360;

  /// List pane width when nothing else decides it: the default preferred
  /// pane width of Material 3 adaptive list-detail layouts
  /// (docs/research/adaptive-ui/README.md, 10th December 2026).
  static const double listPreferredWidth = 360;

  /// Narrowest space beside the rail that holds two panes.
  static const double twoPaneMinHostWidth = listMinWidth + detailMinWidth;

  /// Windows shorter than this keep the phone layout, so phones in landscape
  /// stay exactly as they are.
  static const double minLayoutHeight = 480;

  /// The width content gets on a 375-point phone, the narrowest supported:
  /// the window less 16-point margins. Phone cards and charts fit it.
  static const double phoneContentWidth = 343;

  /// How many columns at least [phoneContentWidth] wide fit across [width],
  /// with [gap] between columns and at both edges. Never fewer than one.
  static int columnsFor(double width, {required double gap}) =>
      math.max(1, ((width - gap) / (phoneContentWidth + gap)).floor());

  /// Decides navigation, pane count and split for one window.
  ///
  /// [divisions] are active fold divisions in window coordinates. Only a
  /// vertical division can set the split, and only when both panes keep
  /// their minimum widths beside it.
  static AdaptiveLayoutDecision compute({
    required Size windowSize,
    required EdgeInsets horizontalInsets,
    List<Rect> divisions = const [],
  }) {
    final usableWidth =
        windowSize.width - horizontalInsets.left - horizontalInsets.right;
    final hostWidth = usableWidth - railWidth;

    final twoPanes =
        windowSize.height >= minLayoutHeight &&
        hostWidth >= twoPaneMinHostWidth;

    if (!twoPanes) {
      return const AdaptiveLayoutDecision(nav: AdaptiveNav.bottomBar, panes: 1);
    }

    final hostLeft = horizontalInsets.left + railWidth;
    final hostRight = windowSize.width - horizontalInsets.right;
    final splitX = _splitOnDivision(divisions, hostLeft, hostRight);
    return AdaptiveLayoutDecision(
      nav: AdaptiveNav.rail,
      panes: 2,
      splitX: splitX,
      listPaneWidth: splitX != null
          ? splitX - hostLeft
          : math.max(
              listMinWidth,
              math.min(listPreferredWidth, hostWidth - detailMinWidth),
            ),
    );
  }

  static double? _splitOnDivision(
    List<Rect> divisions,
    double hostLeft,
    double hostRight,
  ) {
    for (final division in divisions) {
      final vertical = division.height > division.width;
      if (!vertical) continue;
      final listRoom = division.left - hostLeft;
      final detailRoom = hostRight - division.right;
      if (listRoom >= listMinWidth && detailRoom >= detailMinWidth) {
        return division.center.dx;
      }
    }
    return null;
  }
}
