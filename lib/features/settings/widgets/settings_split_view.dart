// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

// Settings on two-pane windows: the menu beside the page it opens, as split
// views work on iPad. The page column has its own navigation stack, as the
// secondary column of a split view does. A full page opened from the menu
// replaces the page in that column, without the menu's code knowing it is in
// a split view: the menu sits in a navigator that forwards page routes to the
// column (UIKit does the same through showDetailViewController). Pages opened
// from inside a page stack up in the column. Sheets, dialogs and named routes
// opened from the menu still cover the whole window.

import 'package:flutter/material.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/theme.dart';
import '../../../core/widgets/animated_empty_state.dart';

class SettingsSplitView extends StatefulWidget {
  const SettingsSplitView({
    super.key,
    required this.menuWidth,
    required this.menu,
  });

  /// Width of the menu column.
  final double menuWidth;

  /// The settings menu. Rebuilt in place whenever this widget rebuilds.
  final Widget menu;

  @override
  State<SettingsSplitView> createState() => _SettingsSplitViewState();
}

class _SettingsSplitViewState extends State<SettingsSplitView> {
  final _pageColumn = GlobalKey<NavigatorState>();

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        SizedBox(
          width: widget.menuWidth,
          child: _ForwardingNavigator(
            pageColumn: _pageColumn,
            pages: [
              MaterialPage<void>(
                key: const ValueKey('settings-menu'),
                child: widget.menu,
              ),
            ],
          ),
        ),
        const VerticalDivider(width: 1, thickness: 1),
        Expanded(
          child: Navigator(
            key: _pageColumn,
            onGenerateInitialRoutes: (_, _) => [
              MaterialPageRoute<void>(
                builder: (_) => const _SettingsPaneEmptyState(),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _ForwardingNavigator extends Navigator {
  // The menu is the only page and never leaves, so nothing is removed.
  const _ForwardingNavigator({required this.pageColumn, required super.pages})
    : super(onDidRemovePage: _keepMenu);

  final GlobalKey<NavigatorState> pageColumn;

  static void _keepMenu(Page<Object?> page) {
    assert(false, 'The settings menu page is never removed');
  }

  @override
  NavigatorState createState() => _ForwardingNavigatorState();
}

class _ForwardingNavigatorState extends NavigatorState {
  NavigatorState get _root => Navigator.of(context, rootNavigator: true);

  @override
  Future<T?> push<T extends Object?>(Route<T> route) {
    final column = (widget as _ForwardingNavigator).pageColumn.currentState;
    if (route is PageRoute<T> && !route.fullscreenDialog && column != null) {
      // Keep the placeholder underneath, so a page that closes itself
      // returns the column to it rather than emptying the column.
      return column.pushAndRemoveUntil<T>(route, (r) => r.isFirst);
    }
    return _root.push<T>(route);
  }

  @override
  Future<T?> pushNamed<T extends Object?>(
    String routeName, {
    Object? arguments,
  }) => _root.pushNamed<T>(routeName, arguments: arguments);
}

class _SettingsPaneEmptyState extends StatelessWidget {
  const _SettingsPaneEmptyState();

  static const _icons = [
    Icons.settings_outlined,
    Icons.tune,
    Icons.radio_outlined,
    Icons.palette_outlined,
  ];

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return ColoredBox(
      color: context.background,
      child: AnimatedEmptyState(
        config: AnimatedEmptyStateConfig(
          icons: _icons,
          taglines: [l10n.settingsPaneEmptyTagline],
          titlePrefix: l10n.settingsPaneEmptyTitlePrefix,
          titleKeyword: l10n.settingsPaneEmptyTitleKeyword,
          titleSuffix: l10n.settingsPaneEmptyTitleSuffix,
        ),
      ),
    );
  }
}
