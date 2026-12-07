// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

// Every Handshake state has distinct words in full (no abbreviated units),
// and reachability is history ("Last heard"), never presence.

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:socialmesh/features/sip/providers/handshake_people_providers.dart';
import 'package:socialmesh/features/sip/widgets/handshake_status_text.dart';
import 'package:socialmesh/services/protocol/sip/sip_handshake.dart';
import 'package:socialmesh/l10n/app_localizations.dart';

void main() {
  final l10n = lookupAppLocalizations(const Locale('en'));

  String? label(HandshakeRelationship r) => handshakeRelationshipLabel(
    l10n,
    HandshakeRelationshipView(relationship: r),
  );

  test('terminal and in-progress states use distinct words', () {
    final words = {
      for (final r in [
        HandshakeRelationship.requestSent,
        HandshakeRelationship.connecting,
        HandshakeRelationship.requestReceived,
        HandshakeRelationship.requestExpired,
        HandshakeRelationship.noAnswer,
        HandshakeRelationship.declined,
        HandshakeRelationship.declinedByYou,
        HandshakeRelationship.withdrawn,
        HandshakeRelationship.couldNotReach,
        HandshakeRelationship.didNotFinish,
        HandshakeRelationship.blocked,
      ])
        r: label(r),
    };
    expect(words.values.toSet(), hasLength(words.length));
    expect(
      words[HandshakeRelationship.requestSent],
      'Waiting for their answer',
    );
    expect(words[HandshakeRelationship.declined], 'Declined');
    expect(
      words[HandshakeRelationship.noAnswer],
      'No answer. Your request expired.',
    );
    expect(words[HandshakeRelationship.couldNotReach], 'Could not reach them');
    expect(label(HandshakeRelationship.none), isNull);
  });

  test('a request held by the airtime budget says so, not waiting', () {
    expect(
      handshakeRelationshipLabel(
        l10n,
        const HandshakeRelationshipView(
          relationship: HandshakeRelationship.requestSent,
          waitingForAirtime: true,
        ),
      ),
      'Waiting for airtime',
    );
  });

  test('time left reads in whole minutes, rounded down, then "less than a '
      'minute"', () {
    expect(
      handshakeTimeLeftLabel(l10n, const Duration(minutes: 4, seconds: 59)),
      '4 minutes left',
    );
    expect(
      handshakeTimeLeftLabel(l10n, const Duration(minutes: 1)),
      '1 minute left',
    );
    expect(
      handshakeTimeLeftLabel(l10n, const Duration(seconds: 45)),
      'Less than a minute left',
    );
    expect(handshakeTimeLeftLabel(l10n, null), isNull);
  });

  test('an incoming request counts down the sender window, then says how '
      'long ago they asked', () {
    const seenAt = 1000000;
    final fresh = handshakeIncomingRequestView(
      seenAtMs: seenAt,
      nowMs: seenAt + 15 * 1000,
    );
    expect(fresh.relationship, HandshakeRelationship.requestReceived);
    expect(handshakeRequestTimingLabel(l10n, fresh), 'Less than a minute left');
    expect(fresh.askedAgo, isNull);

    final stale = handshakeIncomingRequestView(
      seenAtMs: seenAt,
      nowMs: seenAt + 3 * 60 * 1000,
    );
    expect(stale.relationship, HandshakeRelationship.requestReceived);
    expect(stale.timeLeft, isNull);
    expect(
      handshakeRequestTimingLabel(l10n, stale),
      'Asked 3 minutes ago. They may have stopped waiting.',
    );
  });

  test('last heard is history, and "Not heard recently" past two hours', () {
    const now = 10 * 60 * 60 * 1000;
    expect(
      handshakeLastHeardLabel(l10n, now - 10 * 1000, now),
      'Last heard just now',
    );
    expect(
      handshakeLastHeardLabel(l10n, now - 4 * 60 * 1000, now),
      'Last heard 4 minutes ago',
    );
    expect(
      handshakeLastHeardLabel(l10n, now - 90 * 60 * 1000, now),
      'Last heard 1 hour ago',
    );
    expect(
      handshakeLastHeardLabel(l10n, now - 121 * 60 * 1000, now),
      'Not heard recently',
    );
    expect(handshakeLastHeardLabel(l10n, null, now), 'Not heard recently');
  });

  test('chat expiry is said in words', () {
    expect(
      handshakeChatEndsLabel(l10n, const Duration(hours: 23, minutes: 5)),
      'Chat ends in 23 hours',
    );
    expect(
      handshakeChatEndsLabel(l10n, const Duration(minutes: 40)),
      'Chat ends in 40 minutes',
    );
  });

  group('outcome of an outgoing request', () {
    const sentAt = 1000000;
    const window = 60 * 1000;
    HandshakeRelationship? outcome(
      SipHandshakeState state, {
      int after = 0,
      bool held = false,
    }) => handshakeOutcomeFor(
      state,
      requestedAtMs: sentAt,
      nowMs: sentAt + after,
      held: held,
    );

    test('declined and timed out keep their words', () {
      expect(
        outcome(SipHandshakeState.declined),
        HandshakeRelationship.declined,
      );
      expect(
        outcome(SipHandshakeState.timedOut, after: window),
        HandshakeRelationship.noAnswer,
      );
    });

    test('a failure once the answer window has passed is no answer, not '
        '"could not reach"', () {
      expect(
        outcome(SipHandshakeState.failed, after: window),
        HandshakeRelationship.noAnswer,
      );
      expect(
        outcome(SipHandshakeState.failed, after: 5000),
        HandshakeRelationship.couldNotReach,
      );
    });

    test('a request the airtime budget held is never called unanswered', () {
      expect(
        outcome(SipHandshakeState.failed, after: window, held: true),
        HandshakeRelationship.couldNotReach,
      );
      expect(
        outcome(SipHandshakeState.timedOut, after: window, held: true),
        HandshakeRelationship.couldNotReach,
      );
    });

    test('in progress has no outcome', () {
      expect(outcome(SipHandshakeState.helloSent), isNull);
      expect(outcome(SipHandshakeState.accepted), isNull);
    });
  });

  test('an accepted request that never finishes is explained', () {
    expect(
      handshakeAcceptOutcomeFor(SipHandshakeState.failed),
      HandshakeRelationship.didNotFinish,
    );
    expect(handshakeAcceptOutcomeFor(SipHandshakeState.challengeSent), isNull);
    expect(handshakeAcceptOutcomeFor(SipHandshakeState.accepted), isNull);
  });

  test('cooldown says when the user can ask again, never understated', () {
    expect(
      handshakeCooldownLabel(l10n, const Duration(seconds: 110)),
      'You can ask again in 2 minutes',
    );
    expect(
      handshakeCooldownLabel(l10n, const Duration(seconds: 61)),
      'You can ask again in 2 minutes',
    );
    expect(
      handshakeCooldownLabel(l10n, const Duration(seconds: 30)),
      'You can ask again in less than a minute',
    );
  });
}
