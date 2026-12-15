// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

/// Silence lengths the node silent trigger offers, in minutes. Meshtastic
/// nodes send their node info every 3 hours by default and routers send
/// position and telemetry every 12 hours, so quiet nodes need steps well
/// past 2 hours.
const List<int> kNodeSilentMinuteSteps = [
  5, 10, 15, 20, 25, 30, 35, 40, 45, 50, 55, 60, //
  90, 120, 180, 240, 360, 480, 720, 1440,
];

/// Index of the step nearest to [minutes], for a value saved before the
/// steps existed or one off the list.
int nodeSilentStepIndex(int minutes) {
  var best = 0;
  for (var i = 1; i < kNodeSilentMinuteSteps.length; i++) {
    if ((kNodeSilentMinuteSteps[i] - minutes).abs() <
        (kNodeSilentMinuteSteps[best] - minutes).abs()) {
      best = i;
    }
  }
  return best;
}
