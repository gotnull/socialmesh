// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

// The app-wide MediaQuery for text size and motion, plus a way for a
// subtree to follow the platform's full text size.
//
// The app limits text size for every screen (see main.dart). A screen
// that has been laid out for the largest accessibility sizes wraps its
// content in [FullSystemTextScale]; when the user's text-size setting is
// "system", that subtree gets the platform's own scaler back.

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../providers/accessibility_providers.dart';

/// Applies the app's text scaler and motion setting to [child], and keeps
/// the platform's unlimited text scaler available to
/// [FullSystemTextScale] below it.
///
/// Motion is reduced when the platform asks for it in either of its two
/// signals ([MediaQueryData.disableAnimations], and the iOS Reduce Motion
/// switch in `AccessibilityFeatures.reduceMotion`, which Flutter keeps
/// separate) or when [reduceMotionPreference] is on. A change to either
/// platform signal rebuilds the subtree.
class AppMediaQueryScope extends StatefulWidget {
  const AppMediaQueryScope({
    super.key,
    required this.textScaler,
    required this.reduceMotionPreference,
    required this.child,
  });

  /// The scaler every screen uses by default.
  final TextScaler textScaler;

  /// The app's own Reduce Motion setting.
  final bool reduceMotionPreference;

  final Widget child;

  @override
  State<AppMediaQueryScope> createState() => _AppMediaQueryScopeState();
}

class _AppMediaQueryScopeState extends State<AppMediaQueryScope>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  // MediaQueryData does not carry the iOS Reduce Motion switch, so a
  // change to it alone would not rebuild anything without this.
  @override
  void didChangeAccessibilityFeatures() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final mediaQuery = MediaQuery.of(context);
    final platformReduceMotion =
        View.maybeOf(context)
            ?.platformDispatcher
            .accessibilityFeatures
            .reduceMotion ??
        false;
    return PlatformTextScalerScope(
      textScaler: mediaQuery.textScaler,
      child: MediaQuery(
        data: mediaQuery.copyWith(
          textScaler: widget.textScaler,
          disableAnimations:
              mediaQuery.disableAnimations ||
              platformReduceMotion ||
              widget.reduceMotionPreference,
        ),
        child: widget.child,
      ),
    );
  }
}

/// Carries the platform's text scaler past the app's own limit.
class PlatformTextScalerScope extends InheritedWidget {
  const PlatformTextScalerScope({
    super.key,
    required this.textScaler,
    required super.child,
  });

  /// The platform's text scaler, before the app limits it.
  final TextScaler textScaler;

  static TextScaler? maybeOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<PlatformTextScalerScope>()
      ?.textScaler;

  @override
  bool updateShouldNotify(PlatformTextScalerScope oldWidget) =>
      textScaler != oldWidget.textScaler;
}

/// Gives [child] the platform's full text size when the user's text-size
/// setting is "system". Explicit sizes chosen in the app are unchanged.
///
/// Use only on screens whose layouts have been checked at the largest
/// accessibility text sizes.
class FullSystemTextScale extends ConsumerWidget {
  const FullSystemTextScale({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final followsSystem = ref.watch(useSystemTextScaleProvider);
    final platformScaler = PlatformTextScalerScope.maybeOf(context);
    if (!followsSystem || platformScaler == null) return child;
    return MediaQuery(
      data: MediaQuery.of(context).copyWith(textScaler: platformScaler),
      child: child,
    );
  }
}
