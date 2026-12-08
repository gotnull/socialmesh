// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:socialmesh/services/sync/nodedex_cloud_data_service.dart';

class _MockAuth extends Mock implements FirebaseAuth {}

const _page = NodeDexCloudDataService.pageSize;

void main() {
  group('deleteAll', () {
    test('signed out: reports signedOut without reaching Firestore', () async {
      final auth = _MockAuth();
      when(() => auth.currentUser).thenReturn(null);

      // No Firestore is injected: if deleteAll touched it, the default
      // instance would throw (no Firebase app in tests) and the result
      // would be `failed`.
      final result = await NodeDexCloudDataService(auth: auth).deleteAll();

      expect(result.status, NodeDexCloudDeleteStatus.signedOut);
      expect(result.deletedCount, 0);
    });
  });

  group('deletePages', () {
    test('keeps deleting until a page comes back short', () async {
      final pages = [_page, _page, 3];
      final limits = <int>[];
      final totals = <int>[];

      final total = await NodeDexCloudDataService.deletePages((limit) async {
        limits.add(limit);
        return pages.removeAt(0);
      }, onPage: totals.add);

      expect(total, 2 * _page + 3);
      expect(limits, [_page, _page, _page]);
      expect(totals, [_page, 2 * _page, 2 * _page + 3]);
    });

    test('nothing stored: one empty page, zero deleted', () async {
      var calls = 0;

      final total = await NodeDexCloudDataService.deletePages((_) async {
        calls++;
        return 0;
      });

      expect(total, 0);
      expect(calls, 1);
    });

    test('a full last page triggers one more read', () async {
      final pages = [_page, 0];

      final total = await NodeDexCloudDataService.deletePages(
        (_) async => pages.removeAt(0),
      );

      expect(total, _page);
      expect(pages, isEmpty);
    });

    test('a failing page rethrows after reporting what was deleted', () async {
      var call = 0;
      var reported = 0;

      final future = NodeDexCloudDataService.deletePages((_) async {
        call++;
        if (call == 2) throw StateError('offline');
        return _page;
      }, onPage: (deleted) => reported = deleted);

      await expectLater(future, throwsStateError);
      expect(reported, _page);
    });
  });
}
