// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

// NodeDex export and import.
//
// Export: the entries and groups of the radio in use are encrypted with a
// password the user chooses (NodeDexBackupCodec), written to a temporary
// file, handed to the system share sheet, and the file is deleted after.
//
// Import: the user picks a file; a password-protected export asks for its
// password, an unencrypted export from earlier versions opens directly. The
// preview sheet shows new entries, merges and conflicts, the user picks a
// merge strategy, and groups from the export are added after the entries.
//
// Both start from the NodeDex data screen.

import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/logging.dart';
import '../../../core/safety/lifecycle_mixin.dart';
import '../../../core/theme.dart';
import '../../../core/widgets/app_bottom_sheet.dart';
import '../../../utils/snackbar.dart';
import '../../../utils/text_sanitizer.dart';
import '../models/import_preview.dart';
import '../providers/node_groups_provider.dart';
import '../providers/nodedex_providers.dart';
import '../services/nodedex_backup.dart';
import 'nodedex_backup_password_sheet.dart';

// =============================================================================
// Export Action
// =============================================================================

/// Exports NodeDex for the radio in use to a password-protected file and
/// hands it to the system share sheet.
Future<void> showNodeDexExportSheet({
  required BuildContext context,
  required WidgetRef ref,
}) async {
  // Capture before async.
  final box = context.findRenderObject() as RenderBox?;
  final sharePosition = box != null
      ? box.localToGlobal(Offset.zero) & box.size
      : const Rect.fromLTWH(0, 0, 100, 100);
  final l10n = context.l10n;
  final entries = ref.read(nodeDexProvider).values.toList();

  if (entries.isEmpty) {
    showInfoSnackBar(context, l10n.nodedexExportNothingToExport);
    return;
  }

  final password = await NodeDexBackupPasswordSheet.show(
    context,
    forExport: true,
  );
  if (password == null || !context.mounted) return;

  File? file;
  try {
    final groups = await ref.read(nodeGroupsStoreProvider.future);
    final bytes = await NodeDexBackupCodec.encrypt(
      NodeDexBackup(
        entries: entries,
        groups: await groups.loadGroups(),
        membership: await groups.loadMembership(),
      ),
      password,
    );
    final tempDir = await getTemporaryDirectory();
    final timestamp = DateTime.now().toIso8601String().split('T').first;
    final fileName = 'nodedex_export_$timestamp.json';
    file = File('${tempDir.path}/$fileName');
    await file.writeAsBytes(bytes);

    // Only the file is shared: a text alongside it would be saved as a
    // second file by Save to Files.
    await Share.shareXFiles(
      [XFile(file.path)],
      subject: l10n.nodedexExportShareSubject,
      sharePositionOrigin: sharePosition,
    );
  } catch (e) {
    AppLogging.nodeDex('Export failed: $e');
    if (!context.mounted) return;
    showErrorSnackBar(context, l10n.nodedexExportFailed('$e'));
  } finally {
    if (file != null && await file.exists()) await file.delete();
  }
}

// =============================================================================
// Import Flow Entry Point
// =============================================================================

