// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/meshcore_constants.dart';
import '../../../core/safety/lifecycle_mixin.dart';
import '../../../core/theme.dart';
import '../../../core/widgets/bottom_action_bar.dart';
import '../../../core/widgets/chip_selector.dart';
import '../../../core/widgets/glass_scaffold.dart';
import '../../../core/widgets/primary_gradient_button.dart';
import '../../../core/widgets/settings_primitives.dart';
import '../../../core/widgets/status_banner.dart';
import '../../../l10n/app_localizations.dart';
import '../../../providers/meshcore_providers.dart';
import '../../../services/meshcore/meshcore_frequency_scan_service.dart';
import '../../../services/meshcore/meshcore_receiver_restart.dart';
import '../../../utils/snackbar.dart';
import '../providers/meshcore_frequency_scan_provider.dart';
import '../widgets/meshcore_radio_settings_sheet.dart';
import '../widgets/meshcore_region_preset_label.dart';

/// Steps the connected MeshCore radio through chosen region presets and
/// lists the packets heard on each.
///
/// Leaving the screen ends a running scan: the scan provider is disposed
/// with it and the radio's own settings are put back.
class MeshCoreFrequencyScanScreen extends ConsumerStatefulWidget {
  const MeshCoreFrequencyScanScreen({super.key});

  @override
  ConsumerState<MeshCoreFrequencyScanScreen> createState() =>
      _MeshCoreFrequencyScanScreenState();
}

