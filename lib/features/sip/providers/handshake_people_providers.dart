// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

// Presentation state for the Handshake screen: one display name per
// person, request timing observed on this phone, and the relationship
// state shown in words on every surface.
//
// Everything here is a read of the protocol providers. Nothing in this
// file transmits; sending lives in handshake_request_controller.dart.

import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../providers/age_eligibility_provider.dart';
import '../../../providers/app_providers.dart';
import '../../../providers/peer_safety_providers.dart';
import '../../../providers/sip_providers.dart';
import '../../../services/protocol/sip/sip_constants.dart';
import '../../../services/protocol/sip/sip_dm.dart';
import '../../../services/protocol/sip/sip_handshake.dart';
import '../../nodedex/providers/nodedex_providers.dart';
import '../../nodes/node_display_name_resolver.dart';

/// One display name per person, used by every Handshake surface.
///
/// Order: the user's own nickname, the name the person shares over
/// Handshake, the radio's node name, the last name NodeDex recorded,
/// then the generated default.
final handshakeDisplayNameProvider = Provider.autoDispose.family<String, int>((
  ref,
  nodeId,
) {
  final entry = ref.watch(nodeDexEntryProvider(nodeId));
  final node = ref.watch(nodesProvider.select((nodes) => nodes[nodeId]));
  return entry?.localNickname ??
      entry?.sipDisplayName ??
      node?.displayName ??
      entry?.lastKnownName ??
      NodeDisplayNameResolver.defaultName(nodeId);
});

/// When this phone last heard from the person, in ms since the epoch: the
/// latest of discovery, the radio's own record of the node, and the newest
/// message they sent in a conversation. Null when there is no evidence.
final handshakeLastHeardMsProvider = Provider.autoDispose.family<int?, int>((
  ref,
  nodeId,
) {
  int? latest;
  void consider(int? ms) {
    if (ms == null) return;
    latest = latest == null ? ms : math.max(latest!, ms);
  }

  for (final peer in ref.watch(sipDiscoveredPeersProvider)) {
    if (peer.nodeId == nodeId) consider(peer.lastSeenMs);
  }
  consider(
    ref
        .watch(nodesProvider.select((nodes) => nodes[nodeId]?.lastHeard))
        ?.millisecondsSinceEpoch,
  );
  final dm = ref.watch(sipDmManagerProvider);
  for (final session in ref.watch(sipActiveSessionsProvider)) {
    if (session.peerNodeId != nodeId) continue;
    final history = dm?.getHistory(session.sessionTag) ?? const [];
    for (final entry in history.reversed) {
      if (entry.direction == SipDmDirection.inbound) {
        consider(entry.timestampMs);
        break;
      }
    }
  }
  return latest;
});

/// One-second tick that drives request countdowns. Watched only while a
/// countdown is shown, so the timer stops otherwise.
final handshakeClockProvider = StreamProvider.autoDispose<int>((ref) {
  return Stream<int>.periodic(const Duration(seconds: 1), (i) => i);
});

int _nowMs() => DateTime.now().millisecondsSinceEpoch;

/// Request timing and outcomes observed on this phone.
///
/// The protocol layer keeps its own timestamps private and clears a
/// finished request within seconds, so the presentation layer records
/// when it first saw each incoming request, when the user sent each
/// outgoing one, and how each one ended. Incoming requests that disappear
/// without an Accept, Decline or Block from this phone are kept as
/// expired rows until the user dismisses them.
@immutable
class HandshakeRequestLedgerState {
  /// Outgoing requests still in progress: peer node id to the time the
  /// user tapped Send (ms).
  final Map<int, int> outgoingSentAtMs;

  /// Outgoing requests that have not left the phone: the shared airtime
  /// budget held the first transmission and no retry has gone out since.
  /// They show no countdown.
  final Set<int> outgoingHeld;

  /// Incoming requests: peer node id to first-seen time (ms).
  final Map<int, int> incomingSeenAtMs;

  /// Incoming requests that expired unanswered: peer node id to the time
  /// the expiry was observed (ms). Dismissible.
  final Map<int, int> expiredIncomingAtMs;

  /// Incoming requests the user accepted that have not finished
  /// connecting: peer node id to the time of the Accept tap (ms).
  final Map<int, int> acceptedAtMs;

