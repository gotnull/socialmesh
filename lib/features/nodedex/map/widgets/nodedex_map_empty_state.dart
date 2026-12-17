// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/l10n/l10n_extension.dart';
import '../../../../core/widgets/animated_empty_state.dart';
import '../../providers/nodedex_record_positions_provider.dart';
import '../../screens/nodedex_data_screen.dart';

/// Shown on the NodeDex map when no node has a recorded position. While
/// position recording is off it says so and leads to the switch.
class NodeDexMapEmptyState extends ConsumerWidget {
  const NodeDexMapEmptyState({super.key});

  static const _icons = [
    Icons.location_off_outlined,
    Icons.map_outlined,
    Icons.explore_outlined,
    Icons.place_outlined,
  ];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final recording =
        ref.watch(nodeDexRecordPositionsProvider).asData?.value ?? false;

    if (recording) {
      return AnimatedEmptyState(
        config: AnimatedEmptyStateConfig(
          icons: _icons,
          taglines: [l10n.nodedexMapNoneTagline],
          titlePrefix: l10n.nodedexMapNoneTitlePrefix,
          titleKeyword: l10n.nodedexMapNoneTitleKeyword,
          titleSuffix: l10n.nodedexMapNoneTitleSuffix,
        ),
      );
    }

    return AnimatedEmptyState(
      config: AnimatedEmptyStateConfig(
        icons: _icons,
        taglines: [l10n.nodedexMapOffTagline1, l10n.nodedexMapOffTagline2],
        titlePrefix: l10n.nodedexMapOffTitlePrefix,
        titleKeyword: l10n.nodedexMapOffTitleKeyword,
        titleSuffix: l10n.nodedexMapOffTitleSuffix,
        actionLabel: l10n.nodedexMapOpenData,
        actionIcon: Icons.storage_outlined,
        onAction: () => Navigator.of(context).push(
          MaterialPageRoute<void>(builder: (_) => const NodeDexDataScreen()),
        ),
      ),
    );
  }
}
