// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)
import 'package:flutter/widgets.dart';

import '../constants.dart';
import 'adaptive_layout.dart';

/// Hands the shell's layout decision to the tab content below it, so a tab
/// can lay out list and detail side by side when the decision has two panes.
///
/// A null [decision] means the adaptive layout is off and every tab keeps
/// the phone layout.
class AdaptiveLayoutScope extends InheritedWidget {
  const AdaptiveLayoutScope({
    super.key,
    required this.decision,
    required super.child,
  });

  final AdaptiveLayoutDecision? decision;

  /// The nearest decision, or null when there is none or the adaptive
  /// layout is off.
  static AdaptiveLayoutDecision? maybeOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<AdaptiveLayoutScope>()
      ?.decision;

  @override
  bool updateShouldNotify(AdaptiveLayoutScope oldWidget) =>
      oldWidget.decision != decision;
}

/// The layout for the current window, or null while the adaptive layout is
/// switched off. The shells use it for their tabs; screens opened over the
/// shell (outside [AdaptiveLayoutScope]) use it to lay themselves out.
AdaptiveLayoutDecision? windowLayout(BuildContext context) =>
    AppFeatureFlags.isAdaptiveLayoutEnabled
    ? AdaptiveLayout.compute(
        windowSize: MediaQuery.sizeOf(context),
        horizontalInsets: MediaQuery.paddingOf(context),
      )
    : null;