  /// How the last request with each person ended. Kept until the user
  /// sends another request or a conversation starts.
  final Map<int, HandshakeRelationship> lastOutcome;

  const HandshakeRequestLedgerState({
    this.outgoingSentAtMs = const {},
    this.outgoingHeld = const {},
    this.incomingSeenAtMs = const {},
    this.expiredIncomingAtMs = const {},
    this.acceptedAtMs = const {},
    this.lastOutcome = const {},
  });

  HandshakeRequestLedgerState copyWith({
    Map<int, int>? outgoingSentAtMs,
    Set<int>? outgoingHeld,
    Map<int, int>? incomingSeenAtMs,
    Map<int, int>? expiredIncomingAtMs,
    Map<int, int>? acceptedAtMs,
    Map<int, HandshakeRelationship>? lastOutcome,
  }) {
    return HandshakeRequestLedgerState(
      outgoingSentAtMs: outgoingSentAtMs ?? this.outgoingSentAtMs,
      outgoingHeld: outgoingHeld ?? this.outgoingHeld,
      incomingSeenAtMs: incomingSeenAtMs ?? this.incomingSeenAtMs,
      expiredIncomingAtMs: expiredIncomingAtMs ?? this.expiredIncomingAtMs,
      acceptedAtMs: acceptedAtMs ?? this.acceptedAtMs,
      lastOutcome: lastOutcome ?? this.lastOutcome,
    );
  }
}

/// Keeps [HandshakeRequestLedgerState] in step with the protocol layer.
///
/// Kept alive from app start (main.dart listens to it), so an incoming
/// request is stamped when it arrives rather than when the screen opens,
/// and one that lapses before the screen opens still leaves a row.
class HandshakeRequestLedger extends Notifier<HandshakeRequestLedgerState> {
  /// Peers whose pending request the user answered on this phone; their
  /// disappearance from the pending list is not an expiry.
  final Set<int> _answered = <int>{};

  /// The protocol manager the state belongs to. A new manager (radio
  /// switched, Handshake turned off and on) starts with nothing pending,
  /// which is not the same as every request expiring.
  SipHandshakeManager? _manager;

  @override
  HandshakeRequestLedgerState build() {
    _manager = ref.read(sipHandshakeProvider);
    ref.listen<SipHandshakeManager?>(
      sipHandshakeProvider,
      (_, next) => _adoptManager(next),
    );
    ref.listen<List<int>>(sipPendingHandshakeProvider, _onPendingChanged);
    ref.listen<int>(sipHandshakeEpochProvider, (_, _) => _recordOutcomes());
    ref.listen<List<SipDmSession>>(
      sipActiveSessionsProvider,
      (_, sessions) => _onConversations(sessions),
    );
    return _freshState(ref.read(sipPendingHandshakeProvider));
  }

  HandshakeRequestLedgerState _freshState(List<int> pending) {
    final now = _nowMs();
    return HandshakeRequestLedgerState(
      incomingSeenAtMs: {for (final id in pending) id: now},
    );
  }

  /// Returns true when [current] replaced the manager the state was built
  /// for, after resetting the state.
  bool _adoptManager(SipHandshakeManager? current) {
    if (identical(current, _manager)) return false;
    _manager = current;
    _answered.clear();
    state = _freshState(current?.pendingRequestNodeIds ?? const []);
    return true;
  }

  void _onPendingChanged(List<int>? previous, List<int> next) {
    if (_adoptManager(ref.read(sipHandshakeProvider))) return;
    final now = _nowMs();
    final seen = Map<int, int>.of(state.incomingSeenAtMs);
    final expired = Map<int, int>.of(state.expiredIncomingAtMs);
    final nextSet = next.toSet();
    for (final id in next) {
      if (!seen.containsKey(id)) {
        seen[id] = now;
        expired.remove(id);
        _answered.remove(id);
      }
    }
    for (final id in seen.keys.toList()) {
      if (nextSet.contains(id)) continue;
      seen.remove(id);
      if (!_answered.remove(id)) {
        expired[id] = now;
      }
    }
    state = state.copyWith(
      incomingSeenAtMs: seen,
      expiredIncomingAtMs: expired,
    );
  }

