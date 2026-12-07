// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

// Presentation state for the Handshake screen: one display name per
// person, request timing observed on this phone, and the relationship
// state shown in words on every surface.
//
// Everything here is a read of the protocol providers. Nothing in this
// file transmits; sending lives in handshake_request_controller.dart.

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../providers/app_providers.dart';
import '../../../providers/peer_safety_providers.dart';
import '../../../providers/sip_providers.dart';
import '../../../services/protocol/sip/sip_constants.dart';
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

/// One-second tick that drives request countdowns. autoDispose so the
/// timer stops when no countdown is on screen.
final handshakeClockProvider = StreamProvider.autoDispose<int>((ref) {
  return Stream<int>.periodic(const Duration(seconds: 1), (i) => i);
});

int _nowMs() => DateTime.now().millisecondsSinceEpoch;

/// Request timing observed on this phone.
///
/// The protocol layer keeps its own timestamps private, so the
/// presentation layer records when it first saw each incoming request
/// and when the user sent each outgoing one. Incoming requests that
/// disappear without an Accept, Decline or Block from this phone are kept
/// as expired rows until the user dismisses them.
@immutable
class HandshakeRequestLedgerState {
  /// Outgoing requests sent from this phone: peer node id to send time (ms).
  final Map<int, int> outgoingSentAtMs;

  /// Incoming requests: peer node id to first-seen time (ms).
  final Map<int, int> incomingSeenAtMs;

  /// Incoming requests that expired unanswered: peer node id to the time
  /// the expiry was observed (ms). Dismissible.
  final Map<int, int> expiredIncomingAtMs;

  /// Outgoing requests the user withdrew on this phone. The protocol layer
  /// ends a withdrawn request the same way as a failed one, so this keeps
  /// the screen from calling it a failure.
  final Set<int> withdrawn;

  /// How the user's last request to each person ended (declined, no
  /// answer, could not reach). The protocol layer clears a finished
  /// request within seconds, so the outcome is kept here until the user
  /// sends another request or a conversation starts.
  final Map<int, HandshakeRelationship> lastOutcome;

  const HandshakeRequestLedgerState({
    this.outgoingSentAtMs = const {},
    this.incomingSeenAtMs = const {},
    this.expiredIncomingAtMs = const {},
    this.withdrawn = const {},
    this.lastOutcome = const {},
  });

  HandshakeRequestLedgerState copyWith({
    Map<int, int>? outgoingSentAtMs,
    Map<int, int>? incomingSeenAtMs,
    Map<int, int>? expiredIncomingAtMs,
    Set<int>? withdrawn,
    Map<int, HandshakeRelationship>? lastOutcome,
  }) {
    return HandshakeRequestLedgerState(
      outgoingSentAtMs: outgoingSentAtMs ?? this.outgoingSentAtMs,
      incomingSeenAtMs: incomingSeenAtMs ?? this.incomingSeenAtMs,
      expiredIncomingAtMs: expiredIncomingAtMs ?? this.expiredIncomingAtMs,
      withdrawn: withdrawn ?? this.withdrawn,
      lastOutcome: lastOutcome ?? this.lastOutcome,
    );
  }
}

/// Keeps [HandshakeRequestLedgerState] in step with the pending-request
/// list. Kept alive so timings survive leaving and reopening the screen.
class HandshakeRequestLedger extends Notifier<HandshakeRequestLedgerState> {
  /// Peers whose pending request the user answered on this phone; their
  /// disappearance from the pending list is not an expiry.
  final Set<int> _answered = <int>{};

  @override
  HandshakeRequestLedgerState build() {
    ref.listen<List<int>>(sipPendingHandshakeProvider, _onPendingChanged);
    ref.listen<int>(sipHandshakeEpochProvider, (_, _) => _recordOutcomes());
    final now = _nowMs();
    final pending = ref.read(sipPendingHandshakeProvider);
    return HandshakeRequestLedgerState(
      incomingSeenAtMs: {for (final id in pending) id: now},
    );
  }

