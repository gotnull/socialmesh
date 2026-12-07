// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

// The peer profile: one primary action per relationship state, Technical
// details collapsed by default, and nothing transmitted until a button is
// tapped.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:socialmesh/features/nodedex/providers/nodedex_providers.dart';
import 'package:socialmesh/features/sip/providers/handshake_people_providers.dart';
import 'package:socialmesh/features/sip/providers/handshake_request_controller.dart';
import 'package:socialmesh/features/sip/widgets/handshake_peer_profile_sheet.dart';
import 'package:socialmesh/providers/age_eligibility_provider.dart';
import 'package:socialmesh/providers/peer_safety_providers.dart';
import 'package:socialmesh/providers/sip_hub_services_providers.dart';
import 'package:socialmesh/providers/sip_providers.dart';
import 'package:socialmesh/services/protocol/sip/sip_types.dart';

import 'handshake_test_harness.dart';

const _id = 0x1A2B;

Future<RecordingRequestController> _pump(
  WidgetTester tester, {
  required HandshakeRelationshipView view,
  int features = SipFeatureBits.sip1,
  bool dmAvailable = true,
  bool restricted = false,
}) async {
  tester.view.physicalSize = const Size(1200, 4000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final controller = RecordingRequestController();
  await tester.pumpWidget(
    testApp(
      HandshakePeerProfileSheet(
        nodeId: _id,
        scrollController: ScrollController(),
      ),
      overrides: [
        handshakeDisplayNameProvider(_id).overrideWith((_) => 'Sam'),
        handshakeRelationshipProvider(_id).overrideWith((_) => view),
        handshakeRequestControllerProvider.overrideWithValue(controller),
        sipDiscoveredPeersProvider.overrideWith(
          (_) => [testPeer(nodeId: _id, features: features)],
        ),
        peerServicesFullProvider(_id).overrideWith((_) => const []),
        nodeDexEntryProvider(_id).overrideWith((_) => null),
        ageSafetyPolicyProvider.overrideWith(
          (_) => restricted ? teenPolicy : adultPolicy,
        ),
        meshPrivacyDmAvailableProvider.overrideWith(
          () => DmAvailableStub(dmAvailable),
        ),
        peerSafetyManagerProvider.overrideWith(PeerSafetyStub.new),
        sipActiveSessionsProvider.overrideWith((_) => const []),
        sipHandshakeProvider.overrideWith((_) => null),
      ],
    ),
  );
  await tester.pump();
  return controller;
}

void main() {
  group('HandshakePeerProfileSheet primary action', () {
    testWidgets('no relationship: Send Handshake request with the radio '
        'line, and opening sends nothing', (tester) async {
      final controller = await _pump(
        tester,
        view: const HandshakeRelationshipView(
          relationship: HandshakeRelationship.none,
        ),
      );
      expect(find.text('Sam'), findsOneWidget);
      expect(find.text('Send Handshake request'), findsOneWidget);
      expect(find.text('This sends a request over the radio.'), findsOneWidget);
      expect(controller.calls, isEmpty, reason: 'opening transmits nothing');

      await tester.tap(find.text('Send Handshake request'));
      await tester.pump();
      expect(controller.calls, ['send:$_id']);
    });

    testWidgets('request sent: waiting words, time left and Withdraw', (
      tester,
    ) async {
      final controller = await _pump(
        tester,
        view: const HandshakeRelationshipView(
          relationship: HandshakeRelationship.requestSent,
          timeLeft: Duration(seconds: 45),
        ),
      );
      expect(find.text('Waiting for their answer'), findsOneWidget);
      expect(find.text('45 s left'), findsOneWidget);
      expect(find.text('Send Handshake request'), findsNothing);
      await tester.tap(find.text('Withdraw request'));
      await tester.pump();
      expect(controller.calls, ['withdraw:$_id']);
    });

    testWidgets('request received: Accept and Decline with time left', (
      tester,
    ) async {
      final controller = await _pump(
        tester,
        view: const HandshakeRelationshipView(
          relationship: HandshakeRelationship.requestReceived,
          timeLeft: Duration(minutes: 4, seconds: 10),
        ),
      );
      expect(find.text('Wants to connect'), findsOneWidget);
      expect(find.text('5 min left'), findsOneWidget);
      expect(find.text('Accept'), findsOneWidget);
      expect(find.text('Decline'), findsOneWidget);
      await tester.tap(find.text('Decline'));
      await tester.pump();
      expect(controller.calls, ['decline:$_id']);
    });

    testWidgets('a late Accept on an expired request gives feedback and '
        'accepts nothing', (tester) async {
      await _pump(
        tester,
        view: const HandshakeRelationshipView(
          relationship: HandshakeRelationship.requestReceived,
        ),
      );
      // sipHandshakeProvider is null, so the request is no longer pending.
      await tester.tap(find.text('Accept'));
      await tester.pump();
      expect(
        find.text('This request has expired. Ask them to send a new one.'),
        findsOneWidget,
      );
    });

    testWidgets('conversation: Open conversation', (tester) async {
      await _pump(
        tester,
        view: const HandshakeRelationshipView(
          relationship: HandshakeRelationship.conversation,
        ),
      );
      expect(find.text('Open conversation'), findsOneWidget);
      expect(find.text('Send Handshake request'), findsNothing);
    });

    testWidgets('declined: says so and offers a new request', (tester) async {
      await _pump(
        tester,
        view: const HandshakeRelationshipView(
          relationship: HandshakeRelationship.declined,
        ),
      );
      expect(find.text('Declined'), findsOneWidget);
      expect(find.text('Send Handshake request'), findsOneWidget);
    });

    testWidgets('cooldown: the wait and its reason replace the button', (
      tester,
    ) async {
      await _pump(
        tester,
        view: const HandshakeRelationshipView(
          relationship: HandshakeRelationship.noAnswer,
          cooldown: Duration(seconds: 90),
        ),
      );
      expect(find.text('No answer. Your request expired.'), findsOneWidget);
      expect(find.text('You can ask again in 2 min'), findsOneWidget);
      expect(
        find.text(
          'Requests are spaced out so everyone gets a fair share of the radio.',
        ),
        findsOneWidget,
      );
      expect(find.text('Send Handshake request'), findsNothing);
    });

    testWidgets('requests turned off: no button, says where to turn on', (
      tester,
    ) async {
      await _pump(
        tester,
        view: const HandshakeRelationshipView(
          relationship: HandshakeRelationship.none,
        ),
        dmAvailable: false,
      );
      expect(find.text('Send Handshake request'), findsNothing);
      expect(
        find.text('Handshake requests are turned off in Handshake settings.'),
        findsOneWidget,
      );
    });

    testWidgets('restricted account: no request and no Accept', (tester) async {
      await _pump(
        tester,
        view: const HandshakeRelationshipView(
          relationship: HandshakeRelationship.requestReceived,
        ),
        restricted: true,
      );
      expect(find.text('Accept'), findsNothing);
    });
  });

  group('HandshakePeerProfileSheet content', () {
    testWidgets('Technical details are collapsed by default', (tester) async {
      await _pump(
        tester,
        view: const HandshakeRelationshipView(
          relationship: HandshakeRelationship.none,
        ),
      );
      expect(find.text('Node ID'), findsNothing);
      expect(find.text('Packet size hint'), findsNothing);
      expect(find.text('!00001A2B'), findsNothing);

      await tester.tap(find.text('Technical details'));
      await tester.pump();
      expect(find.text('Node ID'), findsOneWidget);
      expect(find.text('!00001A2B'), findsOneWidget);
      expect(find.text('Capability bits (bitmask)'), findsOneWidget);
      expect(find.text('Packet size hint'), findsOneWidget);
    });

    testWidgets('Together you can lists plain outcomes from capability bits', (
      tester,
    ) async {
      await _pump(
        tester,
        view: const HandshakeRelationshipView(
          relationship: HandshakeRelationship.none,
        ),
        features:
            SipFeatureBits.sip1 |
            SipFeatureBits.dmInkV1 |
            SipFeatureBits.dmPlayV1 |
            SipFeatureBits.dmSignalV1,
      );
      expect(find.text('Together you can'.toUpperCase()), findsOneWidget);
      expect(find.text('Chat'), findsOneWidget);
      expect(find.text('Sketch'), findsOneWidget);
      expect(find.text('Play games'), findsOneWidget);
      expect(find.text('Morse and tunes'), findsOneWidget);
    });

    testWidgets('shows no key status and no Verified label', (tester) async {
      await _pump(
        tester,
        view: const HandshakeRelationshipView(
          relationship: HandshakeRelationship.conversation,
        ),
      );
      expect(find.textContaining('Verified'), findsNothing);
      expect(find.textContaining('Key'), findsNothing);
    });

    testWidgets('Block is offered as a secondary action', (tester) async {
      await _pump(
        tester,
        view: const HandshakeRelationshipView(
          relationship: HandshakeRelationship.none,
        ),
      );
      expect(find.widgetWithText(TextButton, 'Block'), findsOneWidget);
    });
  });
}
