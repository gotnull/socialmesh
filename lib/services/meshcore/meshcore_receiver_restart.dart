// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

// Applying MeshCore radio settings so the radio keeps receiving.
//
// RadioLib recalibrates an SX126x when its frequency moves by 20 MHz or
// more (SX1262::setFrequency, RADIOLIB_SX126X_CAL_IMG_FREQ_TRIG_MHZ), which
// leaves the chip in standby. The companion firmware's setParams never
// restarts receive afterwards, so the radio hears nothing until it next
// transmits. Its AGC reset restarts receive on a timer without transmitting;
// the interval is a CLI setting (firmware version code 14 and later).

import 'meshcore_radio_tuning.dart';
import 'protocol/meshcore_session.dart';

/// Shortest AGC reset interval the firmware stores, in seconds.
const int kMeshCoreFastAgcResetSecs = MeshCoreRadioTuning.agcStepSecs;

/// How long a radio is given to restart its receiver after a retune: one
/// AGC reset interval at [kMeshCoreFastAgcResetSecs], plus a margin.
const Duration kMeshCoreReceiverRestartWait = Duration(seconds: 5);

/// Whether a move from [fromKhz] to [toKhz] stops the receiver. An unknown
/// starting frequency is treated as one that does.
bool meshCoreRetuneStopsReceiver(int? fromKhz, int toKhz) {
  return fromKhz == null || (toKhz - fromKhz).abs() >= 20000;
}

/// Applies the four LoRa values with the AGC reset switched to its shortest
/// interval, waits for the receiver to restart, then writes [ownAgcSecs]
/// back. Returns false when the radio does not acknowledge a step; the
/// interval may then still be at the short value.
///
/// Requires [MeshCoreSession.supportsCliCommands].
Future<bool> setMeshCoreRadioParamsKeepingReceiver(
  MeshCoreSession session, {
  required int freqKhz,
  required int bandwidthHz,
  required int spreadingFactor,
  required int codingRate,
  required int ownAgcSecs,
  bool? repeat,
}) async {
  final run = session.runCliCommand;
  if (!await MeshCoreRadioTuning.writeAgcResetInterval(
    run,
    kMeshCoreFastAgcResetSecs,
  )) {
    return false;
  }
  final tuned = await session.setRadioParams(
    freqKhz: freqKhz,
    bandwidthHz: bandwidthHz,
    spreadingFactor: spreadingFactor,
    codingRate: codingRate,
    repeat: repeat,
  );
  if (!tuned) return false;
  await Future<void>.delayed(kMeshCoreReceiverRestartWait);
  return MeshCoreRadioTuning.writeAgcResetInterval(run, ownAgcSecs);
}
