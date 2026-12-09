// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

import 'package:flutter_test/flutter_test.dart';
import 'package:socialmesh/services/sync/cloud_data_service.dart';

void main() {
  group('CloudDataService.parse', () {
    test('success when nothing remains, counting documents and settings', () {
      final result = CloudDataService.parse({
        'deleted': {'nodedex_sync': 3, 'automations_sync': 2},
        'preferencesRemoved': true,
        'remaining': 0,
      });
      expect(result.status, CloudDataDeleteStatus.deleted);
      expect(result.deletedCount, 6);
    });

    test('nothing stored is still a success with a zero count', () {
      final result = CloudDataService.parse({
        'deleted': {'nodedex_sync': 0},
        'preferencesRemoved': false,
        'remaining': 0,
      });
      expect(result.status, CloudDataDeleteStatus.deleted);
      expect(result.deletedCount, 0);
    });

    test('anything left on the server is a failure', () {
      final result = CloudDataService.parse({
        'deleted': {'widgets_sync': 5},
        'preferencesRemoved': true,
        'remaining': 1,
      });
      expect(result.status, CloudDataDeleteStatus.failed);
      expect(result.deletedCount, 6);
    });

    test('an answer without the expected fields is a failure', () {
      expect(
        CloudDataService.parse({'ok': true}).status,
        CloudDataDeleteStatus.failed,
      );
    });
  });
}
