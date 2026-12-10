// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)
import 'package:flutter/material.dart';

import '../theme.dart';

/// A list beside the picked item's detail, or the list alone at full width
/// (docs/research/adaptive-ui/README.md, C4).
///
/// The list keeps one place in the widget tree in both layouts, so a change
/// of layout never rebuilds it. [detail] is built only beside the list.
class ListDetailPanes extends StatelessWidget {
  const ListDetailPanes({
    super.key,
    required this.listWidth,
    required this.list,
    required this.detail,
  });

  /// Width of the list beside the detail; null shows the list alone.
  final double? listWidth;
  final Widget list;
  final WidgetBuilder detail;

  @override
  Widget build(BuildContext context) {
    final width = listWidth;
    final dividerColor = Theme.of(context).dividerColor;
    return LayoutBuilder(
      builder: (context, constraints) => Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(width: width ?? constraints.maxWidth, child: list),
          SizedBox(
            width: width == null ? 0 : 1,
            child: width == null ? null : ColoredBox(color: dividerColor),
          ),
          Expanded(
            child: width == null ? const SizedBox.shrink() : detail(context),
          ),
        ],
      ),
    );
  }
}

/// Remembers the item picked beside a list when two panes become one, so
/// the item can open full screen once the list's route is on top again.
///
/// Call [track] once per build of the screen that holds [ListDetailPanes],
/// with `ModalRoute.of(context)?.isCurrent`: depending on the route makes
/// the screen rebuild when its route becomes current again.
class CollapsedPick<T extends Object> {
  bool _hadTwoPanes = false;
  T? _waiting;

  /// The item to open full screen after this frame, or null. [onCollapse]
  /// runs on the build where two panes became one with an item picked.
  T? track({
    required bool twoPanes,
    required T? picked,
    required bool routeIsCurrent,
    void Function(T picked)? onCollapse,
  }) {
    if (_hadTwoPanes && !twoPanes && picked != null) {
      _waiting = picked;
      onCollapse?.call(picked);
    }
    if (twoPanes) _waiting = null;
    _hadTwoPanes = twoPanes;
    final target = _waiting;
    if (target == null || !routeIsCurrent) return null;
    _waiting = null;
    return target;
  }
}

/// A list row marked as the one whose detail is shown beside the list: an
/// accent tint with a bar on the leading edge, and selected for VoiceOver.
class PickedRow extends StatelessWidget {
  const PickedRow({super.key, required this.picked, required this.child});

  final bool picked;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final accent = context.accentColor;
    return Semantics(
      selected: picked,
      child: DecoratedBox(
        decoration: picked
            ? BoxDecoration(
                color: accent.withValues(alpha: 0.12),
                border: Border(left: BorderSide(color: accent, width: 3)),
              )
            : const BoxDecoration(),
        child: child,
      ),
    );
  }
}
