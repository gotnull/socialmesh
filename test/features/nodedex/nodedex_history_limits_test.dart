// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:socialmesh/features/nodedex/services/nodedex_history_limits.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('records when the limits took effect, once', () async {
    final limits = NodeDexHistoryLimits(await SharedPreferences.getInstance());
    final first = await limits.since(now: DateTime(2026, 12, 8));
    final again = await limits.since(now: DateTime(2027, 1, 1));
    expect(first, DateTime(2026, 12, 8));
    expect(again, first);
  });

  test('starts undecided and protects older history', () async {
    final limits = NodeDexHistoryLimits(await SharedPreferences.getInstance());
    expect(limits.decision, NodeDexHistoryLimitsDecision.undecided);
    expect(
      await limits.protectBefore(now: DateTime(2026, 12, 8)),
      DateTime(2026, 12, 8),
    );
  });

  test('keeping still protects older history', () async {
    final limits = NodeDexHistoryLimits(await SharedPreferences.getInstance());
    await limits.setDecision(NodeDexHistoryLimitsDecision.kept);
    expect(limits.decision, NodeDexHistoryLimitsDecision.kept);
    expect(await limits.protectBefore(now: DateTime(2026, 12, 8)), isNotNull);
  });

  test('applying removes the protection', () async {
    final prefs = await SharedPreferences.getInstance();
    await NodeDexHistoryLimits(prefs)
        .setDecision(NodeDexHistoryLimitsDecision.applied);
    final reloaded = NodeDexHistoryLimits(prefs);
    expect(reloaded.decision, NodeDexHistoryLimitsDecision.applied);
    expect(await reloaded.protectBefore(), isNull);
  });

  test('reset forgets the choice and the start time', () async {
    final prefs = await SharedPreferences.getInstance();
    final limits = NodeDexHistoryLimits(prefs);
    await limits.since(now: DateTime(2026, 12, 8));
    await limits.setDecision(NodeDexHistoryLimitsDecision.applied);

    await limits.reset();

    expect(limits.decision, NodeDexHistoryLimitsDecision.undecided);
    expect(await limits.since(now: DateTime(2027, 1, 1)), DateTime(2027, 1, 1));
  });
}
