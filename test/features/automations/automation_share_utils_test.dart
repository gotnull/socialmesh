// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:socialmesh/features/automations/automation_share_utils.dart';
import 'package:socialmesh/features/automations/models/automation.dart';

/// Tests for automation sharing sanitization logic.
/// The actual UI sharing is tested elsewhere; these tests verify the
/// sanitization of user-specific data when exporting automations.
void main() {
  group('Automation Share Sanitization', () {
    test('sanitizes trigger config - removes nodeNum', () {
      final automation = Automation(
        name: 'Node Alert',
        trigger: const AutomationTrigger(
          type: TriggerType.nodeOnline,
          config: {'nodeNum': 12345},
        ),
        actions: const [AutomationAction(type: ActionType.pushNotification)],
      );

      final sanitized = _sanitizeTriggerConfig(automation.trigger.config);

      expect(sanitized.containsKey('nodeNum'), false);
    });

    test('sanitizes trigger config - removes channelIndex', () {
      final automation = Automation(
        name: 'Channel Alert',
        trigger: const AutomationTrigger(
          type: TriggerType.channelActivity,
          config: {'channelIndex': 2},
        ),
        actions: const [AutomationAction(type: ActionType.pushNotification)],
      );

      final sanitized = _sanitizeTriggerConfig(automation.trigger.config);

      expect(sanitized.containsKey('channelIndex'), false);
    });

    test(
      'sanitizes trigger config - removes geofence centre, keeps radius',
      () {
        final automation = Automation(
          name: 'Geofence Alert',
          trigger: const AutomationTrigger(
            type: TriggerType.geofenceEnter,
            config: {
              'geofenceLat': 37.7749,
              'geofenceLon': -122.4194,
              'geofenceRadius': 500.0,
            },
          ),
          actions: const [AutomationAction(type: ActionType.pushNotification)],
        );

        final sanitized = _sanitizeTriggerConfig(automation.trigger.config);

        expect(sanitized.containsKey('geofenceLat'), false);
        expect(sanitized.containsKey('geofenceLon'), false);
        expect(sanitized['geofenceRadius'], 500.0);
      },
    );

    test('sanitizes condition config - removes geofence centre', () {
      final sanitized = _sanitizeConditionConfig({
        'geofenceLat': -33.8688,
        'geofenceLon': 151.2093,
        'geofenceRadius': 250.0,
      });

      expect(sanitized.containsKey('geofenceLat'), false);
      expect(sanitized.containsKey('geofenceLon'), false);
      expect(sanitized['geofenceRadius'], 250.0);
    });

    test('sanitizes trigger config - keeps battery threshold', () {
      final automation = Automation(
        name: 'Battery Alert',
        trigger: const AutomationTrigger(
          type: TriggerType.batteryLow,
          config: {'batteryThreshold': 15, 'nodeNum': 12345},
        ),
        actions: const [AutomationAction(type: ActionType.pushNotification)],
      );

      final sanitized = _sanitizeTriggerConfig(automation.trigger.config);

      expect(sanitized['batteryThreshold'], 15);
      expect(sanitized.containsKey('nodeNum'), false);
    });

    test('sanitizes action config - removes targetNodeNum', () {
      final action = const AutomationAction(
        type: ActionType.sendMessage,
        config: {
          'messageText': '{{node.name}} is online',
          'targetNodeNum': 67890,
        },
      );

      final sanitized = _sanitizeActionConfig(action.config);

      expect(sanitized['messageText'], '{{node.name}} is online');
      expect(sanitized.containsKey('targetNodeNum'), false);
    });

    test('sanitizes action config - removes targetChannelIndex', () {
      final action = const AutomationAction(
        type: ActionType.sendToChannel,
        config: {'messageText': 'Alert message', 'targetChannelIndex': 3},
      );

      final sanitized = _sanitizeActionConfig(action.config);

      expect(sanitized['messageText'], 'Alert message');
      expect(sanitized.containsKey('targetChannelIndex'), false);
    });

    test('sanitizes action config - removes webhook credentials', () {
      final action = const AutomationAction(
        type: ActionType.triggerWebhook,
        config: {
          'webhookUrl': 'https://maker.ifttt.com/trigger/event/with/key/SECRET',
          'webhookEventName': 'my_event',
        },
      );

      final sanitized = _sanitizeActionConfig(action.config);

      expect(sanitized.containsKey('webhookUrl'), false);
      expect(sanitized.containsKey('webhookEventName'), false);
    });

    test('sanitizes action config - keeps sound settings', () {
      final action = const AutomationAction(
        type: ActionType.playSound,
        config: {
          'soundRtttl': 'MySong:d=4,o=5,b=140:c,e,g',
          'soundName': 'My Alert Sound',
        },
      );

      final sanitized = _sanitizeActionConfig(action.config);

      expect(sanitized['soundRtttl'], 'MySong:d=4,o=5,b=140:c,e,g');
      expect(sanitized['soundName'], 'My Alert Sound');
    });

    test('sanitizes action config - keeps shortcutName as hint', () {
      final action = const AutomationAction(
        type: ActionType.triggerShortcut,
        config: {'shortcutName': 'My Shortcut'},
      );

      final sanitized = _sanitizeActionConfig(action.config);

      expect(sanitized['shortcutName'], 'My Shortcut');
    });

    test('sanitizes condition config - removes nodeNum', () {
      final condition = const AutomationCondition(
        type: ConditionType.nodeOnline,
        config: {'nodeNum': 11111},
      );

      final sanitized = _sanitizeConditionConfig(condition.config);

      expect(sanitized.containsKey('nodeNum'), false);
    });

    test('sanitizes condition config - keeps time settings', () {
      final condition = const AutomationCondition(
        type: ConditionType.timeRange,
        config: {'timeStart': '09:00', 'timeEnd': '17:00'},
      );

      final sanitized = _sanitizeConditionConfig(condition.config);

      expect(sanitized['timeStart'], '09:00');
      expect(sanitized['timeEnd'], '17:00');
    });

    test('full automation export is valid JSON', () {
      final automation = Automation(
        name: 'Complex Automation',
        description: 'A complex test automation',
        trigger: const AutomationTrigger(
          type: TriggerType.batteryLow,
          config: {'batteryThreshold': 20, 'nodeNum': 12345},
        ),
        actions: const [
          AutomationAction(
            type: ActionType.sendMessage,
            config: {
              'messageText': 'Battery low: {{battery}}',
              'targetNodeNum': 67890,
            },
          ),
          AutomationAction(
            type: ActionType.triggerWebhook,
            config: {
              'webhookUrl': 'https://secret.url',
              'webhookEventName': 'secret_event',
            },
          ),
          AutomationAction(type: ActionType.playSound),
        ],
        conditions: const [
          AutomationCondition(
            type: ConditionType.nodeOnline,
            config: {'nodeNum': 11111},
          ),
        ],
      );

      final exportData = _buildSanitizedExport(automation);
      final jsonString = jsonEncode(exportData);

      // Should be valid JSON
      expect(() => jsonDecode(jsonString), returnsNormally);

      // Decode and verify sanitization
      final decoded = jsonDecode(jsonString) as Map<String, dynamic>;

      expect(decoded['name'], 'Complex Automation');
      expect(decoded['description'], 'A complex test automation');

      // Trigger should not have nodeNum
      final trigger = decoded['trigger'] as Map<String, dynamic>;
      final triggerConfig = trigger['config'] as Map<String, dynamic>;
      expect(triggerConfig.containsKey('nodeNum'), false);
      expect(triggerConfig['batteryThreshold'], 20);

      // Actions should be sanitized
      final actions = decoded['actions'] as List;
      expect(actions.length, 3);

      // First action: sendMessage - should not have targetNodeNum
      final action0 = actions[0] as Map<String, dynamic>;
      final action0Config = action0['config'] as Map<String, dynamic>;
      expect(action0Config['messageText'], 'Battery low: {{battery}}');
      expect(action0Config.containsKey('targetNodeNum'), false);

      // Second action: webhook - should have no config
      final action1 = actions[1] as Map<String, dynamic>;
      final action1Config = action1['config'] as Map<String, dynamic>;
      expect(action1Config.containsKey('webhookUrl'), false);
      expect(action1Config.containsKey('webhookEventName'), false);

      // Conditions should be sanitized
      final conditions = decoded['conditions'] as List;
      expect(conditions.length, 1);
      final condition0 = conditions[0] as Map<String, dynamic>;
      final condition0Config = condition0['config'] as Map<String, dynamic>;
      expect(condition0Config.containsKey('nodeNum'), false);
    });
  });
}