  /// A conversation replaces whatever the requests with that person said.
  void _onConversations(List<SipDmSession> sessions) {
    if (sessions.isEmpty) return;
    final ids = sessions.map((s) => s.peerNodeId).toSet();
    bool touches(Map<int, Object?> map) => map.keys.any(ids.contains);
    if (!touches(state.outgoingSentAtMs) &&
        !touches(state.acceptedAtMs) &&
        !touches(state.lastOutcome)) {
      return;
    }
    state = state.copyWith(
      outgoingSentAtMs: Map<int, int>.of(state.outgoingSentAtMs)
        ..removeWhere((id, _) => ids.contains(id)),
      outgoingHeld: {...state.outgoingHeld}..removeAll(ids),
      acceptedAtMs: Map<int, int>.of(state.acceptedAtMs)
        ..removeWhere((id, _) => ids.contains(id)),
      lastOutcome: Map<int, HandshakeRelationship>.of(state.lastOutcome)
        ..removeWhere((id, _) => ids.contains(id)),
    );
  }

  /// Records that the user answered [peerNodeId]'s pending request on
  /// this phone (Accept, Decline or Block), so its removal is not shown as
  /// expired. Does nothing when no request from them is pending.
  void markAnswered(int peerNodeId) {
    if (!state.incomingSeenAtMs.containsKey(peerNodeId)) return;
    _answered.add(peerNodeId);
  }

  /// Records an Accept tap, so a connection that never finishes is
  /// explained rather than reported as an unreachable person.
  void markAccepted(int peerNodeId) {
    markAnswered(peerNodeId);
    state = state.copyWith(
      acceptedAtMs: {...state.acceptedAtMs, peerNodeId: _nowMs()},
      lastOutcome: Map<int, HandshakeRelationship>.of(state.lastOutcome)
        ..remove(peerNodeId),
    );
  }

  /// Records a Decline tap. Nothing goes over the radio for a decline.
  void markDeclined(int peerNodeId) {
    markAnswered(peerNodeId);
    state = state.copyWith(
      lastOutcome: {
        ...state.lastOutcome,
        peerNodeId: HandshakeRelationship.declinedByYou,
      },
    );
  }

  /// Records an outgoing request the user sent at [requestedAtMs].
  /// [held] is true when the airtime budget held its first transmission.
  /// The user's own request replaces an expired one from the same person.
  void recordSent(int peerNodeId, {int? requestedAtMs, bool held = false}) {
    state = state.copyWith(
      expiredIncomingAtMs: Map<int, int>.of(state.expiredIncomingAtMs)
        ..remove(peerNodeId),
      outgoingSentAtMs: {
        ...state.outgoingSentAtMs,
        peerNodeId: requestedAtMs ?? _nowMs(),
      },
      outgoingHeld: held
          ? {...state.outgoingHeld, peerNodeId}
          : ({...state.outgoingHeld}..remove(peerNodeId)),
      lastOutcome: Map<int, HandshakeRelationship>.of(state.lastOutcome)
        ..remove(peerNodeId),
    );
  }

  /// Keeps how each request ended, read when the protocol layer reports a
  /// change and before it clears the request.
  void _recordOutcomes() {
    final handshake = ref.read(sipHandshakeProvider);
    if (handshake == null || !identical(handshake, _manager)) return;
    if (state.outgoingSentAtMs.isEmpty && state.acceptedAtMs.isEmpty) return;
    final now = _nowMs();
    final outgoing = Map<int, int>.of(state.outgoingSentAtMs);
    final held = {...state.outgoingHeld};
    final accepted = Map<int, int>.of(state.acceptedAtMs);
    final outcomes = Map<int, HandshakeRelationship>.of(state.lastOutcome);
    var changed = false;
    for (final entry in state.outgoingSentAtMs.entries) {
      final protocolState = handshake.getState(entry.key);
      // Held at first, gone out with a retry since: from here on it is
      // waiting for a reply, and an unanswered end is no answer.
      if (held.contains(entry.key) && handshake.helloRetransmitted(entry.key)) {
        held.remove(entry.key);
        changed = true;
      }
      final outcome = handshakeOutcomeFor(
        protocolState,
        requestedAtMs: entry.value,
        nowMs: now,
        held: held.contains(entry.key),
      );
      final finished =
          outcome != null || protocolState == SipHandshakeState.accepted;
      if (!finished) continue;
      outgoing.remove(entry.key);
      held.remove(entry.key);
      if (outcome != null) {
        outcomes[entry.key] = outcome;
      } else {
        outcomes.remove(entry.key);
      }
      changed = true;
    }
    for (final id in state.acceptedAtMs.keys) {
      final protocolState = handshake.getState(id);
      final outcome = handshakeAcceptOutcomeFor(protocolState);
      if (outcome == null && protocolState != SipHandshakeState.accepted) {
        continue;
      }
      accepted.remove(id);
      if (outcome != null) outcomes[id] = outcome;
      changed = true;
    }
    if (!changed) return;
    state = state.copyWith(
      outgoingSentAtMs: outgoing,
      outgoingHeld: held,
      acceptedAtMs: accepted,
      lastOutcome: outcomes,
    );
  }