/// Picks a NodeDex export, asks for its password when it has one, and shows
/// the import preview sheet.
Future<void> startNodeDexImport({
  required BuildContext context,
  required WidgetRef ref,
}) async {
  // Capture before async.
  final navigator = Navigator.of(context);
  final notifier = ref.read(nodeDexProvider.notifier);
  final l10n = context.l10n;

  try {
    final file = await FilePicker.pickFile(
      type: FileType.custom,
      allowedExtensions: ['json'],
    );
    if (file == null) return;
    final bytes = await file.readAsBytes();

    final NodeDexBackup backup;
    switch (NodeDexBackupCodec.inspect(bytes)) {
      case NodeDexBackupKind.unknown:
        if (!context.mounted) return;
        showErrorSnackBar(context, l10n.nodedexImportNotNodeDex);
        return;
      case NodeDexBackupKind.unencrypted:
        backup = NodeDexBackupCodec.readUnencrypted(bytes);
      case NodeDexBackupKind.encrypted:
        if (!context.mounted) return;
        final opened = await _openEncrypted(context, bytes);
        if (opened == null) return;
        backup = opened;
    }

    if (backup.entries.isEmpty) {
      if (!context.mounted) return;
      showInfoSnackBar(context, l10n.nodedexImportNoValidEntries);
      return;
    }

    final preview = await notifier.previewImport(backup.entries);
    if (!navigator.mounted) return;

    await AppBottomSheet.show<void>(
      context: navigator.context,
      child: _ImportPreviewSheet(preview: preview, backup: backup),
    );
  } on NodeDexBackupException catch (e) {
    if (!context.mounted) return;
    showErrorSnackBar(
      context,
      e.error == NodeDexBackupError.unsupported
          ? l10n.nodedexImportUnsupported
          : l10n.nodedexImportNotNodeDex,
    );
  } catch (e) {
    if (!context.mounted) return;
    showErrorSnackBar(context, l10n.nodedexImportFailed('$e'));
  }
}

/// Asks for the password until the export opens or the user cancels.
Future<NodeDexBackup?> _openEncrypted(
  BuildContext context,
  List<int> bytes,
) async {
  final l10n = context.l10n;
  String? error;
  while (context.mounted) {
    final password = await NodeDexBackupPasswordSheet.show(
      context,
      forExport: false,
      errorText: error,
    );
    if (password == null) return null;
    try {
      return await NodeDexBackupCodec.decrypt(bytes, password);
    } on NodeDexBackupException catch (e) {
      if (e.error != NodeDexBackupError.wrongPasswordOrDamaged) rethrow;
      error = l10n.nodedexBackupPasswordWrong;
    }
  }
  return null;
}

// =============================================================================
// Import Preview Sheet
// =============================================================================

class _ImportPreviewSheet extends ConsumerStatefulWidget {
  final ImportPreview preview;
  final NodeDexBackup backup;

  const _ImportPreviewSheet({required this.preview, required this.backup});

  @override
  ConsumerState<_ImportPreviewSheet> createState() =>
      _ImportPreviewSheetState();
}

