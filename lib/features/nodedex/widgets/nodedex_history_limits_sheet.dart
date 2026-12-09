// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/theme.dart';
import '../../../core/widgets/app_bottom_sheet.dart';
import '../../../core/widgets/info_table.dart';
import '../../../utils/snackbar.dart';
import '../providers/nodedex_history_limits_provider.dart';
import '../services/nodedex_history_limits.dart';

/// Shows the history limits. Until they cover all history, the user picks
/// between keeping older history and applying the limits to it; applying
/// needs a second, explicit confirmation because it cannot be undone. Any
/// answer other than that confirmation keeps older history as it is.
Future<void> confirmNodeDexHistoryLimits(
  BuildContext context,
  WidgetRef ref,
) async {
  final limits = ref.read(nodeDexHistoryLimitsProvider.notifier);
  final applied =
      ref.read(nodeDexHistoryLimitsProvider).asData?.value ==
      NodeDexHistoryLimitsDecision.applied;
  final l10n = context.l10n;
  final choice = await NodeDexHistoryLimitsSheet.show(
    context,
    applied: applied,
  );
  if (applied || !context.mounted) return;
  var confirmed = false;
  if (choice == NodeDexHistoryLimitsChoice.apply) {
    confirmed =
        await AppBottomSheet.showDeletionConfirm(
          context: context,
          title: l10n.nodedexHistoryConfirmTitle,
          intro: l10n.nodedexHistoryConfirmMessage,
          deletesTitle: l10n.settingsDeletionDeletesHeading,
          deletes: [
            l10n.nodedexHistoryConfirmDeletesPresence,
            l10n.nodedexHistoryConfirmDeletesPositions,
            l10n.nodedexHistoryConfirmDeletesRounding,
            l10n.nodedexHistoryConfirmDeletesAreas,
          ],
          keepsTitle: l10n.settingsDeletionKeepsHeading,
          keeps: [
            l10n.nodedexHistoryConfirmKeepsNodes,
            l10n.nodedexHistoryConfirmKeepsEncounters,
          ],
          confirmLabel: l10n.nodedexHistoryLimitsApply,
          cancelLabel: l10n.commonCancel,
        ) ==
        true;
  }
  if (confirmed) {
    await limits.applyToAll();
    if (!context.mounted) return;
    showSuccessSnackBar(context, l10n.nodedexHistoryLimitsApplied);
  } else {
    await limits.keep();
  }
}

/// What the user chose in [NodeDexHistoryLimitsSheet].
enum NodeDexHistoryLimitsChoice { keep, apply }

/// Shows the NodeDex history limits and, until the user has applied them to
/// existing history, the two equal choices. Applying still needs the final
/// irreversible confirmation from the caller.
class NodeDexHistoryLimitsSheet extends StatelessWidget {
  const NodeDexHistoryLimitsSheet({super.key, required this.applied});

  /// Whether the limits already cover all history (read-only summary).
  final bool applied;

  static Future<NodeDexHistoryLimitsChoice?> show(
    BuildContext context, {
    required bool applied,
  }) => AppBottomSheet.show<NodeDexHistoryLimitsChoice>(
    context: context,
    child: NodeDexHistoryLimitsSheet(applied: applied),
  );

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final textTheme = Theme.of(context).textTheme;
    final body = textTheme.bodyMedium?.copyWith(color: context.textSecondary);

    Widget choice(NodeDexHistoryLimitsChoice value, String label) => SizedBox(
      width: double.infinity,
      child: OutlinedButton(
        onPressed: () => Navigator.pop(context, value),
        style: OutlinedButton.styleFrom(
          padding: const EdgeInsets.symmetric(vertical: AppTheme.spacing16),
          side: BorderSide(color: SemanticColors.divider),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppTheme.radius12),
          ),
        ),
        child: Text(label, textAlign: TextAlign.center),
      ),
    );

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(
          header: true,
          child: Text(
            l10n.nodedexHistoryLimitsTitle,
            style: textTheme.titleLarge?.copyWith(
              fontWeight: FontWeight.w600,
              color: context.textPrimary,
            ),
          ),
        ),
        const SizedBox(height: AppTheme.spacing8),
        Text(l10n.nodedexHistoryIntro, style: body),
        const SizedBox(height: AppTheme.spacing16),
        InfoTable(
          rows: [
            InfoTableRow(
              icon: Icons.history,
              label: l10n.nodedexHistoryPresenceLabel,
              value: l10n.nodedexHistoryPresenceValue,
            ),
            InfoTableRow(
              icon: Icons.my_location,
              label: l10n.nodedexHistoryLatestLabel,
              value: l10n.nodedexHistoryLatestValue,
            ),
            InfoTableRow(
              icon: Icons.location_searching,
              label: l10n.nodedexHistoryOlderLabel,
              value: l10n.nodedexHistoryOlderValue,
            ),
            InfoTableRow(
              icon: Icons.map_outlined,
              label: l10n.nodedexHistoryAreasLabel,
              value: l10n.nodedexHistoryAreasValue,
            ),
          ],
        ),
        const SizedBox(height: AppTheme.spacing16),
        Text(
          applied
              ? l10n.nodedexHistoryAppliedNote
              : l10n.nodedexHistoryExistingNote,
          style: body,
        ),
        if (!applied) ...[
          const SizedBox(height: AppTheme.spacing24),
          choice(
            NodeDexHistoryLimitsChoice.keep,
            l10n.nodedexHistoryLimitsKeep,
          ),
          const SizedBox(height: AppTheme.spacing12),
          choice(
            NodeDexHistoryLimitsChoice.apply,
            l10n.nodedexHistoryApplyExisting,
          ),
        ],
      ],
    );
  }
}