  /// Records that the user withdrew their request to [peerNodeId].
  void markWithdrawn(int peerNodeId) {
    state = state.copyWith(
      outgoingSentAtMs: Map<int, int>.of(state.outgoingSentAtMs)
        ..remove(peerNodeId),
      outgoingHeld: {...state.outgoingHeld}..remove(peerNodeId),
      lastOutcome: {
        ...state.lastOutcome,
        peerNodeId: HandshakeRelationship.withdrawn,
      },
    );
  }

  /// Forgets everything about requests with [peerNodeId] (used by Block).
  void forget(int peerNodeId) {
    state = state.copyWith(
      outgoingSentAtMs: Map<int, int>.of(state.outgoingSentAtMs)
        ..remove(peerNodeId),
      outgoingHeld: {...state.outgoingHeld}..remove(peerNodeId),
      expiredIncomingAtMs: Map<int, int>.of(state.expiredIncomingAtMs)
        ..remove(peerNodeId),
      acceptedAtMs: Map<int, int>.of(state.acceptedAtMs)..remove(peerNodeId),
      lastOutcome: Map<int, HandshakeRelationship>.of(state.lastOutcome)
        ..remove(peerNodeId),
    );
  }

  /// Removes an expired incoming request row.
  void dismissExpired(int peerNodeId) {
    if (!state.expiredIncomingAtMs.containsKey(peerNodeId)) return;
    state = state.copyWith(
      expiredIncomingAtMs: Map<int, int>.of(state.expiredIncomingAtMs)
        ..remove(peerNodeId),
    );
  }
}

final handshakeRequestLedgerProvider =
    NotifierProvider<HandshakeRequestLedger, HandshakeRequestLedgerState>(
      HandshakeRequestLedger.new,
    );

/// Relationship between the user and one person, in the words the
/// screens show (DESIGN 2.4).
enum HandshakeRelationship {
  /// No request either way. No label.
  none,

  /// The user sent a request and is waiting for the other person to tap
  /// Accept.
  requestSent,

  /// One side accepted and the two radios are finishing the exchange.
  connecting,

  /// The other person asked to connect and is waiting for the user.
  requestReceived,

  /// The other person's request expired before the user answered.
  requestExpired,

  /// The user's request got no answer before it expired.
  noAnswer,

  /// The other person's app answered the user's request with a decline.
  declined,

  /// The user declined the other person's request on this phone.
  declinedByYou,

  /// The user withdrew their own request on this phone.
  withdrawn,

  /// The request could not be completed.
  couldNotReach,

  /// The user accepted, but the connection was not finished; the other
  /// person may have stopped waiting.
  didNotFinish,

  /// A conversation exists.
  conversation,

  /// The user blocked this person.
  blocked,
}

/// Immutable view of one person's relationship for the UI.
@immutable
class HandshakeRelationshipView {
  final HandshakeRelationship relationship;

  /// Time left to answer an incoming request or for an outgoing request
  /// to be answered. Null when not applicable or unknown.
  final Duration? timeLeft;

  /// Remaining wait before the user can send another request. Zero when
  /// no wait applies.
  final Duration cooldown;

  /// How long ago an incoming request arrived, set once the sender's own
  /// answer window has passed. Accept is still offered, but the sender may
  /// no longer be waiting, so the screen says so instead of a countdown.
  final Duration? askedAgo;

  /// True while the user's request is held back by the shared airtime
  /// budget and has not gone out yet.
  final bool waitingForAirtime;

  const HandshakeRelationshipView({
    required this.relationship,
    this.timeLeft,
    this.cooldown = Duration.zero,
    this.askedAgo,
    this.waitingForAirtime = false,
  });