class _ImportPreviewSheetState extends ConsumerState<_ImportPreviewSheet>
    with LifecycleSafeMixin<_ImportPreviewSheet> {
  MergeStrategy _strategy = MergeStrategy.keepLocal;
  bool _showConflictDetails = false;
  bool _isImporting = false;

  /// Per-entry conflict resolutions (when reviewing individually).
  final Map<int, ConflictResolution> _resolutions = {};

  @override
  Widget build(BuildContext context) {
    final preview = widget.preview;

    if (preview.isEmpty) {
      return _buildEmpty(context);
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Header
        _buildHeader(context),

        const SizedBox(height: AppTheme.spacing16),

        // Summary stats
        _buildSummary(context, preview),

        const SizedBox(height: AppTheme.spacing16),

        // Conflict section (if any)
        if (preview.hasConflicts) ...[
          _buildConflictSection(context, preview),
          const SizedBox(height: AppTheme.spacing16),
        ],

        // Strategy selector
        if (preview.hasConflicts) ...[
          _buildStrategySelector(context),
          const SizedBox(height: AppTheme.spacing16),
        ],

        // Conflict details (expandable)
        if (_showConflictDetails && preview.hasConflicts) ...[
          _buildConflictDetails(context, preview),
          const SizedBox(height: AppTheme.spacing16),
        ],

        // Import button
        _buildImportButton(context, preview),

        const SizedBox(height: AppTheme.spacing8),
      ],
    );
  }

  Widget _buildEmpty(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          Icons.inbox_outlined,
          size: 48,
          color: context.textTertiary.withValues(alpha: 0.4),
        ),
        const SizedBox(height: AppTheme.spacing12),
        Text(
          context.l10n.nodedexImportNothingToImportTitle,
          style: TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w600,
            color: context.textSecondary,
          ),
        ),
        const SizedBox(height: AppTheme.spacing6),
        Text(
          context.l10n.nodedexImportNothingToImportDescription,
          style: TextStyle(fontSize: 13, color: context.textTertiary),
        ),
        const SizedBox(height: AppTheme.spacing20),
      ],
    );
  }

  Widget _buildHeader(BuildContext context) {
    return Row(
      children: [
        Container(
          width: 40,
          height: 40,
          decoration: BoxDecoration(
            color: context.accentColor.withValues(alpha: 0.1),
            shape: BoxShape.circle,
          ),
          child: Icon(
            Icons.file_download_outlined,
            size: 20,
            color: context.accentColor,
          ),
        ),
        const SizedBox(width: AppTheme.spacing14),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                context.l10n.nodedexImportPreviewTitle,
                style: TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                  color: context.textPrimary,
                  fontFamily: AppTheme.fontFamily,
                ),
              ),
              const SizedBox(height: AppTheme.spacing2),
              Text(
                context.l10n.nodedexImportPreviewSubtitle,
                style: TextStyle(fontSize: 12, color: context.textTertiary),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildSummary(BuildContext context, ImportPreview preview) {
    final isDark = context.isDarkMode;

    return Container(
      padding: const EdgeInsets.all(AppTheme.spacing14),
      decoration: BoxDecoration(
        color: (isDark ? Colors.white : Colors.black).withValues(alpha: 0.04),
        borderRadius: BorderRadius.circular(AppTheme.radius14),
        border: Border.all(color: context.border.withValues(alpha: 0.15)),
      ),
      child: Column(
        children: [
          Row(
            children: [
              Expanded(
                child: _SummaryCell(
                  icon: Icons.add_circle_outline,
                  label: context.l10n.nodedexImportSummaryNew,
                  value: context.formatCount(preview.newEntryCount),
                  color: AppTheme.successGreen,
                ),
              ),
              const SizedBox(width: AppTheme.spacing12),
              Expanded(
                child: _SummaryCell(
                  icon: Icons.merge_outlined,
                  label: context.l10n.nodedexImportSummaryMerge,
                  value: context.formatCount(preview.mergeEntryCount),
                  color: AppTheme.primaryBlue,
                ),
              ),
              const SizedBox(width: AppTheme.spacing12),
              Expanded(
                child: _SummaryCell(
                  icon: Icons.warning_amber_outlined,
                  label: context.l10n.nodedexImportSummaryConflicts,
                  value: context.formatCount(preview.conflictCount),
                  color: preview.hasConflicts
                      ? AppTheme.warningYellow
                      : context.textTertiary,
                ),
              ),
            ],
          ),
          const SizedBox(height: AppTheme.spacing10),
          Text(
            context.l10n.nodedexImportEntriesInFile(preview.totalImported),
            style: TextStyle(fontSize: 11, color: context.textTertiary),
          ),
        ],
      ),
    );
  }

  Widget _buildConflictSection(BuildContext context, ImportPreview preview) {
    return Container(
      padding: const EdgeInsets.all(AppTheme.spacing14),
      decoration: BoxDecoration(
        color: AppTheme.warningYellow.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(AppTheme.radius14),
        border: Border.all(
          color: AppTheme.warningYellow.withValues(alpha: 0.2),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.info_outline, size: 16, color: AppTheme.warningYellow),
              const SizedBox(width: AppTheme.spacing8),
              Expanded(
                child: Text(
                  context.l10n.nodedexImportConflictingDataMessage,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: context.textPrimary,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppTheme.spacing8),
          Text(
            _buildConflictSummaryText(preview),
            style: TextStyle(fontSize: 12, color: context.textSecondary),
          ),
          const SizedBox(height: AppTheme.spacing10),
          GestureDetector(
            onTap: () {
              HapticFeedback.selectionClick();
              setState(() => _showConflictDetails = !_showConflictDetails);
            },
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  _showConflictDetails
                      ? context.l10n.nodedexImportHideDetails
                      : context.l10n.nodedexImportShowDetails,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: context.accentColor,
                  ),
                ),
                const SizedBox(width: AppTheme.spacing4),
                Icon(
                  _showConflictDetails ? Icons.expand_less : Icons.expand_more,
                  size: 16,
                  color: context.accentColor,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  String _buildConflictSummaryText(ImportPreview preview) {
    final l10n = context.l10n;
    final parts = <String>[];
    if (preview.socialTagConflictCount > 0) {
      parts.add(
        preview.socialTagConflictCount == 1
            ? l10n.nodedexImportClassificationConflictSingular(
                preview.socialTagConflictCount,
              )
            : l10n.nodedexImportClassificationConflictPlural(
                preview.socialTagConflictCount,
              ),
      );
    }
    if (preview.userNoteConflictCount > 0) {
      parts.add(
        preview.userNoteConflictCount == 1
            ? l10n.nodedexImportNoteConflictSingular(
                preview.userNoteConflictCount,
              )
            : l10n.nodedexImportNoteConflictPlural(
                preview.userNoteConflictCount,
              ),
      );
    }
    if (parts.isEmpty) return l10n.nodedexImportConflictsFallback;
    return l10n.nodedexImportConflictsResolveBelow(parts.join(' and '));
  }

  Widget _buildStrategySelector(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          context.l10n.nodedexImportMergeStrategyLabel,
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: context.textPrimary,
          ),
        ),
        const SizedBox(height: AppTheme.spacing10),
        _StrategyOption(
          icon: Icons.shield_outlined,
          title: context.l10n.nodedexImportStrategyKeepLocalTitle,
          description: context.l10n.nodedexImportStrategyKeepLocalDescription,
          isSelected: _strategy == MergeStrategy.keepLocal,
          onTap: () {
            HapticFeedback.selectionClick();
            setState(() => _strategy = MergeStrategy.keepLocal);
          },
        ),
        const SizedBox(height: AppTheme.spacing8),
        _StrategyOption(
          icon: Icons.file_download_outlined,
          title: context.l10n.nodedexImportStrategyPreferImportTitle,
          description:
              context.l10n.nodedexImportStrategyPreferImportDescription,
          isSelected: _strategy == MergeStrategy.preferImport,
          onTap: () {
            HapticFeedback.selectionClick();
            setState(() => _strategy = MergeStrategy.preferImport);
          },
        ),
        const SizedBox(height: AppTheme.spacing8),
        _StrategyOption(
          icon: Icons.tune_outlined,
          title: context.l10n.nodedexImportStrategyReviewEachTitle,
          description: context.l10n.nodedexImportStrategyReviewEachDescription,
          isSelected: _strategy == MergeStrategy.reviewConflicts,
          onTap: () {
            HapticFeedback.selectionClick();
            setState(() {
              _strategy = MergeStrategy.reviewConflicts;
              _showConflictDetails = true;
            });
          },
        ),
      ],
    );
  }

  Widget _buildConflictDetails(BuildContext context, ImportPreview preview) {
    final conflicting = preview.conflictingEntries;
    if (conflicting.isEmpty) return const SizedBox.shrink();

    final isDark = context.isDarkMode;

    return Container(
      padding: const EdgeInsets.all(AppTheme.spacing14),
      decoration: BoxDecoration(
        color: (isDark ? Colors.white : Colors.black).withValues(alpha: 0.03),
        borderRadius: BorderRadius.circular(AppTheme.radius14),
        border: Border.all(color: context.border.withValues(alpha: 0.12)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            context.l10n.nodedexImportConflictingEntriesLabel,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: context.textPrimary,
            ),
          ),
          const SizedBox(height: AppTheme.spacing10),
          ...conflicting.map(
            (entry) => _ConflictEntryRow(
              entry: entry,
              strategy: _strategy,
              resolution: _resolutions[entry.nodeNum],
              onResolutionChanged: (resolution) {
                setState(() {
                  _resolutions[entry.nodeNum] = resolution;
                });
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildImportButton(BuildContext context, ImportPreview preview) {
    final canImport = !_isImporting && preview.hasChanges;
    final unresolvedCount = _unresolvedConflictCount(preview);
    final needsResolution =
        _strategy == MergeStrategy.reviewConflicts && unresolvedCount > 0;

    return Column(
      children: [
        if (needsResolution)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(
              '${context.formatCount(unresolvedCount)} '
              '${unresolvedCount == 1 ? "conflict" : "conflicts"} '
              'unresolved - using "Keep Local" as default', // lint-allow: hardcoded-string
              style: TextStyle(
                fontSize: 11,
                color: AppTheme.warningYellow,
                fontStyle: FontStyle.italic,
              ),
            ),
          ),
        SizedBox(
          width: double.infinity,
          height: 48,
          child: FilledButton.icon(
            onPressed: canImport ? () => _applyImport(preview) : null,
            icon: _isImporting
                ? SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : const Icon(Icons.file_download_done_outlined),
            label: Text(
              _isImporting
                  ? context.l10n.nodedexImportImportingLabel
                  : preview.totalImported == 1
                  ? context.l10n.nodedexImportButtonLabelSingular(
                      preview.totalImported,
                    )
                  : context.l10n.nodedexImportButtonLabelPlural(
                      preview.totalImported,
                    ),
            ),
            style: FilledButton.styleFrom(
              backgroundColor: context.accentColor,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(AppTheme.radius12),
              ),
            ),
          ),
        ),
      ],
    );
  }

  int _unresolvedConflictCount(ImportPreview preview) {
    if (_strategy != MergeStrategy.reviewConflicts) return 0;
    return preview.conflictingEntries.where((e) {
      final r = _resolutions[e.nodeNum];
      if (r == null) return true;
      // Check if all conflicting fields have been resolved.
      if (e.socialTagConflict != null && r.useSocialTagFromImport == null) {
        return true;
      }
      if (e.userNoteConflict != null && r.useUserNoteFromImport == null) {
        return true;
      }
      return false;
    }).length;
  }

  Future<void> _applyImport(ImportPreview preview) async {
    // Capture before async.
    final notifier = ref.read(nodeDexProvider.notifier);
    final navigator = Navigator.of(context);

    safeSetState(() => _isImporting = true);

    try {
      final count = await notifier.importWithStrategy(
        preview: preview,
        strategy: _strategy,
        resolutions: _resolutions,
      );
      final backup = widget.backup;
      if (backup.groups.isNotEmpty) {
        final groups = await ref.read(nodeGroupsStoreProvider.future);
        await groups.importGroups(
          groups: backup.groups,
          membership: backup.membership,
          nodeNums: ref.read(nodeDexProvider).keys.toSet(),
          nowMs: DateTime.now().millisecondsSinceEpoch,
        );
        ref.invalidate(nodeGroupsProvider);
      }

      if (!mounted) return;

      navigator.pop();

      // Use global snackbar - sheet context is invalidated after pop.
      if (count > 0) {
        showGlobalSuccessSnackBar(
          count == 1
              ? context.l10n.nodedexImportSuccessSingular(count)
              : context.l10n.nodedexImportSuccessPlural(count),
        );
      } else {
        showGlobalInfoSnackBar(context.l10n.nodedexImportNothingNewToImport);
      }
    } catch (e) {
      safeSetState(() => _isImporting = false);
      showErrorSnackBar(context, context.l10n.nodedexImportFailed('$e'));
    }
  }
}

// =============================================================================
// Summary Cell
// =============================================================================

class _SummaryCell extends StatelessWidget {
  final IconData icon;
  final String label;
  final String value;
  final Color color;

  const _SummaryCell({
    required this.icon,
    required this.label,
    required this.value,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Icon(icon, size: 22, color: color),
        const SizedBox(height: AppTheme.spacing6),
        Text(
          value,
          style: TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.w700,
            color: context.textPrimary,
            fontFamily: AppTheme.fontFamily,
          ),
        ),
        const SizedBox(height: AppTheme.spacing2),
        Text(
          label,
          style: TextStyle(fontSize: 11, color: context.textTertiary),
        ),
      ],
    );
  }
}

// =============================================================================
// Strategy Option
// =============================================================================

class _StrategyOption extends StatelessWidget {
  final IconData icon;
  final String title;
  final String description;
  final bool isSelected;
  final VoidCallback onTap;

  const _StrategyOption({
    required this.icon,
    required this.title,
    required this.description,
    required this.isSelected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = context.isDarkMode;
    final accent = context.accentColor;

    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: isSelected
              ? accent.withValues(alpha: 0.08)
              : (isDark ? Colors.white : Colors.black).withValues(alpha: 0.03),
          borderRadius: BorderRadius.circular(AppTheme.radius12),
          border: Border.all(
            color: isSelected
                ? accent.withValues(alpha: 0.3)
                : context.border.withValues(alpha: 0.12),
          ),
        ),
        child: Row(
          children: [
            Icon(
              icon,
              size: 20,
              color: isSelected ? accent : context.textSecondary,
            ),
            const SizedBox(width: AppTheme.spacing12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: isSelected ? accent : context.textPrimary,
                    ),
                  ),
                  const SizedBox(height: AppTheme.spacing2),
                  Text(
                    description,
                    style: TextStyle(fontSize: 11, color: context.textTertiary),
                  ),
                ],
              ),
            ),
            if (isSelected)
              Icon(Icons.check_circle, size: 18, color: accent)
            else
              Icon(
                Icons.radio_button_unchecked,
                size: 18,
                color: context.textTertiary.withValues(alpha: 0.4),
              ),
          ],
        ),
      ),
    );
  }
}

