// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../../../core/logging.dart';
import '../../../core/meshcore_constants.dart';
import '../../../providers/meshcore_providers.dart';
import '../../../services/meshcore/meshcore_frequency_scan_service.dart';
import '../../../services/meshcore/storage/meshcore_radio_params_store.dart';

/// State of the frequency scan on the connected MeshCore radio.
///
/// The provider lives only while the scan screen watches it. Disposing it
/// ends a running scan, and the service puts the radio's own settings back
/// before it lets go of the session.
class MeshCoreFrequencyScanNotifier
    extends Notifier<MeshCoreFrequencyScanState> {
  MeshCoreFrequencyScanService? _service;
  StreamSubscription<MeshCoreFrequencyScanState>? _states;
  bool _screenKeptOn = false;

  @override
  MeshCoreFrequencyScanState build() {
    ref.onDispose(_release);
    return const MeshCoreFrequencyScanState.idle();
  }

  /// The settings the connected radio reports, as the point a scan returns
  /// to; null while no radio is connected or its settings are not known.
  MeshCoreScanRestorePoint? get _restorePoint {
    final info = ref.read(meshCoreSelfInfoProvider).selfInfo;
    final freqKhz = info?.freqKhz;
    final bandwidthHz = info?.bandwidthHz;
    final spreadingFactor = info?.spreadingFactor;
    final codingRate = info?.codingRate;
    if (freqKhz == null ||
        bandwidthHz == null ||
        spreadingFactor == null ||
        codingRate == null) {
      return null;
    }
    return MeshCoreScanRestorePoint(
      freqKhz: freqKhz,
      bandwidthHz: bandwidthHz,
      spreadingFactor: spreadingFactor,
      codingRate: codingRate,
      repeat: ref.read(meshCoreSessionProvider)?.deviceInfo?.clientRepeat,
    );
  }

  /// Start scanning [presets]. Returns false, and does nothing, when no
  /// radio is connected or its own settings are not known yet.
  bool start({
    required List<MeshCoreRegionPreset> presets,
    required Duration listenTime,
  }) {
    if (state.isRunning || presets.isEmpty) return false;
    final session = ref.read(meshCoreSessionProvider);
    final nodeKey = ref.read(meshDeviceInfoProvider)?.nodeId;
    final original = _restorePoint;
    if (session == null ||
        nodeKey == null ||
        nodeKey.isEmpty ||
        original == null) {
      return false;
    }

    _release();
    final service = MeshCoreFrequencyScanService(
      session: session,
      store: MeshCoreRadioParamsStore(),
      nodeKey: nodeKey,
    );
    _service = service;
    _states = service.states.listen((next) {
      if (next.isRunning != _screenKeptOn) _keepScreenOn(next.isRunning);
      state = next;
    });
    unawaited(
      service.run(presets: presets, listenTime: listenTime, original: original),
    );
    return true;
  }

  void stop() => _service?.stop();

  Future<void> retryRestore() async => _service?.retryRestore();

  /// Return to the idle state after a scan has ended.
  void reset() {
    if (state.isRunning) return;
    state = const MeshCoreFrequencyScanState.idle();
  }

  // A scan's timers stop while the phone is locked, so the screen stays on
  // for as long as the radio is off its own settings.
  void _keepScreenOn(bool on) {
    _screenKeptOn = on;
    unawaited(
      WakelockPlus.toggle(enable: on).catchError((Object e) {
        AppLogging.meshcore(
          'event=scan.wakelock_failed enable=$on error=${e.runtimeType}',
          error: true,
        );
      }),
    );
  }

  void _release() {
    if (_screenKeptOn) _keepScreenOn(false);
    unawaited(_states?.cancel());
    _states = null;
    unawaited(_service?.dispose());
    _service = null;
  }
}

final meshCoreFrequencyScanProvider =
    NotifierProvider.autoDispose<
      MeshCoreFrequencyScanNotifier,
      MeshCoreFrequencyScanState
    >(MeshCoreFrequencyScanNotifier.new);
