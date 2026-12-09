// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)
import 'package:flutter/widgets.dart';

/// Reports tagged routes (node detail, conversation and other item tags) as
/// they open and close, so a list's detail pane can step aside for an item
/// already open full screen.
///
/// Only item tags count: they never start with a slash
/// (notification_routes.dart, conversation_routes.dart). Path names such as
/// the initial `/` route are ignored; the navigator pushes those while it
/// builds, when no provider may change.
///
/// A route counts as open from the moment it is pushed, before its first
/// frame, until its exit transition has finished, so a pane and the route
/// never show the same item in the same frame.
class TaggedRouteObserver extends NavigatorObserver {
  TaggedRouteObserver({required this.onOpened, required this.onClosed});

  final void Function(String routeName) onOpened;
  final void Function(String routeName) onClosed;

  String? _tag(Route<dynamic>? route) {
    final name = route?.settings.name;
    return name == null || name.startsWith('/') ? null : name;
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    final name = _tag(route);
    if (name != null) onOpened(name);
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    final name = _tag(route);
    if (name == null) return;
    final animation = route is ModalRoute ? route.animation : null;
    if (animation == null || animation.isDismissed) {
      onClosed(name);
      return;
    }
    void onStatus(AnimationStatus status) {
      if (status != AnimationStatus.dismissed) return;
      animation.removeStatusListener(onStatus);
      onClosed(name);
    }

    animation.addStatusListener(onStatus);
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    final name = _tag(route);
    if (name != null) onClosed(name);
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    final oldName = _tag(oldRoute);
    if (oldName != null) onClosed(oldName);
    final newName = _tag(newRoute);
    if (newName != null) onOpened(newName);
  }
}
