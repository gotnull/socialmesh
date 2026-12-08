// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

// The user's one-time choice about NodeDex history recorded before the
// retention limits existed. History recorded from the moment the limits took
// effect on this install follows them; older history is left exactly as it
// was until the user applies the limits to it, which cannot be undone.

import 'package:shared_preferences/shared_preferences.dart';

/// Whether the retention limits have been applied to history recorded before
/// they took effect.
enum NodeDexHistoryLimitsDecision { undecided, applied, kept }

class NodeDexHistoryLimits {
  NodeDexHistoryLimits(this._prefs);

  final SharedPreferences _prefs;

  static const String sinceKey = 'nodedex_history_limits_since_ms';
  static const String decisionKey = 'nodedex_history_limits_decision';

  /// When the limits took effect on this install, recorded on first use.
  Future<DateTime> since({DateTime? now}) async {
    final stored = _prefs.getInt(sinceKey);
    if (stored != null) return DateTime.fromMillisecondsSinceEpoch(stored);
    final start = now ?? DateTime.now();
    await _prefs.setInt(sinceKey, start.millisecondsSinceEpoch);
    return start;
  }

  NodeDexHistoryLimitsDecision get decision {
    final name = _prefs.getString(decisionKey);
    return NodeDexHistoryLimitsDecision.values.firstWhere(
      (d) => d.name == name,
      orElse: () => NodeDexHistoryLimitsDecision.undecided,
    );
  }

  Future<void> setDecision(NodeDexHistoryLimitsDecision value) =>
      _prefs.setString(decisionKey, value.name);

  /// Forget the choice and the start time. Used when NodeDex is cleared, so
  /// the limits start again from the next recording.
  Future<void> reset() async {
    await _prefs.remove(sinceKey);
    await _prefs.remove(decisionKey);
  }

  /// The cutoff before which history is protected from the limits, or null
  /// once the user has applied them to all history.
  Future<DateTime?> protectBefore({DateTime? now}) async =>
      decision == NodeDexHistoryLimitsDecision.applied
      ? null
      : await since(now: now);
}
