// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)
import 'package:flutter/material.dart';

import '../../../core/theme.dart';

/// The navigation rail a shell shows on large windows in place of its
/// bottom bar: the bar's items, in the same order, stacked down the leading
/// edge. The shell gives it `AdaptiveLayout.railWidth`.
class NavRail extends StatelessWidget {
  const NavRail({super.key, required this.items});

  /// The bar's items, built with their label fitted to the rail.
  final List<Widget> items;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: theme.scaffoldBackgroundColor,
        border: Border(
          right: BorderSide(
            color: theme.dividerColor.withValues(
              alpha: theme.brightness == Brightness.dark ? 0.1 : 0.2,
            ),
          ),
        ),
      ),
      child: SafeArea(
        right: false,
        child: Padding(
          // No side padding: rail items are narrow, and each gets the full
          // rail width for its label.
          padding: const EdgeInsets.symmetric(vertical: AppTheme.spacing8),
          child: Column(
            children: [
              for (final item in items)
                Padding(
                  padding: const EdgeInsets.only(bottom: AppTheme.spacing8),
                  child: item,
                ),
            ],
          ),
        ),
      ),
    );
  }
}