  bool get isCoolingDown => cooldown > Duration.zero;

  @override
  bool operator ==(Object other) =>
      other is HandshakeRelationshipView &&
      other.relationship == relationship &&
      other.timeLeft == timeLeft &&
      other.cooldown == cooldown &&
      other.askedAgo == askedAgo &&
      other.waitingForAirtime == waitingForAirtime;

  @override
  int get hashCode => Object.hash(
    relationship,
    timeLeft,
    cooldown,
    askedAgo,
    waitingForAirtime,
  );
}

/// Whether [state] is the initiator waiting for the other person's Accept.
bool _isAwaitingAnswer(SipHandshakeState state) =>
    state == SipHandshakeState.helloSent;

/// Whether [state] is one of the automatic steps after an Accept.
bool _isFinishing(SipHandshakeState state) => switch (state) {
  SipHandshakeState.challengeReceived ||
  SipHandshakeState.responseSent ||
  SipHandshakeState.challengeSent ||
  SipHandshakeState.responseReceived ||
  SipHandshakeState.accepted => true,
  _ => false,
};

/// Rounds [remainingMs] to whole seconds, never below zero.
Duration _wholeSeconds(int remainingMs) =>
    Duration(seconds: remainingMs <= 0 ? 0 : (remainingMs / 1000).ceil());

/// How an outgoing request ended, from the protocol [state] seen for it at
/// [nowMs], or null while it is still in progress or succeeded.
///
/// The protocol layer ends a request that ran out of time as `failed`, the
/// same as a real failure, so a failure seen once the answer window
/// ([SipConstants.handshakeTimeout]) has passed since [requestedAtMs] is
/// read as no answer. A request whose first transmission was [held] by the
/// airtime budget may never have left the phone, so it is never called
/// unanswered.
HandshakeRelationship? handshakeOutcomeFor(
  SipHandshakeState state, {
  required int requestedAtMs,
  required int nowMs,
  required bool held,
}) {
  final windowPassed =
      nowMs >= requestedAtMs + SipConstants.handshakeTimeout.inMilliseconds;
  return switch (state) {
    SipHandshakeState.declined => HandshakeRelationship.declined,
    SipHandshakeState.timedOut =>
      held
          ? HandshakeRelationship.couldNotReach
          : HandshakeRelationship.noAnswer,
    SipHandshakeState.failed || SipHandshakeState.idle =>
      !held && windowPassed
          ? HandshakeRelationship.noAnswer
          : HandshakeRelationship.couldNotReach,
    _ => null,
  };
}

/// How a request the user accepted ended, or null while it is still
/// connecting or once it succeeded.
HandshakeRelationship? handshakeAcceptOutcomeFor(SipHandshakeState state) {
  return switch (state) {
    SipHandshakeState.failed ||
    SipHandshakeState.timedOut ||
    SipHandshakeState.declined ||
    SipHandshakeState.idle => HandshakeRelationship.didNotFinish,
    _ => null,
  };
}

/// View of an incoming request first seen at [seenAtMs]: a countdown of
/// the sender's answer window ([SipConstants.handshakeTimeout]), then how
/// long ago they asked once that window has passed.
HandshakeRelationshipView handshakeIncomingRequestView({
  required int seenAtMs,
  required int nowMs,
}) {
  final remainingMs =
      seenAtMs + SipConstants.handshakeTimeout.inMilliseconds - nowMs;
  if (remainingMs > 0) {
    return HandshakeRelationshipView(
      relationship: HandshakeRelationship.requestReceived,
      timeLeft: _wholeSeconds(remainingMs),
    );
  }
  return HandshakeRelationshipView(
    relationship: HandshakeRelationship.requestReceived,
    askedAgo: Duration(milliseconds: nowMs - seenAtMs),
  );
}

