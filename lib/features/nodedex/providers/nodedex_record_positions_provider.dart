// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

// Whether NodeDex records where other radios were when they were heard:
// encounter coordinates, the areas a node broadcast from, and the areas this
// radio was in. Off unless the user turns it on. Turning it off stops new
// recording only; history already stored is kept until the user clears it.

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/logging.dart';

class NodeDexRecordPositionsNotifier extends AsyncNotifier<bool> {
  static const String prefsKey = 'nodedex_record_positions';

  @override
  Future<bool> build() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(prefsKey) ?? false;
  }

  Future<void> set(bool enabled) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(prefsKey, enabled);
    state = AsyncData(enabled);
    AppLogging.nodeDex('Record node positions: ${enabled ? 'on' : 'off'}');
  }
}

final nodeDexRecordPositionsProvider =
    AsyncNotifierProvider<NodeDexRecordPositionsNotifier, bool>(
      NodeDexRecordPositionsNotifier.new,
    );
