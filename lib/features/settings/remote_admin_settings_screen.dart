// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/l10n/l10n_extension.dart';
import '../../core/theme.dart';
import '../../core/widgets/glass_scaffold.dart';
import '../../core/widgets/remote_admin_target_banner.dart';
import '../../core/widgets/status_banner.dart';
import '../../providers/app_providers.dart';
import 'widgets/radio_config_sections.dart';

/// Every radio and module config screen for one remote node, opened from
/// that node's Admin Settings.
///
/// The rows are shown only while [nodeNum] is the remote admin target. A
/// disconnect clears the target, and the same rows would then write to the
/// connected radio instead.
class RemoteAdminSettingsScreen extends ConsumerWidget {
  const RemoteAdminSettingsScreen({super.key, required this.nodeNum});

  final int nodeNum;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isTarget = ref.watch(remoteAdminTargetProvider) == nodeNum;
    const bannerMargin = EdgeInsets.fromLTRB(
      AppTheme.spacing16,
      0,
      AppTheme.spacing16,
      AppTheme.spacing8,
    );

    return GlassScaffold(
      title: context.l10n.nodeDetailMenuAdminSettings,
      slivers: [
        // Vertical only: the settings primitives own their horizontal inset.
        SliverPadding(
          padding: const EdgeInsets.symmetric(vertical: AppTheme.spacing8),
          sliver: SliverList.list(
            children: isTarget
                ? [
                    const RemoteAdminTargetBanner(margin: bannerMargin),
                    const RadioConfigSections(),
                    // Keeps the last row clear of the home indicator.
                    SizedBox(
                      height:
                          MediaQuery.paddingOf(context).bottom +
                          AppTheme.spacing24,
                    ),
                  ]
                : [
                    StatusBanner.error(
                      title: context.l10n.deviceMgmtNotConnected,
                      margin: bannerMargin,
                    ),
                  ],
          ),
        ),
      ],
    );
  }
}
