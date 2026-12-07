// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

// Every Handshake state has distinct words, and reachability is history
// ("Last heard"), never presence.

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
        HandshakeRelationship.couldNotReach,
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

  test('time left reads in minutes, then seconds', () {
    expect(
      handshakeTimeLeftLabel(l10n, const Duration(minutes: 4, seconds: 1)),
      '5 min left',
    );
    expect(
      handshakeTimeLeftLabel(l10n, const Duration(seconds: 45)),
      '45 s left',
    );
    expect(handshakeTimeLeftLabel(l10n, Duration.zero), '1 s left');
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
    expect(handshakeRequestTimingLabel(l10n, fresh), '45 s left');
    expect(fresh.askedAgo, isNull);

    final stale = handshakeIncomingRequestView(
      seenAtMs: seenAt,
      nowMs: seenAt + 3 * 60 * 1000,
    );
    expect(stale.relationship, HandshakeRelationship.requestReceived);
    expect(stale.timeLeft, isNull);
    expect(
      handshakeRequestTimingLabel(l10n, stale),
      'Asked 3 min ago. They may have stopped waiting.',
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
      'Last heard 4 min ago',
    );
    expect(
      handshakeLastHeardLabel(l10n, now - 90 * 60 * 1000, now),
      'Last heard 1 h ago',
    );
    expect(
      handshakeLastHeardLabel(l10n, now - 121 * 60 * 1000, now),
      'Not heard recently',
    );
  });

  test('chat expiry is said in words', () {
    expect(
      handshakeChatEndsLabel(l10n, const Duration(hours: 23, minutes: 5)),
      'Chat ends in 23 h',
    );
    expect(
      handshakeChatEndsLabel(l10n, const Duration(minutes: 40)),
      'Chat ends in 40 min',
    );
  });

  test(
    'a finished request keeps its outcome; withdrawing is not a failure',
    () {
      expect(
        handshakeOutcomeFor(SipHandshakeState.declined, withdrawn: false),
        HandshakeRelationship.declined,
      );
      expect(
        handshakeOutcomeFor(SipHandshakeState.timedOut, withdrawn: false),
        HandshakeRelationship.noAnswer,
      );
      expect(
        handshakeOutcomeFor(SipHandshakeState.failed, withdrawn: false),
        HandshakeRelationship.couldNotReach,
      );
      expect(
        handshakeOutcomeFor(SipHandshakeState.failed, withdrawn: true),
        isNull,
      );
      expect(
        handshakeOutcomeFor(SipHandshakeState.helloSent, withdrawn: false),
        isNull,
      );
    },
  );

  test('cooldown says when the user can ask again', () {
    expect(
      handshakeCooldownLabel(l10n, const Duration(seconds: 110)),
      'You can ask again in 2 min',
    );
    expect(
      handshakeCooldownLabel(l10n, const Duration(seconds: 30)),
      'You can ask again in 30 s',
    );
  });
}
