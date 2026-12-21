// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

// Request ledger and relationship state: an incoming request that
// disappears unanswered becomes a dismissible "expired" row; one the user
// answered does not; each outgoing request ends in the words that match
// what happened; and a restricted account never sees an incoming request.

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:socialmesh/features/sip/providers/handshake_people_providers.dart';
import 'package:socialmesh/providers/age_eligibility_provider.dart';
import 'package:socialmesh/providers/peer_safety_providers.dart';
import 'package:socialmesh/providers/sip_providers.dart';
import 'package:socialmesh/services/protocol/sip/sip_dm.dart';
import 'package:socialmesh/services/protocol/sip/sip_handshake.dart';
import 'package:socialmesh/services/protocol/sip/sip_replay_cache.dart';

import '../widgets/handshake_test_harness.dart';

class _Pending extends Notifier<List<int>> {
  @override
  List<int> build() => const [];
  void set(List<int> ids) => state = ids;
}

final _pendingSource = NotifierProvider<_Pending, List<int>>(_Pending.new);

class _Sessions extends Notifier<List<SipDmSession>> {
  @override
  List<SipDmSession> build() => const [];
  void set(List<SipDmSession> sessions) => state = sessions;
}

final _sessionsSource = NotifierProvider<_Sessions, List<SipDmSession>>(
  _Sessions.new,
);

class _Manager extends Notifier<SipHandshakeManager?> {
  _Manager(this._initial);
  final SipHandshakeManager? _initial;
  @override
  SipHandshakeManager? build() => _initial;
  void set(SipHandshakeManager? manager) => state = manager;
}

/// A handshake manager whose per-person state the test sets directly.
class _ScriptedHandshake extends SipHandshakeManager {
  _ScriptedHandshake() : super(replayCache: SipReplayCache(), localNodeId: 1);

  final Map<int, SipHandshakeState> states = {};
  final Map<int, Duration> cooldowns = {};

  @override
  SipHandshakeState getState(int peerNodeId) =>
      states[peerNodeId] ?? SipHandshakeState.idle;

  @override
  Duration cooldownRemaining(int peerNodeId) =>
      cooldowns[peerNodeId] ?? Duration.zero;

  @override
  List<int> get pendingRequestNodeIds => [
    for (final e in states.entries)
      if (e.value == SipHandshakeState.pendingApproval) e.key,
  ];
}

const _peer = 7;
const _window = Duration(seconds: 60);

int _now() => DateTime.now().millisecondsSinceEpoch;

/// Container on an override of the pending list (no manager).
ProviderContainer _pendingContainer() {
  final container = ProviderContainer(
    overrides: [
      sipHandshakeProvider.overrideWith((_) => null),
      sipPendingHandshakeProvider.overrideWith(
        (ref) => ref.watch(_pendingSource),
      ),
      sipActiveSessionsProvider.overrideWith(
        (ref) => ref.watch(_sessionsSource),
      ),
    ],
  );
  addTearDown(container.dispose);
  container.listen(handshakeRequestLedgerProvider, (_, _) {});
  return container;
}

/// Container on a real or scripted manager whose state changes bump the
/// handshake epoch, as in the app.
({
  ProviderContainer container,
  NotifierProvider<_Manager, SipHandshakeManager?> managerSource,
})
_managerContainer(SipHandshakeManager manager, {bool restricted = false}) {
  final managerSource = NotifierProvider<_Manager, SipHandshakeManager?>(
    () => _Manager(manager),
  );
  final container = ProviderContainer(
    overrides: [
      sipHandshakeProvider.overrideWith((ref) => ref.watch(managerSource)),
      sipActiveSessionsProvider.overrideWith(
        (ref) => ref.watch(_sessionsSource),
      ),
      blockedPeerNodeIdsProvider.overrideWith((_) => const []),
      ageSafetyPolicyProvider.overrideWith(
        (_) => restricted ? teenPolicy : adultPolicy,
      ),
      sipHandshakeCooldownSecondsProvider(_peer).overrideWith((_) => 0),
    ],
  );
  addTearDown(container.dispose);
  manager.onStateChanged = () =>
      container.read(sipHandshakeEpochProvider.notifier).bump();
  container.listen(handshakeRequestLedgerProvider, (_, _) {});
  return (container: container, managerSource: managerSource);
}

