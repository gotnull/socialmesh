// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

// Frequency scan for a MeshCore companion radio.
//
// The radio is retuned to each chosen region preset in turn, left to
// listen, and the packets it received there are read from its cumulative
// counters. Its own settings are put back when the scan ends for any
// reason.
//
// Invariants:
// - The scan only listens. Transmit power is never changed and client
//   repeat is sent as off with every retune, so the radio does not
//   retransmit what it hears on a setting that is not its own.
// - A retune that moves the frequency a long way leaves the radio's
//   receiver stopped until it next transmits, and the scan never transmits.
//   The firmware's AGC reset restarts the receiver on a timer, so the scan
//   switches it to its shortest interval before the first retune, waits
//   one interval after every retune (the restore included), and puts the
//   radio's own interval back last. Radios without CLI commands cannot set
//   the interval and are not scanned.
// - The firmware saves each retune, so the settings to restore are saved
//   on the phone before the first one and cleared only after the radio
//   has acknowledged them again. `restorePending` undoes a scan that was
//   cut short, on the next connection.
// - One scan per call. Nothing here schedules or repeats a scan.

import 'dart:async';

import 'package:clock/clock.dart';

import '../../core/logging.dart';
import '../../core/meshcore_constants.dart';
import 'meshcore_radio_tuning.dart';
import 'meshcore_receiver_restart.dart';
import 'protocol/meshcore_session.dart';
import 'storage/meshcore_radio_params_store.dart';

/// Where a frequency scan is in its life.
enum MeshCoreScanPhase {
  /// No scan has run.
  idle,

  /// Stepping through presets.
  scanning,

  /// Putting the radio's own settings back.
  restoring,

  /// Every preset was scanned and the radio is back on its own settings.
  completed,

  /// Stopped on request; the radio is back on its own settings.
  stopped,

  /// The radio stopped answering or does not report packet counts. Its own
  /// settings were never changed, or have been put back.
  failed,

  /// The radio did not acknowledge its own settings. The restore point
  /// stays saved.
  restoreFailed,
}

/// Progress of one preset within a scan.
enum MeshCoreScanStepStatus { pending, listening, done }

/// One radio setting in a scan and what was heard on it.
class MeshCoreScanStep {
  /// The presets that share this setting, in preset list order; see
  /// [groupMeshCoreScanPresets].
  final List<MeshCoreRegionPreset> presets;
  final MeshCoreScanStepStatus status;

  /// Packets the radio received on this setting so far.
  final int packets;

  const MeshCoreScanStep({
    required this.presets,
    this.status = MeshCoreScanStepStatus.pending,
    this.packets = 0,
  });

  /// The preset the radio is tuned with.
  MeshCoreRegionPreset get preset => presets.first;

  MeshCoreScanStep _with({MeshCoreScanStepStatus? status, int? packets}) {
    return MeshCoreScanStep(
      presets: presets,
      status: status ?? this.status,
      packets: packets ?? this.packets,
    );
  }
}

/// [presets] grouped by the setting a scan tunes the radio to: frequency,
/// bandwidth, spreading factor and coding rate. Groups keep the order of
/// their first preset, and presets keep their order within a group.
///
/// Presets that differ only in transmit power share a group, because the
/// scan never transmits; listening on the same setting twice would only
/// split one setting's traffic across two rows.
List<List<MeshCoreRegionPreset>> groupMeshCoreScanPresets(
  Iterable<MeshCoreRegionPreset> presets,
) {
  final groups = <(int, int, int, int), List<MeshCoreRegionPreset>>{};
  for (final preset in presets) {
    final setting = (
      (preset.frequencyMHz * 1000).round(),
      (preset.bandwidthKhz * 1000).round(),
      preset.spreadingFactor,
      preset.codingRate,
    );
    (groups[setting] ??= []).add(preset);
  }
  return groups.values.toList();
}

/// Snapshot of a frequency scan.
class MeshCoreFrequencyScanState {
  final MeshCoreScanPhase phase;

  /// The chosen presets in scan order.
  final List<MeshCoreScanStep> steps;

  /// How long the radio spends on each preset: the wait for its receiver
  /// to restart plus the listening time.
  final Duration stepDuration;

  const MeshCoreFrequencyScanState({
    required this.phase,
    required this.steps,
    this.stepDuration = Duration.zero,
  });

  const MeshCoreFrequencyScanState.idle()
    : phase = MeshCoreScanPhase.idle,
      steps = const [],
      stepDuration = Duration.zero;

  /// True while the radio is off its own settings or returning to them.
  bool get isRunning =>
      phase == MeshCoreScanPhase.scanning ||
      phase == MeshCoreScanPhase.restoring;
}

/// Runs a frequency scan over one [MeshCoreSession].
class MeshCoreFrequencyScanService {
  MeshCoreFrequencyScanService({
    required this._session,
    required this._store,
    required this._nodeKey,
  });

  /// How often the packet count is re-read while listening on a preset.
  static const Duration pollInterval = Duration(seconds: 5);