// =============================================================================
// Conflict Entry Row
// =============================================================================

class _ConflictEntryRow extends StatelessWidget {
  final EntryMergePreview entry;
  final MergeStrategy strategy;
  final ConflictResolution? resolution;
  final ValueChanged<ConflictResolution> onResolutionChanged;

  const _ConflictEntryRow({
    required this.entry,
    required this.strategy,
    this.resolution,
    required this.onResolutionChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Node header
          Row(
            children: [
              Icon(
                Icons.hexagon_outlined,
                size: 14,
                color: context.accentColor,
              ),
              const SizedBox(width: AppTheme.spacing6),
              Expanded(
                child: Text(
                  entry.displayName,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: context.textPrimary,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              Text(
                '!${entry.nodeNum.toRadixString(16).toUpperCase().padLeft(4, '0')}',
                style: TextStyle(
                  fontSize: 10,
                  color: context.textTertiary,
                  fontFamily: AppTheme.fontFamily,
                ),
              ),
            ],
          ),

          // Social tag conflict
          if (entry.socialTagConflict != null) ...[
            const SizedBox(height: AppTheme.spacing8),
            _FieldConflictRow(
              label: context.l10n.nodedexImportFieldClassification,
              localValue:
                  entry.socialTagConflict!.localValue?.displayLabel(
                    context.l10n,
                  ) ??
                  context.l10n.nodedexImportNoneValue,
              importedValue:
                  entry.socialTagConflict!.importedValue?.displayLabel(
                    context.l10n,
                  ) ??
                  context.l10n.nodedexImportNoneValue,
              useImport: _resolvedTagChoice,
              canResolve: strategy == MergeStrategy.reviewConflicts,
              onToggle: (useImport) {
                HapticFeedback.selectionClick();
                onResolutionChanged(
                  ConflictResolution(
                    nodeNum: entry.nodeNum,
                    useSocialTagFromImport: useImport,
                    useUserNoteFromImport: resolution?.useUserNoteFromImport,
                  ),
                );
              },
            ),
          ],

          // User note conflict
          if (entry.userNoteConflict != null) ...[
            const SizedBox(height: AppTheme.spacing8),
            _FieldConflictRow(
              label: context.l10n.nodedexImportFieldNote,
              localValue: _truncate(
                entry.userNoteConflict!.localValue ??
                    context.l10n.nodedexImportNoneValue,
                60,
              ),
              importedValue: _truncate(
                entry.userNoteConflict!.importedValue ??
                    context.l10n.nodedexImportNoneValue,
                60,
              ),
              useImport: _resolvedNoteChoice,
              canResolve: strategy == MergeStrategy.reviewConflicts,
              onToggle: (useImport) {
                HapticFeedback.selectionClick();
                onResolutionChanged(
                  ConflictResolution(
                    nodeNum: entry.nodeNum,
                    useSocialTagFromImport: resolution?.useSocialTagFromImport,
                    useUserNoteFromImport: useImport,
                  ),
                );
              },
            ),
          ],

          // Divider between entries
          const Padding(
            padding: EdgeInsets.only(top: 8),
            child: Divider(height: 1),
          ),
        ],
      ),
    );
  }

