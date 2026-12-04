// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:socialmesh/l10n/app_localizations_en.dart';
import 'package:socialmesh/services/transport/background_ble_service.dart';

void main() {
  setUpAll(initializeDateFormatting);

  final messageTime = DateTime(2026, 6, 28, 11, 57);

  String body({
    required int styleValue,
    int? nodeCount,
    DateTime? lastMessageAt,
  }) {
    return BackgroundBleService.buildNotificationBody(
      styleValue: styleValue,
      nodeCount: nodeCount,
      lastMessageAt: lastMessageAt,
      l10n: AppLocalizationsEn(),
    );
  }

  group('BackgroundBleService.buildNotificationBody', () {
    test('minimal style ignores stats and shows the static text', () {
      expect(
        body(styleValue: 0, nodeCount: 12, lastMessageAt: messageTime),
        'Mesh radio connection active',
      );
    });

    test('detailed style with no stats falls back to the minimal text', () {
      expect(body(styleValue: 1), 'Mesh radio connection active');
    });

    test(
      'detailed style shows known nodes and an absolute local timestamp',
      () {
        final text = body(
          styleValue: 1,
          nodeCount: 12,
          lastMessageAt: messageTime.toUtc(),
        );
        expect(text, startsWith('12 known nodes, Last message '));
        expect(text, contains('Jun 28, 2026'));
        expect(text, contains('11:57'));
      },
    );

    test('detailed style singularises a single node', () {
      expect(body(styleValue: 1, nodeCount: 1), '1 known node');
    });

    test('detailed style shows node count alone when no messages yet', () {
      expect(body(styleValue: 1, nodeCount: 5), '5 known nodes');
    });

    test('detailed style shows last message alone when node count is null', () {
      expect(
        body(styleValue: 1, lastMessageAt: messageTime),
        startsWith('Last message Jun 28, 2026'),
      );
    });

    test('zero nodes still renders (not treated as missing)', () {
      expect(body(styleValue: 1, nodeCount: 0), '0 known nodes');
    });
  });
}
