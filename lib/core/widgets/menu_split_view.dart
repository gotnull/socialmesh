// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

// Settings on two-pane windows: the menu beside the page it opens, as split
// views work on iPad. The page column has its own navigation stack, as the
// secondary column of a split view does. A full page opened from the menu
// replaces the page in that column, without the menu's code knowing it is in
// a split view: the menu sits in a navigator that forwards page routes to the
// column (UIKit does the same through showDetailViewController). Pages opened
// from inside a page stack up in the column. Sheets, dialogs and named routes
// opened from the menu still cover the whole window, and back or close
// actions from the menu go to the navigator that holds Settings.

import 'package:flutter/material.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/widgets/no_selection_placeholder.dart';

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
          // Each column is its own semantics container: a page route's
          // barrier hides from accessibility everything painted before it in
          // its container, which would otherwise include the menu.
          child: Semantics(
            container: true,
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
        ),
        const VerticalDivider(width: 1, thickness: 1),
        Expanded(
          child: Semantics(
            container: true,
            child: _PageColumnNavigator(
              key: _pageColumn,
              onGenerateInitialRoutes: (_, _) => [_placeholderRoute()],
            ),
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
  // The navigator that holds the Settings route. Navigator.of(context) would
  // return this state itself.
  NavigatorState get _outer =>
      context.findAncestorStateOfType<NavigatorState>()!;

  @override
  Future<T?> push<T extends Object?>(Route<T> route) {
    final column = (widget as _ForwardingNavigator).pageColumn.currentState;
    if (route is PageRoute<T> && !route.fullscreenDialog && column != null) {
      // The page becomes the column's only route, so it has no back button,
      // as the first page of a split view's secondary column has none.
      return column.pushAndRemoveUntil<T>(route, (_) => false);
    }
    return _outer.push<T>(route);
  }

  @override
  Future<T?> pushNamed<T extends Object?>(
    String routeName, {
    Object? arguments,
  }) => _outer.pushNamed<T>(routeName, arguments: arguments);

  // The menu is the only page here, so a pop from the menu's context (its
  // back button, or closing a sheet it opened) belongs to the outer
  // navigator.
  @override
  void pop<T extends Object?>([T? result]) => _outer.pop<T>(result);

  @override
  Future<bool> maybePop<T extends Object?>([T? result]) =>
      _outer.maybePop<T>(result);
}

Route<void> _placeholderRoute() => MaterialPageRoute<void>(
  builder: (context) =>
      NoSelectionPlaceholder(label: context.l10n.settingsPaneNoSelection),
);

class _PageColumnNavigator extends Navigator {
  const _PageColumnNavigator({super.key, super.onGenerateInitialRoutes});

  @override
  NavigatorState createState() => _PageColumnNavigatorState();
}

class _PageColumnNavigatorState extends NavigatorState {
  // A page opened from the menu is the column's only route. When it closes
  // itself (after saving, for example) the placeholder takes its place
  // rather than leaving the column empty.
  @override
  void pop<T extends Object?>([T? result]) {
    if (canPop()) {
      super.pop<T>(result);
      return;
    }
    pushReplacement<void, T>(_placeholderRoute(), result: result);
  }
}