// Helpers that run the real export and pick out one config.

Map<String, dynamic> _sanitizeTriggerConfig(Map<String, dynamic> config) {
  final export = createAutomationShareExport(
    Automation(
      name: 'Test',
      trigger: AutomationTrigger(type: TriggerType.nodeOnline, config: config),
      actions: const [],
    ),
  );
  return (export['trigger'] as Map<String, dynamic>)['config']
      as Map<String, dynamic>;
}

Map<String, dynamic> _sanitizeActionConfig(Map<String, dynamic> config) {
  final export = createAutomationShareExport(
    Automation(
      name: 'Test',
      trigger: const AutomationTrigger(type: TriggerType.nodeOnline),
      actions: [
        AutomationAction(type: ActionType.pushNotification, config: config),
      ],
    ),
  );
  return ((export['actions'] as List).single as Map<String, dynamic>)['config']
      as Map<String, dynamic>;
}

Map<String, dynamic> _sanitizeConditionConfig(Map<String, dynamic> config) {
  final export = createAutomationShareExport(
    Automation(
      name: 'Test',
      trigger: const AutomationTrigger(type: TriggerType.nodeOnline),
      actions: const [],
      conditions: [
        AutomationCondition(type: ConditionType.withinGeofence, config: config),
      ],
    ),
  );
  return ((export['conditions'] as List).single
          as Map<String, dynamic>)['config']
      as Map<String, dynamic>;
}

Map<String, dynamic> _buildSanitizedExport(Automation automation) =>
    createAutomationShareExport(automation);
