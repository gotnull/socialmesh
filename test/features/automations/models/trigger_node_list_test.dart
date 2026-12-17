// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

import 'package:flutter_test/flutter_test.dart';
import 'package:socialmesh/core/visual_flow/node_silent_steps.dart';
import 'package:socialmesh/features/automations/models/automation.dart';

void main() {
  test('a trigger with no node applies to every node', () {
    const trigger = AutomationTrigger(type: TriggerType.batteryLow);
    expect(trigger.nodeNums, isEmpty);
    expect(trigger.appliesToNode(7), isTrue);
    expect(trigger.appliesToNode(null), isTrue);
  });

  test('a trigger saved with one nodeNum reads as a one-node list', () {
    const trigger = AutomationTrigger(
      type: TriggerType.batteryLow,
      config: {'nodeNum': 7},
    );
    expect(trigger.nodeNums, [7]);
    expect(trigger.appliesToNode(7), isTrue);
    expect(trigger.appliesToNode(8), isFalse);
    expect(trigger.appliesToNode(null), isFalse);
  });

  test('nodeNums takes over from nodeNum when present', () {
    const trigger = AutomationTrigger(
      type: TriggerType.batteryLow,
      config: {
        'nodeNum': 7,
        'nodeNums': [7, 9],
      },
    );
    expect(trigger.nodeNums, [7, 9]);
    expect(trigger.appliesToNode(9), isTrue);
    expect(trigger.appliesToNode(8), isFalse);
  });

  test('silence steps run from 5 minutes to 24 hours', () {
    expect(kNodeSilentMinuteSteps.first, 5);
    expect(kNodeSilentMinuteSteps.last, 1440);
    expect(kNodeSilentMinuteSteps, contains(180));
    expect(kNodeSilentMinuteSteps, contains(720));
  });

  test('a saved silence maps to the nearest step', () {
    expect(kNodeSilentMinuteSteps[nodeSilentStepIndex(30)], 30);
    expect(kNodeSilentMinuteSteps[nodeSilentStepIndex(118)], 120);
    expect(kNodeSilentMinuteSteps[nodeSilentStepIndex(5000)], 1440);
    expect(kNodeSilentMinuteSteps[nodeSilentStepIndex(0)], 5);
  });
}
