// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

import 'package:flutter/widgets.dart';

/// Whether decorative motion should be skipped for [context].
///
/// Checks both signals because Flutter does not merge them:
/// [MediaQueryData.disableAnimations] (the platform setting, into which the
/// app also folds its own Reduce Motion preference) and the iOS Reduce
/// Motion accessibility switch, which arrives separately on
/// `AccessibilityFeatures.reduceMotion`.
bool shouldReduceMotion(BuildContext context) {
  if (MediaQuery.maybeDisableAnimationsOf(context) ?? false) return true;
  final view = View.maybeOf(context);
  return view?.platformDispatcher.accessibilityFeatures.reduceMotion ?? false;
}