void main() {
  group('incoming requests', () {
    test('a pending request records when it was first seen', () {
      final container = _pendingContainer();
      container.read(_pendingSource.notifier).set(const [_peer]);
      final ledger = container.read(handshakeRequestLedgerProvider);
      expect(ledger.incomingSeenAtMs, contains(_peer));
      expect(ledger.expiredIncomingAtMs, isEmpty);
    });

    test('a request that disappears unanswered is kept as expired', () {
      final container = _pendingContainer();
      container.read(_pendingSource.notifier).set(const [_peer]);
      container.read(handshakeRequestLedgerProvider);
      container.read(_pendingSource.notifier).set(const []);
      final ledger = container.read(handshakeRequestLedgerProvider);
      expect(ledger.incomingSeenAtMs, isEmpty);
      expect(ledger.expiredIncomingAtMs, contains(_peer));
    });

    test('a request the user answered is not shown as expired', () {
      final container = _pendingContainer();
      container.read(_pendingSource.notifier).set(const [_peer]);
      container
          .read(handshakeRequestLedgerProvider.notifier)
          .markAnswered(_peer);
      container.read(_pendingSource.notifier).set(const []);
      expect(
        container.read(handshakeRequestLedgerProvider).expiredIncomingAtMs,
        isEmpty,
      );
    });

    test('answering with nothing pending does not hide a later expiry', () {
      final container = _pendingContainer();
      // Block or Decline from a profile with no request open.
      container
          .read(handshakeRequestLedgerProvider.notifier)
          .markAnswered(_peer);
      final source = container.read(_pendingSource.notifier);
      source.set(const [_peer]);
      container.read(handshakeRequestLedgerProvider);
      source.set(const []);
      expect(
        container.read(handshakeRequestLedgerProvider).expiredIncomingAtMs,
        contains(_peer),
      );
    });

    test('dismissing removes the expired row; a new request replaces it', () {
      final container = _pendingContainer();
      final source = container.read(_pendingSource.notifier);
      source.set(const [_peer]);
      container.read(handshakeRequestLedgerProvider);
      source.set(const []);
      source.set(const [_peer]);
      expect(
        container.read(handshakeRequestLedgerProvider).expiredIncomingAtMs,
        isEmpty,
        reason: 'a fresh request replaces the expired row',
      );
      source.set(const []);
      container
          .read(handshakeRequestLedgerProvider.notifier)
          .dismissExpired(_peer);
      expect(
        container.read(handshakeRequestLedgerProvider).expiredIncomingAtMs,
        isEmpty,
      );
    });

    test('a new manager (radio switched) is not every request expiring', () {
      final first = _ScriptedHandshake()
        ..states[_peer] = SipHandshakeState.pendingApproval;
      final (:container, :managerSource) = _managerContainer(first);
      expect(
        container.read(handshakeRequestLedgerProvider).incomingSeenAtMs,
        contains(_peer),
      );
      container.read(managerSource.notifier).set(_ScriptedHandshake());
      final ledger = container.read(handshakeRequestLedgerProvider);
      expect(ledger.incomingSeenAtMs, isEmpty);
      expect(ledger.expiredIncomingAtMs, isEmpty);
    });
  });

  group('outgoing outcomes with a real manager', () {
    late SipHandshakeManager hs;
    setUp(() {
      hs = SipHandshakeManager(replayCache: SipReplayCache(), localNodeId: 1)
        ..isDmAvailable = true;
    });
    tearDown(() => hs.reset());

    test('a request that fails once the answer window has passed reads as '
        'no answer', () {
      final (:container, managerSource: _) = _managerContainer(hs);
      hs.initiateHandshake(_peer);
      container
          .read(handshakeRequestLedgerProvider.notifier)
          .recordSent(
            _peer,
            requestedAtMs: _now() - _window.inMilliseconds - 1000,
          );
      // The protocol layer ends a timed-out request as failed.
      hs.cancelHandshake(_peer);
      final ledger = container.read(handshakeRequestLedgerProvider);
      expect(ledger.lastOutcome[_peer], HandshakeRelationship.noAnswer);
      expect(ledger.outgoingSentAtMs, isNot(contains(_peer)));
      expect(
        container.read(handshakeRelationshipProvider(_peer)).relationship,
        HandshakeRelationship.noAnswer,
      );
    });

    test('a failure inside the window is "could not reach"', () {
      final (:container, managerSource: _) = _managerContainer(hs);
      hs.initiateHandshake(_peer);
      container
          .read(handshakeRequestLedgerProvider.notifier)
          .recordSent(_peer, requestedAtMs: _now());
      hs.cancelHandshake(_peer);
      expect(
        container.read(handshakeRequestLedgerProvider).lastOutcome[_peer],
        HandshakeRelationship.couldNotReach,
      );
    });

    test('a request held by the airtime budget shows no countdown and is '
        'never called unanswered', () {
      final (:container, managerSource: _) = _managerContainer(hs);
      hs.initiateHandshake(_peer);
      container
          .read(handshakeRequestLedgerProvider.notifier)
          .recordSent(
            _peer,
            requestedAtMs: _now() - _window.inMilliseconds - 1000,
            held: true,
          );
      final view = container.read(handshakeRelationshipProvider(_peer));
      expect(view.relationship, HandshakeRelationship.requestSent);
      expect(view.waitingForAirtime, isTrue);
      expect(view.timeLeft, isNull);
      hs.cancelHandshake(_peer);
      expect(
        container.read(handshakeRequestLedgerProvider).lastOutcome[_peer],
        HandshakeRelationship.couldNotReach,
      );
    });

    test('a held request stops reading as waiting for airtime once a retry '
        'goes out, and then counts down to its answer', () {
      final (:container, managerSource: _) = _managerContainer(hs);
      hs.initiateHandshake(_peer);
      container
          .read(handshakeRequestLedgerProvider.notifier)
          .recordSent(_peer, requestedAtMs: _now(), held: true);
      expect(
        container.read(handshakeRelationshipProvider(_peer)).waitingForAirtime,
        isTrue,
      );
      // The transport reports that a retransmit went out.
      hs.recordHelloRetransmitted(_peer);
      final view = container.read(handshakeRelationshipProvider(_peer));
      expect(view.relationship, HandshakeRelationship.requestSent);
      expect(view.waitingForAirtime, isFalse);
      expect(view.timeLeft, isNotNull);
      expect(
        container.read(handshakeRequestLedgerProvider).outgoingHeld,
        isEmpty,
      );
    });

    test('an Accept that never finishes connecting is explained', () {
      final (:container, managerSource: _) = _managerContainer(hs);
      container
          .read(handshakeRequestLedgerProvider.notifier)
          .markAccepted(_peer);
      hs.cancelHandshake(_peer);
      final ledger = container.read(handshakeRequestLedgerProvider);
      expect(ledger.lastOutcome[_peer], HandshakeRelationship.didNotFinish);
      expect(ledger.acceptedAtMs, isNot(contains(_peer)));
    });

    test('a conversation clears the old outcome so it never returns', () {
      final (:container, managerSource: _) = _managerContainer(hs);
      hs.initiateHandshake(_peer);
      container
          .read(handshakeRequestLedgerProvider.notifier)
          .recordSent(_peer, requestedAtMs: _now());
      hs.cancelHandshake(_peer);
      expect(
        container.read(handshakeRequestLedgerProvider).lastOutcome,
        contains(_peer),
      );
      container.read(_sessionsSource.notifier).set([
        SipDmSession(
          sessionTag: 1,
          peerNodeId: _peer,
          createdAtMs: _now(),
          ttlS: 3600,
        ),
      ]);
      container.read(handshakeRequestLedgerProvider);
      expect(
        container.read(handshakeRequestLedgerProvider).lastOutcome,
        isNot(contains(_peer)),
      );
      container.read(_sessionsSource.notifier).set(const []);
      expect(
        container.read(handshakeRelationshipProvider(_peer)).relationship,
        HandshakeRelationship.none,
        reason: 'an ended conversation does not bring back the old outcome',
      );
    });
  });

  group('relationship', () {
    test('withdrawing is remembered as the user\'s own action until they '
        'send again', () {
      final (:container, managerSource: _) = _managerContainer(
        _ScriptedHandshake(),
      );
      final ledger = container.read(handshakeRequestLedgerProvider.notifier);
      ledger.recordSent(9);
      ledger.markWithdrawn(9);
      var state = container.read(handshakeRequestLedgerProvider);
      expect(state.outgoingSentAtMs, isNot(contains(9)));
      expect(state.lastOutcome[9], HandshakeRelationship.withdrawn);
      ledger.recordSent(9);
      state = container.read(handshakeRequestLedgerProvider);
      expect(state.lastOutcome, isNot(contains(9)));
      expect(state.outgoingSentAtMs, contains(9));
    });

    test('a restricted account never sees an incoming request or its '
        'expiry', () {
      final hs = _ScriptedHandshake()
        ..states[_peer] = SipHandshakeState.pendingApproval;
      final (:container, :managerSource) = _managerContainer(
        hs,
        restricted: true,
      );
      expect(
        container.read(handshakeRelationshipProvider(_peer)).relationship,
        HandshakeRelationship.none,
      );
      // The request lapses unanswered.
      hs.states.remove(_peer);
      container.read(sipHandshakeEpochProvider.notifier).bump();
      expect(
        container.read(handshakeRequestLedgerProvider).expiredIncomingAtMs,
        contains(_peer),
      );
      expect(
        container.read(handshakeRelationshipProvider(_peer)).relationship,
        HandshakeRelationship.none,
      );
    });

    test('an adult account sees the incoming request with time left', () {
      final hs = _ScriptedHandshake()
        ..states[_peer] = SipHandshakeState.pendingApproval;
      final (:container, managerSource: _) = _managerContainer(hs);
      final view = container.read(handshakeRelationshipProvider(_peer));
      expect(view.relationship, HandshakeRelationship.requestReceived);
      expect(view.timeLeft, isNotNull);
    });
  });

  test('unread follows the newest message from the other person', () {
    SipDmHistoryEntry entry(int ms, SipDmDirection direction) =>
        SipDmHistoryEntry(text: 'x', timestampMs: ms, direction: direction);
    final history = [
      entry(10, SipDmDirection.inbound),
      entry(20, SipDmDirection.outbound),
    ];
    expect(handshakeConversationHasUnread(history, null), isTrue);
    expect(handshakeConversationHasUnread(history, 10), isFalse);
    expect(handshakeConversationHasUnread(history, 5), isTrue);
    expect(
      handshakeConversationHasUnread([entry(1, SipDmDirection.outbound)], null),
      isFalse,
    );
  });
}
