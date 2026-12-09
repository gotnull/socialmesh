// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/logging.dart';
import '../../../core/safety/lifecycle_mixin.dart';
import '../../../core/theme.dart';
import '../../../core/widgets/animations.dart';
import '../../../core/widgets/app_bottom_sheet.dart';
import '../../../core/widgets/glass_scaffold.dart';
import '../../../core/widgets/settings_primitives.dart';
import '../../../providers/nodedex_data_providers.dart';
import '../../../utils/snackbar.dart';
import '../providers/node_groups_provider.dart';
import '../providers/nodedex_providers.dart';
import '../providers/nodedex_record_positions_provider.dart';
import '../widgets/import_sheet.dart';
import '../widgets/nodedex_history_limits_sheet.dart';

/// What NodeDex records and keeps about other radios, and the controls for it.
class NodeDexDataScreen extends ConsumerStatefulWidget {
  const NodeDexDataScreen({super.key});

  @override
  ConsumerState<NodeDexDataScreen> createState() => _NodeDexDataScreenState();
}

class _NodeDexDataScreenState extends ConsumerState<NodeDexDataScreen>
    with LifecycleSafeMixin<NodeDexDataScreen> {
  Future<void> _setRecordPositions(bool enabled) async {
    final l10n = context.l10n;
    HapticFeedback.selectionClick();
    await ref.read(nodeDexRecordPositionsProvider.notifier).set(enabled);
    if (!mounted) return;
    showSuccessSnackBar(
      context,
      enabled ? l10n.nodedexRecordPositionsOn : l10n.nodedexRecordPositionsOff,
    );
  }

  Future<void> _clearLocationHistory() async {
    final l10n = context.l10n;
    final notifier = ref.read(nodeDexProvider.notifier);
    final confirmed = await AppBottomSheet.showDeletionConfirm(
      context: context,
      title: l10n.nodedexClearLocationConfirmTitle,
      intro: l10n.nodedexClearLocationIntro,
      deletesTitle: l10n.settingsDeletionDeletesHeading,
      deletes: [
        l10n.nodedexClearLocationDeletesPositions,
        l10n.nodedexClearLocationDeletesAreas,
      ],
      keepsTitle: l10n.settingsDeletionKeepsHeading,
      keeps: [
        l10n.nodedexKeepsNodesAndNotes,
        l10n.nodedexClearLocationKeepsEncounters,
        l10n.nodedexKeepsOtherRadios,
      ],
      confirmLabel: l10n.nodedexClearLocationConfirm,
      cancelLabel: l10n.commonCancel,
    );
    if (confirmed != true || !mounted) return;
    try {
      await notifier.clearLocationHistory();
      if (!mounted) return;
      showSuccessSnackBar(context, l10n.nodedexClearLocationDone);
    } catch (e) {
      AppLogging.nodeDex('Clear location history failed: $e');
      if (!mounted) return;
      showErrorSnackBar(context, l10n.nodedexClearLocationFailed);
    }
  }

  Future<void> _clearNodeDex() async {
    final l10n = context.l10n;
    final notifier = ref.read(nodeDexProvider.notifier);
    final clearEveryRadio = ref.read(clearLocalNodeDexProvider);
    final otherRadios = ValueNotifier<bool>(false);
    try {
      final confirmed = await AppBottomSheet.showDeletionConfirm(
        context: context,
        title: l10n.nodedexClearConfirmTitle,
        intro: l10n.nodedexClearIntro,
        deletesTitle: l10n.settingsDeletionDeletesHeading,
        deletes: [
          l10n.nodedexClearDeletesNodes,
          l10n.nodedexClearDeletesYours,
          l10n.nodedexClearDeletesPresence,
        ],
        keepsTitle: l10n.settingsDeletionKeepsHeading,
        keeps: [
          l10n.nodedexClearKeepsOther,
          l10n.nodedexKeepsOtherRadiosUnlessChosen,
        ],
        optionLabel: l10n.nodedexClearOtherRadiosOption,
        option: otherRadios,
        confirmLabel: l10n.nodedexClearConfirm,
        cancelLabel: l10n.commonCancel,
      );
      if (confirmed != true || !mounted) return;
      if (otherRadios.value) {
        await clearEveryRadio();
      } else {
        await notifier.clearAll();
        ref.invalidate(nodeGroupsProvider);
      }
      if (!mounted) return;
      showSuccessSnackBar(context, l10n.nodedexClearDone);
    } catch (e) {
      AppLogging.nodeDex('Clear NodeDex failed: $e');
      if (!mounted) return;
      showErrorSnackBar(context, l10n.nodedexClearFailed);
    } finally {
      otherRadios.dispose();
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final recordPositions = ref.watch(nodeDexRecordPositionsProvider);

    return GlassScaffold(
      title: l10n.nodedexDataTitle,
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.symmetric(vertical: AppTheme.spacing8),
          sliver: SliverList(
            delegate: SliverChildListDelegate([
              SettingsSectionHeader(title: l10n.nodedexDataRecordingHeading),
              SettingsTile(
                icon: Icons.location_on_outlined,
                title: l10n.nodedexRecordPositionsTitle,
                subtitle: l10n.nodedexRecordPositionsSubtitle,
                crossAxisAlignment: CrossAxisAlignment.start,
                trailing: ThemedSwitch(
                  value: recordPositions.asData?.value ?? false,
                  onChanged: recordPositions.hasValue
                      ? _setRecordPositions
                      : null,
                ),
              ),
              const SizedBox(height: AppTheme.spacing16),
              SettingsSectionHeader(title: l10n.nodedexDataHistoryHeading),
              SettingsTile(
                icon: Icons.history_toggle_off,
                title: l10n.nodedexHistoryLimitsMenu,
                subtitle: l10n.nodedexHistoryLimitsSubtitle,
                trailing: Icon(
                  Icons.chevron_right,
                  color: context.textTertiary,
                ),
                onTap: () {
                  HapticFeedback.selectionClick();
                  confirmNodeDexHistoryLimits(context, ref);
                },
              ),
              const SizedBox(height: AppTheme.spacing16),
              SettingsSectionHeader(title: l10n.nodedexDataBackupHeading),
              SettingsTile(
                icon: Icons.ios_share,
                title: l10n.nodedexExportTitle,
                subtitle: l10n.nodedexExportSubtitle,
                trailing: Icon(
                  Icons.chevron_right,
                  color: context.textTertiary,
                ),
                onTap: () {
                  HapticFeedback.selectionClick();
                  showNodeDexExportSheet(context: context, ref: ref);
                },
              ),
              SettingsTile(
                icon: Icons.file_open_outlined,
                title: l10n.nodedexImportTitle,
                subtitle: l10n.nodedexImportSubtitle,
                trailing: Icon(
                  Icons.chevron_right,
                  color: context.textTertiary,
                ),
                onTap: () {
                  HapticFeedback.selectionClick();
                  startNodeDexImport(context: context, ref: ref);
                },
              ),
              const SizedBox(height: AppTheme.spacing16),
              SettingsSectionHeader(title: l10n.nodedexDataDeleteHeading),
              SettingsTile(
                icon: Icons.location_off_outlined,
                title: l10n.nodedexClearLocationTitle,
                subtitle: l10n.nodedexClearLocationSubtitle,
                trailing: Icon(
                  Icons.chevron_right,
                  color: context.textTertiary,
                ),
                onTap: () {
                  HapticFeedback.selectionClick();
                  _clearLocationHistory();
                },
              ),
              SettingsTile(
                icon: Icons.delete_outline,
                iconColor: AppTheme.errorRed,
                title: l10n.nodedexClearTitle,
                subtitle: l10n.nodedexClearSubtitle,
                trailing: Icon(
                  Icons.chevron_right,
                  color: context.textTertiary,
                ),
                onTap: () {
                  HapticFeedback.selectionClick();
                  _clearNodeDex();
                },
              ),
              const SizedBox(height: AppTheme.spacing32),
            ]),
          ),
        ),
      ],
    );
  }
}
