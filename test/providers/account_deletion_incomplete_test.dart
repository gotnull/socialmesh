// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

import 'package:flutter_test/flutter_test.dart';
import 'package:socialmesh/providers/auth_providers.dart';

void main() {
  group('AccountDeletionIncompleteException.throwIfServerErrors', () {
    test('passes when the server reports no errors', () {
      expect(
        () => AccountDeletionIncompleteException.throwIfServerErrors({
          'docsDeleted': 12,
          'errors': <String>[],
        }),
        returnsNormally,
      );
      expect(
        () => AccountDeletionIncompleteException.throwIfServerErrors(null),
        returnsNormally,
      );
    });

    test('stops deletion when the server lists any error', () {
      expect(
        () => AccountDeletionIncompleteException.throwIfServerErrors({
          'errors': ['Firestore cascade error: unavailable'],
        }),
        throwsA(
          isA<AccountDeletionIncompleteException>().having(
            (e) => e.serverErrorCount,
            'serverErrorCount',
            1,
          ),
        ),
      );
    });
  });
}
