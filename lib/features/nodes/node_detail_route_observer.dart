// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)
import 'package:flutter/widgets.dart';

import '../../core/routing/notification_routes.dart';

/// Reports full-screen node detail routes as they open and close, so the
/// node list's detail pane can step aside for a node already open full
/// screen.
///
/// A route counts as open from the moment it is pushed, before its first
/// frame, and until its exit transition has finished, so the pane and the
/// route never show the same node in the same frame.
class NodeDetailRouteObserver extends NavigatorObserver {
  NodeDetailRouteObserver({required this.onOpened, required this.onClosed});

  final void Function(int nodeNum) onOpened;
  final void Function(int nodeNum) onClosed;

  int? _nodeNum(Route<dynamic>? route) =>
      nodeNumFromDetailRouteName(route?.settings.name);

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    final nodeNum = _nodeNum(route);
    if (nodeNum != null) onOpened(nodeNum);
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    final nodeNum = _nodeNum(route);
    if (nodeNum == null) return;
    final animation = route is ModalRoute ? route.animation : null;
    if (animation == null || animation.isDismissed) {
      onClosed(nodeNum);
      return;
    }
    void onStatus(AnimationStatus status) {
      if (status != AnimationStatus.dismissed) return;
      animation.removeStatusListener(onStatus);
      onClosed(nodeNum);
    }

    animation.addStatusListener(onStatus);
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    final nodeNum = _nodeNum(route);
    if (nodeNum != null) onClosed(nodeNum);
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    final oldNum = _nodeNum(oldRoute);
    if (oldNum != null) onClosed(oldNum);
    final newNum = _nodeNum(newRoute);
    if (newNum != null) onOpened(newNum);
  }
}