  void _onPendingChanged(List<int>? previous, List<int> next) {
    final now = _nowMs();
    final seen = Map<int, int>.of(state.incomingSeenAtMs);
    final expired = Map<int, int>.of(state.expiredIncomingAtMs);
    final nextSet = next.toSet();
    for (final id in next) {
      if (!seen.containsKey(id)) {
        seen[id] = now;
        expired.remove(id);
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

  /// Records that the user answered [peerNodeId]'s request on this phone
  /// (Accept, Decline or Block), so its removal is not shown as expired.
  void markAnswered(int peerNodeId) {
    _answered.add(peerNodeId);
  }

  /// Records an outgoing request sent from this phone.
  void recordSent(int peerNodeId) {
    state = state.copyWith(
      outgoingSentAtMs: {...state.outgoingSentAtMs, peerNodeId: _nowMs()},
      withdrawn: {...state.withdrawn}..remove(peerNodeId),
      lastOutcome: Map<int, HandshakeRelationship>.of(state.lastOutcome)
        ..remove(peerNodeId),
    );
  }

  /// Keeps how each outgoing request ended, read at the moment the
  /// protocol layer reports the change and before it clears the request.
  void _recordOutcomes() {
    final handshake = ref.read(sipHandshakeProvider);
    if (handshake == null || state.outgoingSentAtMs.isEmpty) return;
    Map<int, HandshakeRelationship>? outcomes;
    for (final id in state.outgoingSentAtMs.keys) {
      final outcome = handshakeOutcomeFor(
        handshake.getState(id),
        withdrawn: state.withdrawn.contains(id),
      );
      if (outcome == null || state.lastOutcome[id] == outcome) continue;
      outcomes ??= Map<int, HandshakeRelationship>.of(state.lastOutcome);
      outcomes[id] = outcome;
    }
    if (outcomes != null) state = state.copyWith(lastOutcome: outcomes);
  }

  /// Records that the user withdrew their request to [peerNodeId].
  void markWithdrawn(int peerNodeId) {
    state = state.copyWith(
      outgoingSentAtMs: Map<int, int>.of(state.outgoingSentAtMs)
        ..remove(peerNodeId),
      withdrawn: {...state.withdrawn, peerNodeId},
    );
  }

  /// Forgets an outgoing request.
  void clearSent(int peerNodeId) {
    if (!state.outgoingSentAtMs.containsKey(peerNodeId)) return;
    state = state.copyWith(
      outgoingSentAtMs: Map<int, int>.of(state.outgoingSentAtMs)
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

  /// The other person declined the user's request.
  declined,

  /// The request could not be completed.
  couldNotReach,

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

  const HandshakeRelationshipView({
    required this.relationship,
    this.timeLeft,
    this.cooldown = Duration.zero,
    this.askedAgo,
  });

  bool get isCoolingDown => cooldown > Duration.zero;

  @override
  bool operator ==(Object other) =>
      other is HandshakeRelationshipView &&
      other.relationship == relationship &&
      other.timeLeft == timeLeft &&
      other.cooldown == cooldown &&
      other.askedAgo == askedAgo;

  @override
  int get hashCode => Object.hash(relationship, timeLeft, cooldown, askedAgo);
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

/// The finished outcome a protocol [state] represents for a request the
/// user sent, or null while it is still in progress or never started.
HandshakeRelationship? handshakeOutcomeFor(
  SipHandshakeState state, {
  required bool withdrawn,
}) {
  return switch (state) {
    SipHandshakeState.declined => HandshakeRelationship.declined,
    SipHandshakeState.timedOut => HandshakeRelationship.noAnswer,
    SipHandshakeState.failed =>
      withdrawn ? null : HandshakeRelationship.couldNotReach,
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
final handshakeRelationshipProvider = Provider.autoDispose
    .family<HandshakeRelationshipView, int>((ref, nodeId) {
      ref.watch(sipHandshakeEpochProvider);
      ref.watch(handshakeClockProvider);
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
      final cooldownS = ref.watch(sipHandshakeCooldownSecondsProvider(nodeId));
      final cooldown = Duration(seconds: cooldownS < 0 ? 0 : cooldownS);
      final ledger = ref.watch(handshakeRequestLedgerProvider);
      // getState is read directly so an expired request is swept on the
      // clock tick rather than waiting for the next protocol event.
      final state =
          ref.watch(sipHandshakeProvider)?.getState(nodeId) ??
          SipHandshakeState.idle;
      final now = _nowMs();

      if (state == SipHandshakeState.pendingApproval) {
        // The sender stops waiting after handshakeTimeout, while this phone
        // keeps the request answerable for longer (pendingConsentTimeout).
        // Count down the sender's window; past it, say how long ago they
        // asked rather than promise time that may not exist.
        final seenAt = ledger.incomingSeenAtMs[nodeId];
        if (seenAt == null) {
          return const HandshakeRelationshipView(
            relationship: HandshakeRelationship.requestReceived,
          );
        }
        return handshakeIncomingRequestView(seenAtMs: seenAt, nowMs: now);
      }
      if (_isAwaitingAnswer(state)) {
        final sentAt = ledger.outgoingSentAtMs[nodeId];
        return HandshakeRelationshipView(
          relationship: HandshakeRelationship.requestSent,
          timeLeft: sentAt == null
              ? null
              : _wholeSeconds(
                  sentAt + SipConstants.handshakeTimeout.inMilliseconds - now,
                ),
        );
      }
      if (_isFinishing(state)) {
        return const HandshakeRelationshipView(
          relationship: HandshakeRelationship.connecting,
        );
      }
      final relationship = switch (state) {
        SipHandshakeState.declined => HandshakeRelationship.declined,
        SipHandshakeState.failed =>
          ledger.withdrawn.contains(nodeId)
              ? HandshakeRelationship.none
              : HandshakeRelationship.couldNotReach,
        SipHandshakeState.timedOut =>
          ledger.expiredIncomingAtMs.containsKey(nodeId)
              ? HandshakeRelationship.requestExpired
              : HandshakeRelationship.noAnswer,
        _ =>
          ledger.expiredIncomingAtMs.containsKey(nodeId)
              ? HandshakeRelationship.requestExpired
              : ledger.lastOutcome[nodeId] ?? HandshakeRelationship.none,
      };
      return HandshakeRelationshipView(
        relationship: relationship,
        cooldown: cooldown,
      );
    });
