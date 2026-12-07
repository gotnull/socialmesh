// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

// Request ledger: an incoming request that disappears unanswered becomes
// a dismissible "expired" row; one the user answered does not.

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:socialmesh/features/sip/providers/handshake_people_providers.dart';
import 'package:socialmesh/providers/sip_providers.dart';

class _Pending extends Notifier<List<int>> {
  @override
  List<int> build() => const [];
  void set(List<int> ids) => state = ids;
}

final _pendingSource = NotifierProvider<_Pending, List<int>>(_Pending.new);

ProviderContainer _container() {
  final container = ProviderContainer(
    overrides: [
      sipPendingHandshakeProvider.overrideWith(
        (ref) => ref.watch(_pendingSource),
      ),
    ],
  );
  addTearDown(container.dispose);
  container.listen(handshakeRequestLedgerProvider, (_, _) {});
  return container;
}

void main() {
  test('a pending request records when it was first seen', () {
    final container = _container();
    container.read(_pendingSource.notifier).set(const [7]);
    final ledger = container.read(handshakeRequestLedgerProvider);
    expect(ledger.incomingSeenAtMs, contains(7));
    expect(ledger.expiredIncomingAtMs, isEmpty);
  });

  test('a request that disappears unanswered is kept as expired', () {
    final container = _container();
    container.read(_pendingSource.notifier).set(const [7]);
    container.read(handshakeRequestLedgerProvider);
    container.read(_pendingSource.notifier).set(const []);
    final ledger = container.read(handshakeRequestLedgerProvider);
    expect(ledger.incomingSeenAtMs, isEmpty);
    expect(ledger.expiredIncomingAtMs, contains(7));
  });

  test('a request the user answered is not shown as expired', () {
    final container = _container();
    container.read(_pendingSource.notifier).set(const [7]);
    container.read(handshakeRequestLedgerProvider.notifier).markAnswered(7);
    container.read(_pendingSource.notifier).set(const []);
    expect(
      container.read(handshakeRequestLedgerProvider).expiredIncomingAtMs,
      isEmpty,
    );
  });

  test('dismissing removes the expired row; a new request replaces it', () {
    final container = _container();
    final source = container.read(_pendingSource.notifier);
    source.set(const [7]);
    container.read(handshakeRequestLedgerProvider);
    source.set(const []);
    source.set(const [7]);
    expect(
      container.read(handshakeRequestLedgerProvider).expiredIncomingAtMs,
      isEmpty,
      reason: 'a fresh request replaces the expired row',
    );
    source.set(const []);
    container.read(handshakeRequestLedgerProvider.notifier).dismissExpired(7);
    expect(
      container.read(handshakeRequestLedgerProvider).expiredIncomingAtMs,
      isEmpty,
    );
  });

  test('withdrawn requests are remembered until sent again', () {
    final container = _container();
    final ledger = container.read(handshakeRequestLedgerProvider.notifier);
    ledger.recordSent(9);
    ledger.markWithdrawn(9);
    var state = container.read(handshakeRequestLedgerProvider);
    expect(state.outgoingSentAtMs, isNot(contains(9)));
    expect(state.withdrawn, contains(9));
    ledger.recordSent(9);
    state = container.read(handshakeRequestLedgerProvider);
    expect(state.withdrawn, isNot(contains(9)));
    expect(state.outgoingSentAtMs, contains(9));
  });
}