  // The session answers one stats request at a time and returns null to a
  // second caller, so every reading is asked for again. Other screens poll
  // stats on whole-second timers, and so does the scan, so a single attempt
  // can land on their request at every poll of a preset; a retry delay that
  // is not a divisor of a second cannot stay in step with them.
  static const int _readAttempts = 6;
  static const Duration _readRetryDelay = Duration(milliseconds: 350);
  static const int _restoreAttempts = 3;

  final MeshCoreSession _session;
  final MeshCoreRadioParamsStore _store;
  final String _nodeKey;

  final StreamController<MeshCoreFrequencyScanState> _controller =
      StreamController<MeshCoreFrequencyScanState>.broadcast();
  MeshCoreFrequencyScanState _state = const MeshCoreFrequencyScanState.idle();
  Duration _stepDuration = Duration.zero;

  bool _running = false;
  bool _stopRequested = false;
  bool _disposed = false;
  Timer? _sleepTimer;
  Completer<void>? _sleeper;

  Stream<MeshCoreFrequencyScanState> get states => _controller.stream;
  MeshCoreFrequencyScanState get state => _state;

  /// Scan [presets] in order, listening once on each setting they cover
  /// for [listenTime], then put [original] back. Completes when the radio
  /// has been restored or the restore has failed.
  Future<void> run({
    required List<MeshCoreRegionPreset> presets,
    required Duration listenTime,
    required MeshCoreScanRestorePoint original,
  }) async {
    if (_running || _disposed || presets.isEmpty) return;
    _running = true;
    _stopRequested = false;
    _stepDuration = kMeshCoreReceiverRestartWait + listenTime;

    final steps = [
      for (final group in groupMeshCoreScanPresets(presets))
        MeshCoreScanStep(presets: group),
    ];
    _emit(MeshCoreScanPhase.scanning, steps);
    AppLogging.meshcore(
      'event=scan.started presets=${presets.length} steps=${steps.length} '
      'listen_s=${listenTime.inSeconds}',
    );

    var failed = false;
    MeshCoreScanRestorePoint? point;
    try {
      // A radio that cannot report packet counts, or whose receiver the
      // scan could not restart, is found out before it is retuned.
      final ownAgc = await _readOwnAgcInterval();
      if (ownAgc == null) {
        failed = true;
      } else {
        point = original.withAgcResetInterval(ownAgc);
        await _store.saveScanRestorePoint(_nodeKey, point);
        try {
          final resetting = await MeshCoreRadioTuning.writeAgcResetInterval(
            _session.runCliCommand,
            kMeshCoreFastAgcResetSecs,
          );
          if (!resetting) failed = true;
          for (var i = 0; !failed && i < steps.length && !_stopRequested; i++) {
            final heard = await _listen(steps, i, listenTime, point);
            if (heard == null) failed = true;
          }
        } on Object catch (e) {
          // Whatever ends the stepping, the restore below still runs.
          AppLogging.meshcore(
            'event=scan.step_error error=${e.runtimeType}',
            error: true,
          );
          failed = true;
        }
      }

      if (point != null) {
        _emit(MeshCoreScanPhase.restoring, steps);
        final restored = await _restore(_session, point);
        if (!restored) {
          AppLogging.meshcore('event=scan.restore_failed', error: true);
          _emit(MeshCoreScanPhase.restoreFailed, steps);
          return;
        }
        await _store.clearScanRestorePoint(_nodeKey);
      }

      final phase = failed
          ? MeshCoreScanPhase.failed
          : _stopRequested
          ? MeshCoreScanPhase.stopped
          : MeshCoreScanPhase.completed;
      AppLogging.meshcore('event=scan.ended phase=${phase.name}');
      _emit(phase, steps);
    } finally {
      _running = false;
      if (_disposed) await _controller.close();
    }
  }

  /// Ask a running scan to end. The radio is restored before [run]
  /// completes.
  void stop() {
    _stopRequested = true;
    _sleepTimer?.cancel();
    final sleeper = _sleeper;
    if (sleeper != null && !sleeper.isCompleted) sleeper.complete();
  }

  /// Try the restore again after [MeshCoreScanPhase.restoreFailed].
  Future<void> retryRestore() async {
    if (_running || _disposed) return;
    if (_state.phase != MeshCoreScanPhase.restoreFailed) return;
    final point = await _store.loadScanRestorePoint(_nodeKey);
    if (point == null) return;
    _running = true;
    final steps = _state.steps;
    try {
      _emit(MeshCoreScanPhase.restoring, steps);
      final restored = await _restore(_session, point);
      if (restored) await _store.clearScanRestorePoint(_nodeKey);
      _emit(
        restored ? MeshCoreScanPhase.stopped : MeshCoreScanPhase.restoreFailed,
        steps,
      );
    } finally {
      _running = false;
      if (_disposed) await _controller.close();
    }
  }

