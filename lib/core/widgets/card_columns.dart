// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)
import 'package:flutter/widgets.dart';

import '../layout/adaptive_layout.dart';
import '../layout/adaptive_layout_scope.dart';
import '../theme.dart';

/// Dashboard cards dealt across [columns] in reading order: card i goes to
/// column i % columns, so the first row reads left to right. Used by both
/// dashboards on large windows; phones keep a single list.
class CardColumns extends StatelessWidget {
  const CardColumns({super.key, required this.columns, required this.children});

  final int columns;
  final List<Widget> children;

  /// Columns for a dashboard [width] wide: as many phone-width columns as
  /// fit when the adaptive layout is on, so the dashboard uses a large
  /// window instead of stretching phone-width cards across it; one
  /// otherwise.
  static int columnsFor(BuildContext context, double width) {
    if (AdaptiveLayoutScope.maybeOf(context) == null) return 1;
    return AdaptiveLayout.columnsFor(width, gap: AppTheme.spacing16);
  }

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (var c = 0; c < columns; c++) ...[
          if (c > 0) const SizedBox(width: AppTheme.spacing16),
          Expanded(
            child: Column(
              children: [
                for (var i = c; i < children.length; i += columns)
                  Padding(
                    padding: const EdgeInsets.only(bottom: AppTheme.spacing16),
                    child: children[i],
                  ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}
