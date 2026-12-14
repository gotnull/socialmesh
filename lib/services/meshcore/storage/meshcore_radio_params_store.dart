// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

// Persistence for the last-applied MeshCore radio parameters per node.
//
// Why this exists: SELF_INFO does not carry frequency or bandwidth. After
// the user applies a Radio Settings change via the in-app sheet, those
// two fields cannot be re-read from the device. Without client-side
// persistence the sheet would re-open showing empty / default values,
// giving the user no way to verify what they previously applied.
//
// Storage: SharedPreferences, keyed by the device's public-key hex
// prefix so two radios don't share a single persisted value. JSON-
// encoded so the schema can grow without a migration.

import 'dart:async';
import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/logging.dart';

/// Snapshot of the last radio params the user successfully applied to a
/// MeshCore device.
///
/// Field semantics mirror the wire format used by [setRadioParams]:
/// - [freqKhz] is u32 LE in kHz (e.g. `869618` = 869.618 MHz).
/// - [bandwidthHz] is u32 LE in Hz (e.g. `62500` = 62.5 kHz).
/// - [spreadingFactor] is 5..12.
/// - [codingRate] is 5..8.
/// - [txPowerDbm] is int8 dBm.
class MeshCoreRadioParams {
  final int freqKhz;
  final int bandwidthHz;
  final int spreadingFactor;
  final int codingRate;
  final int txPowerDbm;

  const MeshCoreRadioParams({
    required this.freqKhz,
    required this.bandwidthHz,
    required this.spreadingFactor,
    required this.codingRate,
    required this.txPowerDbm,
  });

  Map<String, dynamic> toJson() => {
    'freqKhz': freqKhz,
    'bandwidthHz': bandwidthHz,
    'spreadingFactor': spreadingFactor,
    'codingRate': codingRate,
    'txPowerDbm': txPowerDbm,
  };