  bool? get _resolvedTagChoice {
    if (strategy == MergeStrategy.keepLocal) return false;
    if (strategy == MergeStrategy.preferImport) return true;
    return resolution?.useSocialTagFromImport;
  }

  bool? get _resolvedNoteChoice {
    if (strategy == MergeStrategy.keepLocal) return false;
    if (strategy == MergeStrategy.preferImport) return true;
    return resolution?.useUserNoteFromImport;
  }

  String _truncate(String text, int maxLen) => safeSubstring(text, maxLen);
}

// =============================================================================
// Field Conflict Row
// =============================================================================

class _FieldConflictRow extends StatelessWidget {
  final String label;
  final String localValue;
  final String importedValue;
  final bool? useImport;
  final bool canResolve;
  final ValueChanged<bool> onToggle;

  const _FieldConflictRow({
    required this.label,
    required this.localValue,
    required this.importedValue,
    required this.useImport,
    required this.canResolve,
    required this.onToggle,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = context.isDarkMode;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w600,
            color: context.textTertiary,
          ),
        ),
        const SizedBox(height: AppTheme.spacing4),
        Row(
          children: [
            // Local value
            Expanded(
              child: _ConflictValueChip(
                label: context.l10n.nodedexImportLocalLabel,
                value: localValue,
                isSelected: useImport == false,
                color: AppTheme.primaryBlue,
                isDark: isDark,
                onTap: canResolve ? () => onToggle(false) : null,
              ),
            ),
            const SizedBox(width: AppTheme.spacing8),
            Icon(
              Icons.compare_arrows,
              size: 14,
              color: context.textTertiary.withValues(alpha: 0.4),
            ),
            const SizedBox(width: AppTheme.spacing8),
            // Import value
            Expanded(
              child: _ConflictValueChip(
                label: context.l10n.nodedexImportImportLabel,
                value: importedValue,
                isSelected: useImport == true,
                color: AppTheme.warningYellow,
                isDark: isDark,
                onTap: canResolve ? () => onToggle(true) : null,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

// =============================================================================
// Conflict Value Chip
// =============================================================================

class _ConflictValueChip extends StatelessWidget {
  final String label;
  final String value;
  final bool isSelected;
  final Color color;
  final bool isDark;
  final VoidCallback? onTap;

  const _ConflictValueChip({
    required this.label,
    required this.value,
    required this.isSelected,
    required this.color,
    required this.isDark,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: isSelected
              ? color.withValues(alpha: 0.1)
              : (isDark ? Colors.white : Colors.black).withValues(alpha: 0.03),
          borderRadius: BorderRadius.circular(AppTheme.radius10),
          border: Border.all(
            color: isSelected
                ? color.withValues(alpha: 0.4)
                : context.border.withValues(alpha: 0.12),
            width: isSelected ? 1.5 : 1.0,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 9,
                    fontWeight: FontWeight.w700,
                    color: isSelected ? color : context.textTertiary,
                  ),
                ),
                if (isSelected) ...[
                  const Spacer(),
                  Icon(Icons.check, size: 12, color: color),
                ],
              ],
            ),
            const SizedBox(height: AppTheme.spacing3),
            Text(
              value,
              style: TextStyle(
                fontSize: 11,
                color: isSelected ? context.textPrimary : context.textSecondary,
              ),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ),
      ),
    );
  }
}
