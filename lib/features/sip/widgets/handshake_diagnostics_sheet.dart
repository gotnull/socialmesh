// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

// Protocol counters for development builds. The Handshake overflow menu
// offers this only when kDebugMode is true.

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/theme.dart';
import '../../../core/widgets/app_bottom_sheet.dart';
import '../../../core/widgets/info_table.dart';
import '../../../providers/sip_providers.dart';

/// Non-zero protocol counters in an [InfoTable].
class HandshakeDiagnosticsSheet extends ConsumerWidget {
  const HandshakeDiagnosticsSheet({super.key, required this.scrollController});

  final ScrollController scrollController;

  static Future<void> show(BuildContext context) {
    return AppBottomSheet.showScrollable<void>(
      context: context,
      initialChildSize: 0.9,
      minChildSize: 0.5,
      maxChildSize: 0.95,
      builder: (controller) =>
          HandshakeDiagnosticsSheet(scrollController: controller),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final counters = ref.watch(sipCountersProvider);
    final entries = counters
        .toDisplayEntries(l10n)
        .where((e) => e.value > 0)
        .toList(growable: false);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(
            AppTheme.spacing16,
            0,
            AppTheme.spacing16,
            AppTheme.spacing12,
          ),
          child: Semantics(
            header: true,
            child: Text(
              l10n.handshakeDiagnosticsTitle,
              style: context.titleStyle?.copyWith(color: context.textPrimary),
            ),
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: ListView(
            controller: scrollController,
            padding: const EdgeInsets.all(AppTheme.spacing16),
            children: [
              if (entries.isEmpty)
                Text(
                  l10n.handshakeDiagnosticsEmpty,
                  style: context.bodySecondaryStyle?.copyWith(
                    color: context.textSecondary,
                  ),
                )
              else
                InfoTable(
                  rows: [
                    for (final e in entries)
                      InfoTableRow(
                        label: e.label,
                        value: context.formatCount(e.value),
                      ),
                  ],
                ),
            ],
          ),
        ),
      ],
    );
  }
}
