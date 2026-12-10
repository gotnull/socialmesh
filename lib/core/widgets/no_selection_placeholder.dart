// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)
import 'package:flutter/material.dart';

import '../theme.dart';

/// The detail pane of a list-detail layout while nothing is selected: one
/// line of secondary text, centred, as split views show it ("No conversation
/// selected"). It carries its own Material so the text gets the app's style
/// in panes that have no scaffold.
class NoSelectionPlaceholder extends StatelessWidget {
  const NoSelectionPlaceholder({super.key, required this.label});

  /// What is not selected, for example "No node selected".
  final String label;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: context.background,
      child: Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppTheme.spacing24),
          child: Text(
            label,
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.titleMedium
                ?.copyWith(color: context.textSecondary),
          ),
        ),
      ),
    );
  }
}
