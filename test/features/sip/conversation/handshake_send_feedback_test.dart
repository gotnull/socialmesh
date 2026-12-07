// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

// The shared refusal mapper and fill meter: every router refusal has its
// own reason, nothing falls through to "conversation has ended", and the
// fill meter speaks words with the exact size one tap away.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:socialmesh/features/sip/widgets/handshake_send_feedback.dart';
import 'package:socialmesh/l10n/app_localizations_en.dart';
import 'package:socialmesh/services/protocol/sip/sip_dm.dart';

import '../widgets/handshake_test_harness.dart';

void main() {
  final l10n = AppLocalizationsEn();

  group('handshakeNotSentReasonFor', () {
    test('each refusal maps to its own reason', () {
      expect(
        handshakeNotSentReasonFor(SipDmSendError.peerBlocked),
        HandshakeNotSentReason.blocked,
      );
      expect(
        handshakeNotSentReasonFor(SipDmSendError.peerRateLimited),
        HandshakeNotSentReason.tooFast,
      );
      expect(
        handshakeNotSentReasonFor(SipDmSendError.budgetExhausted),
        HandshakeNotSentReason.airtime,
      );
      expect(
        handshakeNotSentReasonFor(SipDmSendError.textTooLong),
        HandshakeNotSentReason.tooLong,
      );
      expect(
        handshakeNotSentReasonFor(SipDmSendError.peerUnsupported),
        HandshakeNotSentReason.unsupported,
      );
    });

    test('only a closed or unknown conversation reads as ended', () {
      for (final error in SipDmSendError.values) {
        final ended =
            handshakeNotSentReasonFor(error) == HandshakeNotSentReason.ended;
        expect(
          ended,
          error == SipDmSendError.sessionClosed ||
              error == SipDmSendError.sessionNotFound,
          reason: error.name,
        );
      }
      expect(handshakeNotSentReasonFor(null), HandshakeNotSentReason.failed);
    });

    test('every sentence starts with "Not sent:"', () {
      for (final reason in HandshakeNotSentReason.values) {
        expect(handshakeNotSentText(l10n, reason), startsWith('Not sent:'));
      }
    });
  });

  group('handshakeFillWords', () {
    test('words follow the share of the limit used', () {
      expect(handshakeFillWords(l10n, 10, 100), l10n.handshakeFillPlenty);
      expect(handshakeFillWords(l10n, 75, 100), l10n.handshakeFillNearlyFull);
      expect(handshakeFillWords(l10n, 100, 100), l10n.handshakeFillFull);
      expect(handshakeFillWords(l10n, 101, 100), l10n.handshakeFillTooMuch);
    });
  });

  group('widgets', () {
    testWidgets('notice offers Try again and calls it', (tester) async {
      var retries = 0;
      await tester.pumpWidget(
        testApp(
          HandshakeNotSentNotice(
            reason: HandshakeNotSentReason.airtime,
            onRetry: () => retries++,
          ),
          overrides: const [],
        ),
      );
      expect(find.text(l10n.handshakeNotSentAirtime), findsOneWidget);
      await tester.tap(find.text(l10n.handshakeTryAgain));
      expect(retries, 1);
    });

    testWidgets('fill meter hides the byte count until tapped', (tester) async {
      await tester.pumpWidget(
        testApp(
          const HandshakeFillMeter(used: 90, max: 100),
          overrides: const [],
        ),
      );
      expect(find.text(l10n.handshakeFillNearlyFull), findsOneWidget);
      expect(find.text(l10n.handshakeFillDetail(90, 100)), findsNothing);
      await tester.tap(find.byType(HandshakeFillMeter));
      await tester.pump();
      expect(find.text(l10n.handshakeFillDetail(90, 100)), findsOneWidget);
    });

    testWidgets('both lay out at the largest text size on a 375pt phone', (
      tester,
    ) async {
      usePhoneSurface(tester);
      await tester.pumpWidget(
        testApp(
          Column(
            children: [
              HandshakeNotSentNotice(
                reason: HandshakeNotSentReason.airtime,
                onRetry: () {},
              ),
              const HandshakeFillMeter(used: 120, max: 100),
            ],
          ),
          textScaler: largestTextScaler,
          overrides: const [],
        ),
      );
      expect(tester.takeException(), isNull);
    });
  });
}
