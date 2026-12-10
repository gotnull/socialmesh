// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

// A menu beside the page it opens, for menu screens on two-pane windows, as
// split views work on iPad. The page column has its own navigation stack, as the
// secondary column of a split view does. A full page opened from the menu
// replaces the page in that column, without the menu's code knowing it is in
// a split view: the menu sits in a navigator that forwards page routes to the
// column (UIKit does the same through showDetailViewController). Pages opened
// from inside a page stack up in the column. Sheets, dialogs and named routes
// opened from the menu still cover the whole window, and back or close
// actions from the menu go to the navigator that holds the screen.

import 'package:flutter/material.dart';

import 'no_selection_placeholder.dart';

class MenuSplitView extends StatefulWidget {
  const MenuSplitView({
    super.key,
    required this.menuWidth,
    required this.menu,
    required this.placeholderLabel,
  });

  /// Width of the menu column.
  final double menuWidth;

  /// The menu. Rebuilt in place whenever this widget rebuilds. Pages it
  /// opens from a context inside it land in the page column.
  final Widget menu;

  /// Shown in the page column while no page is open, for example "No
  /// setting selected".
  final String placeholderLabel;

  /// Whether the menu row [id] opened the page now in the page column.
  /// False outside a menu split view.
  static bool isOpen(BuildContext context, Object id) =>
      context
          .dependOnInheritedWidgetOfExactType<_MenuSelectionScope>()
          ?.notifier
          ?.selected ==
      id;

  /// Called by a menu row as it is tapped. The row is marked open only if
  /// the tap opens a page in the page column, not a sheet or a dialog.
  static void rowTapped(BuildContext context, Object id) => context
      .getInheritedWidgetOfExactType<_MenuSelectionScope>()
      ?.notifier
      ?.propose(id);

  @override
  State<MenuSplitView> createState() => _MenuSplitViewState();
}

// Which menu row opened the page in the column.
class _MenuSelection extends ChangeNotifier {
  Object? _proposed;
  Object? selected;

  void propose(Object id) => _proposed = id;

  void commit() {
    selected = _proposed;
    _proposed = null;
    notifyListeners();
  }

  void discard() => _proposed = null;

  void clear() {
    if (selected == null) return;
    selected = null;
    notifyListeners();
  }
}

class _MenuSelectionScope extends InheritedNotifier<_MenuSelection> {
  const _MenuSelectionScope({
    required _MenuSelection selection,
    required super.child,
  }) : super(notifier: selection);
}

class _MenuSplitViewState extends State<MenuSplitView> {
  final _pageColumn = GlobalKey<NavigatorState>();
  final _selection = _MenuSelection();

  @override
  void dispose() {
    _selection.dispose();
    super.dispose();
  }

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
              selection: _selection,
              pages: [
                MaterialPage<void>(
                  key: const ValueKey('menu'),
                  child: _MenuSelectionScope(
                    selection: _selection,
                    child: widget.menu,
                  ),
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
              placeholderLabel: widget.placeholderLabel,
              selection: _selection,
              onGenerateInitialRoutes: (_, _) => [
                _placeholderRoute(widget.placeholderLabel),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _ForwardingNavigator extends Navigator {
  // The menu is the only page and never leaves, so nothing is removed.
  const _ForwardingNavigator({
    required this.pageColumn,
    required this.selection,
    required super.pages,
  }) : super(onDidRemovePage: _keepMenu);

  final GlobalKey<NavigatorState> pageColumn;
  final _MenuSelection selection;

  static void _keepMenu(Page<Object?> page) {
    assert(false, 'The menu page is never removed');
  }

  @override
  NavigatorState createState() => _ForwardingNavigatorState();
}

class _ForwardingNavigatorState extends NavigatorState {
  // The navigator that holds the screen's route. Navigator.of(context) would
  // return this state itself.
  NavigatorState get _outer =>
      context.findAncestorStateOfType<NavigatorState>()!;

  @override
  Future<T?> push<T extends Object?>(Route<T> route) {
    final forwarding = widget as _ForwardingNavigator;
    final column = forwarding.pageColumn.currentState;
    if (route is PageRoute<T> && !route.fullscreenDialog && column != null) {
      forwarding.selection.commit();
      // The page becomes the column's only route, so it has no back button,
      // as the first page of a split view's secondary column has none.
      return column.pushAndRemoveUntil<T>(route, (_) => false);
    }
    forwarding.selection.discard();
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

Route<void> _placeholderRoute(String label) => MaterialPageRoute<void>(
  builder: (_) => NoSelectionPlaceholder(label: label),
);

class _PageColumnNavigator extends Navigator {
  const _PageColumnNavigator({
    super.key,
    required this.placeholderLabel,
    required this.selection,
    super.onGenerateInitialRoutes,
  });

  final String placeholderLabel;
  final _MenuSelection selection;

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
    final column = widget as _PageColumnNavigator;
    column.selection.clear();
    pushReplacement<void, T>(
      _placeholderRoute(column.placeholderLabel),
      result: result,
    );
  }
}