class _MeshCoreFrequencyScanScreenState
    extends ConsumerState<MeshCoreFrequencyScanScreen>
    with LifecycleSafeMixin {
  // A repeater in range adverts every two minutes on default settings, so
  // two minutes is the shortest time that finds a quiet one.
  static const List<Duration> _listenTimes = [
    Duration(seconds: 30),
    Duration(minutes: 1),
    Duration(minutes: 2),
    Duration(minutes: 5),
  ];

  // One row per radio setting: presets with the same setting are scanned
  // once and selected together.
  static final List<List<MeshCoreRegionPreset>> _settings =
      groupMeshCoreScanPresets(kMeshCoreRegionPresets);

  Duration _listenTime = const Duration(minutes: 2);
  final Set<String> _selected = {
    for (final preset in kMeshCoreRegionPresets) preset.id,
  };

  final GlobalKey _listeningRowKey = GlobalKey();

  int _listeningIndex(MeshCoreFrequencyScanState? scan) {
    if (scan == null) return -1;
    return scan.steps.indexWhere(
      (step) => step.status == MeshCoreScanStepStatus.listening,
    );
  }

  String _listenTimeLabel(AppLocalizations l10n, Duration time) {
    return time < const Duration(minutes: 1)
        ? l10n.meshcoreRadioStatsDurationSeconds(time.inSeconds)
        : l10n.meshcoreFrequencyScanMinutes(time.inMinutes);
  }

  // The names of every preset that shares a setting, so the row answers
  // which regions it covers.
  String _settingLabel(
    AppLocalizations l10n,
    List<MeshCoreRegionPreset> presets,
  ) {
    return presets.map((p) => meshCoreRegionPresetLabel(l10n, p)).join(', ');
  }

  void _toggleSetting(List<MeshCoreRegionPreset> presets) {
    HapticFeedback.selectionClick();
    final ids = [for (final preset in presets) preset.id];
    setState(() {
      if (_selected.contains(ids.first)) {
        _selected.removeAll(ids);
      } else {
        _selected.addAll(ids);
      }
    });
  }

  void _start() {
    HapticFeedback.lightImpact();
    final connected = ref.read(meshCoreSessionProvider) != null;
    final started = ref
        .read(meshCoreFrequencyScanProvider.notifier)
        .start(
          presets: [
            for (final preset in kMeshCoreRegionPresets)
              if (_selected.contains(preset.id)) preset,
          ],
          listenTime: _listenTime,
        );
    if (started) return;
    final l10n = context.l10n;
    showErrorSnackBar(
      context,
      connected
          ? l10n.meshcoreRadioSettingsWaitingForRadio
          : l10n.meshcoreNotConnectedToDevice,
    );
  }

  void _stop() {
    HapticFeedback.lightImpact();
    ref.read(meshCoreFrequencyScanProvider.notifier).stop();
  }

  void _reset() {
    HapticFeedback.lightImpact();
    ref.read(meshCoreFrequencyScanProvider.notifier).reset();
  }

  void _retryRestore() {
    HapticFeedback.lightImpact();
    ref.read(meshCoreFrequencyScanProvider.notifier).retryRestore();
  }

  void _openPreset(MeshCoreRegionPreset preset) {
    HapticFeedback.lightImpact();
    showMeshCoreRadioSettingsSheet(
      context: context,
      currentSelfInfo: ref.read(meshCoreSelfInfoProvider).selfInfo,
      initialPreset: preset,
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scan = ref.watch(meshCoreFrequencyScanProvider);
    final idle = scan.phase == MeshCoreScanPhase.idle;

    // The list is longer than the screen, so it follows the preset the
    // radio is listening on.
    ref.listen(meshCoreFrequencyScanProvider, (previous, next) {
      if (_listeningIndex(previous) == _listeningIndex(next)) return;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final row = _listeningRowKey.currentContext;
        if (!mounted || row == null) return;
        Scrollable.ensureVisible(
          row,
          alignment: 0.5,
          duration: const Duration(milliseconds: 300),
        );
      });
    });

    return GlassScaffold(
      title: l10n.meshcoreFrequencyScanTitle,
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.symmetric(vertical: AppTheme.spacing8),
          sliver: SliverList.list(
            children: idle ? _setup(l10n) : _progress(l10n, scan),
          ),
        ),
      ],
      bottomNavigationBar: BottomActionBar(child: _action(l10n, scan)),
    );
  }

  Widget _action(AppLocalizations l10n, MeshCoreFrequencyScanState scan) {
    return switch (scan.phase) {
      MeshCoreScanPhase.idle => PrimaryGradientButton(
        label: l10n.meshcoreFrequencyScanStart,
        enabled: _selected.isNotEmpty,
        onPressed: _start,
      ),
      MeshCoreScanPhase.scanning => PrimaryGradientButton(
        label: l10n.meshcoreFrequencyScanStop,
        onPressed: _stop,
      ),
      MeshCoreScanPhase.restoring => PrimaryGradientButton(
        label: l10n.meshcoreFrequencyScanStop,
        isLoading: true,
        onPressed: _stop,
      ),
      MeshCoreScanPhase.completed ||
      MeshCoreScanPhase.stopped ||
      MeshCoreScanPhase.failed ||
      MeshCoreScanPhase.restoreFailed => PrimaryGradientButton(
        label: l10n.meshcoreFrequencyScanNew,
        onPressed: _reset,
      ),
    };
  }

  List<Widget> _setup(AppLocalizations l10n) {
    final perPreset = kMeshCoreReceiverRestartWait + _listenTime;
    final settings = _settings.where((s) => _selected.contains(s.first.id));
    final totalSeconds = settings.length * perPreset.inSeconds;
    final accent = context.accentColor;
    return [
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: AppTheme.spacing16),
        child: StatusBanner.info(title: l10n.meshcoreFrequencyScanNotice),
      ),
      SettingsSectionHeader(title: l10n.meshcoreFrequencyScanListenTimeHeader),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: AppTheme.spacing16),
        child: ChipSelector<Duration>(
          value: _listenTime,
          options: [
            for (final time in _listenTimes)
              ChipOption(
                value: time,
                label: _listenTimeLabel(l10n, time),
                color: accent,
              ),
          ],
          onChanged: (time) {
            HapticFeedback.selectionClick();
            setState(() => _listenTime = time);
          },
        ),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(
          AppTheme.spacing16,
          AppTheme.spacing8,
          AppTheme.spacing16,
          0,
        ),
        child: Text(
          l10n.meshcoreFrequencyScanEstimatedTotal((totalSeconds / 60).ceil()),
          textAlign: TextAlign.center,
          style: context.bodySmallStyle?.copyWith(color: context.textSecondary),
        ),
      ),
      SettingsSectionHeader(title: l10n.meshcoreFrequencyScanPresetsHeader),
      _PresetCard(
        rows: [
          for (final presets in _settings)
            _PresetRow(
              label: _settingLabel(l10n, presets),
              summary: meshCoreRegionPresetSummary(presets.first),
              onTap: () => _toggleSetting(presets),
              trailing: Checkbox(
                value: _selected.contains(presets.first.id),
                onChanged: (_) => _toggleSetting(presets),
              ),
            ),
        ],
      ),
    ];
  }

  List<Widget> _progress(
    AppLocalizations l10n,
    MeshCoreFrequencyScanState scan,
  ) {
    final ended = !scan.isRunning;
    final done = [
      for (final step in scan.steps)
        if (step.status == MeshCoreScanStepStatus.done) step,
    ];
    // While it runs the list keeps scan order; once it has ended only the
    // presets that were listened to in full remain, busiest first.
    final steps = ended
        ? (done..sort((a, b) => b.packets.compareTo(a.packets)))
        : scan.steps;

    const banner = EdgeInsets.fromLTRB(
      AppTheme.spacing16,
      0,
      AppTheme.spacing16,
      AppTheme.spacing8,
    );
    return [
      if (scan.phase == MeshCoreScanPhase.scanning)
        SettingsSectionHeader(
          title: l10n.meshcoreFrequencyScanProgress(
            math.min(done.length + 1, scan.steps.length),
            scan.steps.length,
          ),
        ),
      if (scan.phase == MeshCoreScanPhase.restoring)
        Padding(
          padding: banner,
          child: StatusBanner.info(
            title: l10n.meshcoreFrequencyScanRestoring,
            isLoading: true,
          ),
        ),
      if (scan.phase == MeshCoreScanPhase.failed)
        Padding(
          padding: banner,
          child: StatusBanner.error(
            title: l10n.meshcoreFrequencyScanCountsUnavailable,
          ),
        ),
      if (scan.phase == MeshCoreScanPhase.restoreFailed)
        Padding(
          padding: banner,
          child: StatusBanner.error(
            title: l10n.meshcoreFrequencyScanRestoreUnconfirmed,
            trailing: TextButton(
              onPressed: _retryRestore,
              child: Text(l10n.commonRetry),
            ),
          ),
        ),
      if (steps.isNotEmpty)
        _PresetCard(
          rows: [
            for (final step in steps)
              _PresetRow(
                key: step.status == MeshCoreScanStepStatus.listening
                    ? _listeningRowKey
                    : null,
                label: _settingLabel(l10n, step.presets),
                summary: meshCoreRegionPresetSummary(step.preset),
                listeningFor: step.status == MeshCoreScanStepStatus.listening
                    ? scan.stepDuration
                    : null,
                onTap: ended && step.packets > 0
                    ? () => _openPreset(step.preset)
                    : null,
                trailing: _StepResult(step: step, opens: ended),
              ),
          ],
        ),
    ];
  }
}