  /// Stop any scan in progress and release the state stream once the
  /// radio has been restored.
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    stop();
    if (!_running) await _controller.close();
  }

  /// Put back the settings of a scan on [nodeKey] that never finished.
  /// Returns true when a restore point existed and the radio accepted it.
  static Future<bool> restorePending({
    required MeshCoreSession session,
    required MeshCoreRadioParamsStore store,
    required String nodeKey,
  }) async {
    final point = await store.loadScanRestorePoint(nodeKey);
    if (point == null) return false;
    final restored = await _restore(session, point);
    AppLogging.meshcore(
      'event=scan.pending_restore.${restored ? "succeeded" : "failed"}',
      error: !restored,
    );
    if (restored) await store.clearScanRestorePoint(nodeKey);
    return restored;
  }

  // The radio's own AGC reset interval, read only once its packet counts
  // are known to be readable; null when either is not.
  Future<int?> _readOwnAgcInterval() async {
    if (!_session.supportsCliCommands) return null;
    if (await _readReceived() == null) return null;
    return MeshCoreRadioTuning.readAgcResetInterval(_session.runCliCommand);
  }

  // Retunes to step [index], listens, and returns the packets heard; null
  // when the radio stops answering. A stop request ends the step early and
  // leaves it pending.
  Future<int?> _listen(
    List<MeshCoreScanStep> steps,
    int index,
    Duration listenTime,
    MeshCoreScanRestorePoint original,
  ) async {
    final preset = steps[index].preset;
    steps[index] = steps[index]._with(status: MeshCoreScanStepStatus.listening);
    _emit(MeshCoreScanPhase.scanning, steps);

    int stopped() {
      steps[index] = steps[index]._with(
        status: MeshCoreScanStepStatus.pending,
        packets: 0,
      );
      return 0;
    }

    final tuned = await _session.setRadioParams(
      freqKhz: (preset.frequencyMHz * 1000).round(),
      bandwidthHz: (preset.bandwidthKhz * 1000).round(),
      spreadingFactor: preset.spreadingFactor,
      codingRate: preset.codingRate,
      repeat: original.repeat == null ? null : false,
    );
    if (!tuned) return null;
    await _sleep(kMeshCoreReceiverRestartWait);
    if (_stopRequested) return stopped();
    final start = await _readReceived();
    if (start == null) return null;

    // Elapsed time is measured, not summed from the sleeps, so slow
    // replies from the radio do not stretch the listening time.
    final listening = clock.stopwatch()..start();
    var heard = 0;
    while (listening.elapsed < listenTime) {
      final remaining = listenTime - listening.elapsed;
      await _sleep(remaining < pollInterval ? remaining : pollInterval);
      if (_stopRequested) return stopped();
      final last = listening.elapsed >= listenTime;
      final now = await _readReceived();
      if (now == null) {
        if (last) return null;
        continue;
      }
      // A count below the first reading means the radio restarted.
      if (now < start) return null;
      heard = now - start;
      steps[index] = steps[index]._with(packets: heard);
      _emit(MeshCoreScanPhase.scanning, steps);
    }

    steps[index] = steps[index]._with(status: MeshCoreScanStepStatus.done);
    _emit(MeshCoreScanPhase.scanning, steps);
    AppLogging.meshcore('event=scan.step preset=${preset.id} packets=$heard');
    return heard;
  }

  Future<int?> _readReceived() async {
    for (var attempt = 0; attempt < _readAttempts; attempt++) {
      if (attempt > 0) await Future<void>.delayed(_readRetryDelay);
      final stats = await _session.getPacketsStats();
      if (stats != null) return stats.packetsReceived;
    }
    return null;
  }

  // Returns the radio to [point]. With CLI commands available the AGC
  // reset keeps the receiver running across the retune and the radio's own
  // interval goes back last.
  static Future<bool> _restore(
    MeshCoreSession session,
    MeshCoreScanRestorePoint point,
  ) async {
    final ownAgc = session.supportsCliCommands
        ? point.agcResetIntervalSecs
        : null;
    for (var attempt = 0; attempt < _restoreAttempts; attempt++) {
      try {
        final restored = ownAgc == null
            ? await session.setRadioParams(
                freqKhz: point.freqKhz,
                bandwidthHz: point.bandwidthHz,
                spreadingFactor: point.spreadingFactor,
                codingRate: point.codingRate,
                repeat: point.repeat,
              )
            : await setMeshCoreRadioParamsKeepingReceiver(
                session,
                freqKhz: point.freqKhz,
                bandwidthHz: point.bandwidthHz,
                spreadingFactor: point.spreadingFactor,
                codingRate: point.codingRate,
                repeat: point.repeat,
                ownAgcSecs: ownAgc,
              );
        if (restored) return true;
      } on Object catch (e) {
        AppLogging.meshcore(
          'event=scan.restore_error error=${e.runtimeType}',
          error: true,
        );
      }
    }
    return false;
  }

  Future<void> _sleep(Duration duration) {
    final sleeper = Completer<void>();
    _sleeper = sleeper;
    _sleepTimer = Timer(duration, () {
      if (!sleeper.isCompleted) sleeper.complete();
    });
    return sleeper.future;
  }

  void _emit(MeshCoreScanPhase phase, List<MeshCoreScanStep> steps) {
    _state = MeshCoreFrequencyScanState(
      phase: phase,
      steps: List.unmodifiable(steps),
      stepDuration: _stepDuration,
    );
    if (!_controller.isClosed) _controller.add(_state);
  }
}