  factory MeshCoreRadioParams.fromJson(Map<String, dynamic> json) {
    return MeshCoreRadioParams(
      freqKhz: json['freqKhz'] as int,
      bandwidthHz: json['bandwidthHz'] as int,
      spreadingFactor: json['spreadingFactor'] as int,
      codingRate: json['codingRate'] as int,
      txPowerDbm: json['txPowerDbm'] as int,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is MeshCoreRadioParams &&
          freqKhz == other.freqKhz &&
          bandwidthHz == other.bandwidthHz &&
          spreadingFactor == other.spreadingFactor &&
          codingRate == other.codingRate &&
          txPowerDbm == other.txPowerDbm;

  @override
  int get hashCode => Object.hash(
    freqKhz,
    bandwidthHz,
    spreadingFactor,
    codingRate,
    txPowerDbm,
  );
}

/// The radio settings a frequency scan started from, kept until the radio
/// has acknowledged them again.
///
/// [repeat] is the client repeat flag sent with the four LoRa values; null
/// when the firmware does not report one.
class MeshCoreScanRestorePoint {
  final int freqKhz;
  final int bandwidthHz;
  final int spreadingFactor;
  final int codingRate;
  final bool? repeat;

  /// Seconds between receiver resets (`agc.reset.interval`) the radio had
  /// before the scan changed it; null until the scan has read it, and then
  /// left alone on restore.
  final int? agcResetIntervalSecs;

  const MeshCoreScanRestorePoint({
    required this.freqKhz,
    required this.bandwidthHz,
    required this.spreadingFactor,
    required this.codingRate,
    required this.repeat,
    this.agcResetIntervalSecs,
  });

  MeshCoreScanRestorePoint withAgcResetInterval(int secs) {
    return MeshCoreScanRestorePoint(
      freqKhz: freqKhz,
      bandwidthHz: bandwidthHz,
      spreadingFactor: spreadingFactor,
      codingRate: codingRate,
      repeat: repeat,
      agcResetIntervalSecs: secs,
    );
  }

  Map<String, dynamic> toJson() => {
    'freqKhz': freqKhz,
    'bandwidthHz': bandwidthHz,
    'spreadingFactor': spreadingFactor,
    'codingRate': codingRate,
    'repeat': repeat,
    'agcResetIntervalSecs': agcResetIntervalSecs,
  };

  factory MeshCoreScanRestorePoint.fromJson(Map<String, dynamic> json) {
    return MeshCoreScanRestorePoint(
      freqKhz: json['freqKhz'] as int,
      bandwidthHz: json['bandwidthHz'] as int,
      spreadingFactor: json['spreadingFactor'] as int,
      codingRate: json['codingRate'] as int,
      repeat: json['repeat'] as bool?,
      agcResetIntervalSecs: json['agcResetIntervalSecs'] as int?,
    );
  }
}

/// SharedPreferences-backed store for [MeshCoreRadioParams] keyed by
/// device public-key hex (first 8 chars: same shape as the visible
/// node id elsewhere in the UI). Two distinct nodes never share a
/// persisted value.
class MeshCoreRadioParamsStore {
  static const String _keyPrefix = 'meshcore_radio_params_';
  static const String _presetIdKeyPrefix = 'meshcore_radio_preset_id_';
  static const String _scanRestoreKeyPrefix = 'meshcore_scan_restore_';

  /// Optional preferences override for tests.
  final SharedPreferences? _prefs;

  MeshCoreRadioParamsStore({SharedPreferences? preferences})
    : _prefs = preferences;

  Future<SharedPreferences> _resolve() async {
    return _prefs ?? await SharedPreferences.getInstance();
  }

  String _keyFor(String nodeKey) => '$_keyPrefix${nodeKey.toLowerCase()}';
  String _presetKeyFor(String nodeKey) =>
      '$_presetIdKeyPrefix${nodeKey.toLowerCase()}';

  /// Save the params last successfully applied to [nodeKey]. Overwrites
  /// any previous entry for the same key.
  Future<void> save(String nodeKey, MeshCoreRadioParams params) async {
    if (nodeKey.isEmpty) return;
    final prefs = await _resolve();
    await prefs.setString(_keyFor(nodeKey), jsonEncode(params.toJson()));
  }

  /// Load the last-applied params for [nodeKey], or `null` if none was
  /// ever saved (or stored JSON failed to decode: defensive, drop the
  /// stale entry rather than blow up the caller).
  Future<MeshCoreRadioParams?> load(String nodeKey) async {
    if (nodeKey.isEmpty) return null;
    final prefs = await _resolve();
    final raw = prefs.getString(_keyFor(nodeKey));
    if (raw == null) return null;
    try {
      final json = jsonDecode(raw) as Map<String, dynamic>;
      return MeshCoreRadioParams.fromJson(json);
    } catch (_) {
      await prefs.remove(_keyFor(nodeKey));
      return null;
    }
  }

  /// Forget any saved params for [nodeKey].
  Future<void> clear(String nodeKey) async {
    if (nodeKey.isEmpty) return;
    final prefs = await _resolve();
    await prefs.remove(_keyFor(nodeKey));
    await prefs.remove(_presetKeyFor(nodeKey));
  }

  /// D26: persist the user-selected region preset id for [nodeKey].
  /// This is **UI state only** - the preset id is the chip the user
  /// last tapped on the radio settings sheet, not proof of what
  /// firmware has applied. Live values from `selfInfo` remain the
  /// source of truth for the actual radio params; this just hydrates
  /// the chip's "selected" highlight when the sheet re-opens.
  ///
  /// Pass `kMeshCoreCustomPresetId` (or any unrecognised id) to
  /// represent "the user manually edited a field and is no longer
  /// on a known preset."
  Future<void> savePresetId(String nodeKey, String presetId) async {
    if (nodeKey.isEmpty) return;
    final prefs = await _resolve();
    await prefs.setString(_presetKeyFor(nodeKey), presetId);
  }

  /// Load the last-saved preset id for [nodeKey], or `null` if none.
  Future<String?> loadPresetId(String nodeKey) async {
    if (nodeKey.isEmpty) return null;
    final prefs = await _resolve();
    return prefs.getString(_presetKeyFor(nodeKey));
  }

  String _scanRestoreKeyFor(String nodeKey) =>
      '$_scanRestoreKeyPrefix${nodeKey.toLowerCase()}';

  /// Record the settings a frequency scan on [nodeKey] must put back. It
  /// survives an app restart, so a scan cut short is still undone on the
  /// next connection.
  Future<void> saveScanRestorePoint(
    String nodeKey,
    MeshCoreScanRestorePoint point,
  ) async {
    if (nodeKey.isEmpty) return;
    final prefs = await _resolve();
    await prefs.setString(
      _scanRestoreKeyFor(nodeKey),
      jsonEncode(point.toJson()),
    );
  }

  /// The settings an unfinished scan on [nodeKey] left to restore, or null.
  /// An entry that fails to decode is dropped.
  Future<MeshCoreScanRestorePoint?> loadScanRestorePoint(String nodeKey) async {
    if (nodeKey.isEmpty) return null;
    final prefs = await _resolve();
    final raw = prefs.getString(_scanRestoreKeyFor(nodeKey));
    if (raw == null) return null;
    try {
      return MeshCoreScanRestorePoint.fromJson(
        jsonDecode(raw) as Map<String, dynamic>,
      );
    } on Object catch (e) {
      AppLogging.meshcore(
        'event=scan.restore_point.unreadable error=${e.runtimeType}',
        error: true,
      );
      await prefs.remove(_scanRestoreKeyFor(nodeKey));
      return null;
    }
  }

  /// Forget the scan restore point for [nodeKey], once the radio has
  /// acknowledged its own settings again.
  Future<void> clearScanRestorePoint(String nodeKey) async {
    if (nodeKey.isEmpty) return;
    final prefs = await _resolve();
    await prefs.remove(_scanRestoreKeyFor(nodeKey));
  }
}