/// Grouped card of preset rows separated by dividers.
class _PresetCard extends StatelessWidget {
  const _PresetCard({required this.rows});

  final List<Widget> rows;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: AppTheme.spacing16),
      child: Material(
        color: context.card,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppTheme.radius12),
          side: BorderSide(color: context.border),
        ),
        child: Column(
          children: [
            for (var i = 0; i < rows.length; i++) ...[
              if (i > 0) Divider(height: 1, color: context.border),
              rows[i],
            ],
          ],
        ),
      ),
    );
  }
}

class _PresetRow extends StatelessWidget {
  const _PresetRow({
    super.key,
    required this.label,
    required this.summary,
    required this.trailing,
    required this.onTap,
    this.listeningFor,
  });

  final String label;
  final String summary;
  final Widget trailing;
  final VoidCallback? onTap;

  /// The listening time of the preset the radio is tuned to; null for every
  /// other row. The row then carries a bar that fills over that time, so a
  /// scan that hears nothing still visibly advances.
  final Duration? listeningFor;

  @override
  Widget build(BuildContext context) {
    final listeningFor = this.listeningFor;
    // Each row is its own accessibility element; without the container the
    // rows of a result list merge into one and the one that opens Radio
    // Settings cannot be reached on its own.
    return Semantics(
      container: true,
      child: InkWell(
        onTap: onTap,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: AppTheme.spacing16,
                vertical: AppTheme.spacing12,
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(label, style: context.titleSmallStyle),
                        const SizedBox(height: AppTheme.spacing2),
                        Text(summary, style: context.bodySmallStyle),
                      ],
                    ),
                  ),
                  const SizedBox(width: AppTheme.spacing12),
                  trailing,
                ],
              ),
            ),
            if (listeningFor != null)
              TweenAnimationBuilder<double>(
                // Keyed by preset so the bar starts again from empty when the
                // listening row moves on.
                key: ValueKey(label),
                tween: Tween(begin: 0, end: 1),
                duration: listeningFor,
                builder: (context, elapsed, _) => LinearProgressIndicator(
                  value: elapsed,
                  minHeight: AppTheme.spacing2,
                  color: context.accentColor,
                  backgroundColor: context.border,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// What one preset has to show: nothing while it waits, its live count
/// while the radio listens on it, and its final count afterwards.
class _StepResult extends StatelessWidget {
  const _StepResult({required this.step, required this.opens});

  final MeshCoreScanStep step;

  /// Whether a preset with traffic opens Radio Settings when tapped.
  final bool opens;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final packets = Text(
      l10n.meshcoreFrequencyScanPackets(step.packets),
      style: context.titleSmallStyle?.copyWith(
        color: step.packets > 0 ? context.textPrimary : context.textTertiary,
      ),
    );
    return switch (step.status) {
      MeshCoreScanStepStatus.pending => const SizedBox.shrink(),
      MeshCoreScanStepStatus.listening => Column(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Text(
            l10n.meshcoreFrequencyScanListening,
            style: context.bodySmallStyle?.copyWith(color: context.accentColor),
          ),
          packets,
        ],
      ),
      MeshCoreScanStepStatus.done => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          packets,
          if (opens && step.packets > 0)
            Icon(Icons.chevron_right, color: context.textTertiary),
        ],
      ),
    };
  }
}
