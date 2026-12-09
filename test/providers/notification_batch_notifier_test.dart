// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)
import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:socialmesh/providers/app_providers.dart';
import 'package:socialmesh/services/notifications/notification_service.dart';

void main() {
  test('a queued flush does not run once the provider is disposed', () {
    fakeAsync((async) {
      final container = ProviderContainer();
      container
          .read(notificationBatchProvider.notifier)
          .queueMessage(
            PendingMessageNotification(
              senderName: 'Fixture Node',
              message: 'hello',
              fromNodeNum: 0x10000001,
            ),
          );
      container.dispose();

      // The debounce is two seconds; a flush still scheduled after disposal
      // would read the disposed provider's state here and throw.
      async.elapse(const Duration(seconds: 3));
      expect(async.pendingTimers, isEmpty);
    });
  });
}