/// Relationship state for one person, derived from the handshake,
/// conversation, block and cooldown providers plus the request ledger.
///
/// Accounts under the unsolicited-contact restriction never see an
/// incoming request here, matching the Requests section.
final handshakeRelationshipProvider = Provider.autoDispose
    .family<HandshakeRelationshipView, int>((ref, nodeId) {
      ref.watch(sipHandshakeEpochProvider);
      final blocked = ref.watch(blockedPeerNodeIdsProvider);
      if (blocked.contains(nodeId)) {
        return const HandshakeRelationshipView(
          relationship: HandshakeRelationship.blocked,
        );
      }
      final sessions = ref.watch(sipActiveSessionsProvider);
      if (sessions.any((s) => s.peerNodeId == nodeId)) {
        return const HandshakeRelationshipView(
          relationship: HandshakeRelationship.conversation,
        );
      }
      final restricted = ref.watch(
        ageSafetyPolicyProvider.select(
          (p) => p.shouldRestrictUnsolicitedContact,
        ),
      );
      final ledger = ref.watch(handshakeRequestLedgerProvider);
      final handshake = ref.watch(sipHandshakeProvider);
      final state = handshake?.getState(nodeId) ?? SipHandshakeState.idle;
      final now = _nowMs();

      if (state == SipHandshakeState.pendingApproval) {
        if (restricted) {
          return const HandshakeRelationshipView(
            relationship: HandshakeRelationship.none,
          );
        }
        // The sender stops waiting after handshakeTimeout, while this phone
        // keeps the request answerable for longer (pendingConsentTimeout).
        // Count down the sender's window; past it, say how long ago they
        // asked rather than promise time that may not exist. The clock is
        // also what sweeps a request whose local window has passed.
        ref.watch(handshakeClockProvider);
        final seenAt = ledger.incomingSeenAtMs[nodeId];
        if (seenAt == null) {
          return const HandshakeRelationshipView(
            relationship: HandshakeRelationship.requestReceived,
          );
        }
        return handshakeIncomingRequestView(seenAtMs: seenAt, nowMs: now);
      }
      if (_isAwaitingAnswer(state)) {
        if (ledger.outgoingHeld.contains(nodeId)) {
          return const HandshakeRelationshipView(
            relationship: HandshakeRelationship.requestSent,
            waitingForAirtime: true,
          );
        }
        final sentAt = ledger.outgoingSentAtMs[nodeId];
        if (sentAt == null) {
          return const HandshakeRelationshipView(
            relationship: HandshakeRelationship.requestSent,
          );
        }
        ref.watch(handshakeClockProvider);
        return HandshakeRelationshipView(
          relationship: HandshakeRelationship.requestSent,
          timeLeft: _wholeSeconds(
            sentAt + SipConstants.handshakeTimeout.inMilliseconds - now,
          ),
        );
      }
      if (_isFinishing(state)) {
        return const HandshakeRelationshipView(
          relationship: HandshakeRelationship.connecting,
        );
      }
      // The cooldown provider ticks every second, so it is watched only
      // while a wait is running.
      final cooling =
          (handshake?.cooldownRemaining(nodeId) ?? Duration.zero) >
          Duration.zero;
      final cooldownS = cooling
          ? ref.watch(sipHandshakeCooldownSecondsProvider(nodeId))
          : 0;
      final expired =
          !restricted && ledger.expiredIncomingAtMs.containsKey(nodeId);
      return HandshakeRelationshipView(
        relationship: expired
            ? HandshakeRelationship.requestExpired
            : ledger.lastOutcome[nodeId] ?? HandshakeRelationship.none,
        cooldown: Duration(seconds: cooldownS < 0 ? 0 : cooldownS),
      );
    });

/// Read markers for Handshake conversations: session tag to the time of
/// the newest message the user has seen (ms). In memory, like the
/// conversations themselves.
class HandshakeConversationReadMarks extends Notifier<Map<int, int>> {
  @override
  Map<int, int> build() => const {};

  /// Marks [sessionTag] read up to [timestampMs].
  void markRead(int sessionTag, int timestampMs) {
    final current = state[sessionTag];
    if (current != null && current >= timestampMs) return;
    state = {...state, sessionTag: timestampMs};
  }
}

final handshakeConversationReadMarksProvider =
    NotifierProvider<HandshakeConversationReadMarks, Map<int, int>>(
      HandshakeConversationReadMarks.new,
    );

/// Whether [history] holds a message from the other person newer than
/// [readUpToMs], the user's read marker for that conversation.
bool handshakeConversationHasUnread(
  List<SipDmHistoryEntry> history,
  int? readUpToMs,
) {
  for (final entry in history.reversed) {
    if (entry.direction != SipDmDirection.inbound) continue;
    return readUpToMs == null || entry.timestampMs > readUpToMs;
  }
  return false;
}
