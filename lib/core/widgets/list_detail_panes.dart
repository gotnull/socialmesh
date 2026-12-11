// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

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

/// Whether the screen holding a list-detail layout is the one showing: its
/// route is on top and, in a shell that keeps hidden tabs alive in an
/// IndexedStack, its tab is the visible one. Depending on both makes the
/// screen rebuild when either changes.
bool listScreenShowing(BuildContext context) =>
    (ModalRoute.of(context)?.isCurrent ?? true) && Visibility.of(context);

/// Remembers the item picked beside a list when two panes become one, so
/// the item can open full screen once the list's screen is showing again.
///
/// Call [track] once per build of the screen that holds [ListDetailPanes],
/// with [listScreenShowing]: a hidden tab or a covered route waits rather
/// than opening its item over whatever is on screen.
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

/// Holds what a detail in the pane hands to its full-screen successor
/// (a chat's draft, for example) between the pane's `deactivate` and the
/// list's screen taking it in the same frame's post-frame callback. An
/// entry nobody takes is discarded at the end of the next frame, so it
/// never outlives the layout change it was made for.
///
/// Written during the widget tree's build, so it is a plain object rather
/// than provider state.
class PaneHandoffSlot<T extends Object> {
  final Map<String, T> _entries = {};

  void put(String routeTag, T handoff) {
    _entries[routeTag] = handoff;
    final scheduler = SchedulerBinding.instance;
    scheduler.addPostFrameCallback((_) {
      scheduler.addPostFrameCallback((_) {
        if (identical(_entries[routeTag], handoff)) _entries.remove(routeTag);
      });
      scheduler.scheduleFrame();
    });
  }

  /// Removes and returns the hand-off for [routeTag], if one is waiting.
  T? take(String routeTag) => _entries.remove(routeTag);

  /// Whether any hand-off is waiting.
  @visibleForTesting
  bool get isEmpty => _entries.isEmpty;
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
