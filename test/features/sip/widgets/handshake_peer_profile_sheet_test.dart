// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

// The peer profile: one status line and one action per relationship
// state, sending only with a connected radio, Technical details collapsed
// by default, a close button screen readers reach, nothing transmitted
// until a button is tapped, and a layout that holds at the largest text
// size on a 375pt phone.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:socialmesh/features/nodedex/providers/nodedex_providers.dart';
import 'package:socialmesh/features/sip/providers/handshake_people_providers.dart';
import 'package:socialmesh/features/sip/providers/handshake_request_controller.dart';
import 'package:socialmesh/features/sip/widgets/handshake_peer_profile_sheet.dart';
import 'package:socialmesh/providers/accessibility_providers.dart';
import 'package:socialmesh/providers/age_eligibility_provider.dart';
import 'package:socialmesh/providers/app_providers.dart';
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
  bool connected = true,
  double width = 1200,
  TextScaler textScaler = TextScaler.noScaling,
}) async {
  usePhoneSurface(tester, width: width);
  final controller = RecordingRequestController();
  await tester.pumpWidget(
    testApp(
      HandshakePeerProfileSheet(
        nodeId: _id,
        scrollController: ScrollController(),
      ),
      textScaler: textScaler,
      overrides: [
        isLinkConnectedProvider.overrideWith((_) => connected),
        useSystemTextScaleProvider.overrideWith((_) => false),
        handshakeLastHeardMsProvider(_id)
            .overrideWith((_) => DateTime.now().millisecondsSinceEpoch),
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
      expect(find.text('Last heard just now'), findsOneWidget);
      expect(find.text('Send Handshake request'), findsOneWidget);
      expect(find.text('This sends a request over the radio.'), findsOneWidget);
      expect(
        find.textContaining('Exclusive to SocialMesh'),
        findsOneWidget,
        reason: 'brand line for someone never contacted',
      );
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
      expect(find.text('Less than a minute left'), findsOneWidget);
      expect(find.text('Send Handshake request'), findsNothing);
      expect(
        find.textContaining('cannot be recalled'),
        findsOneWidget,
        reason: 'the recall line goes wherever Withdraw appears',
      );
      expect(find.textContaining('ask again 2 minutes after'), findsOneWidget);
      expect(find.bySemanticsLabel('Withdraw request to Sam'), findsOneWidget);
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
      expect(find.text('4 minutes left'), findsOneWidget);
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
      expect(find.text('This request has expired.'), findsOneWidget);
      expect(find.text('Send them a request'), findsOneWidget);
    });

    testWidgets('no radio: Accept is off and says why; Decline still works', (
      tester,
    ) async {
      final controller = await _pump(
        tester,
        view: const HandshakeRelationshipView(
          relationship: HandshakeRelationship.requestReceived,
        ),
        connected: false,
      );
      expect(find.text('Connect a radio to use Handshake.'), findsOneWidget);
      await tester.tap(find.text('Accept'));
      await tester.pump();
      expect(find.text('This request has expired.'), findsNothing);
      await tester.tap(find.text('Decline'));
      await tester.pump();
      expect(controller.calls, ['decline:$_id']);
    });

    testWidgets('no radio: Send stays in place, disabled, with the reason', (
      tester,
    ) async {
      final controller = await _pump(
        tester,
        view: const HandshakeRelationshipView(
          relationship: HandshakeRelationship.none,
        ),
        connected: false,
      );
      expect(find.text('Connect a radio to use Handshake.'), findsOneWidget);
      await tester.tap(find.text('Send Handshake request'));
      await tester.pump();
      expect(controller.calls, isEmpty);
    });

    testWidgets('connecting: says what is happening and how long it takes', (
      tester,
    ) async {
      await _pump(
        tester,
        view: const HandshakeRelationshipView(
          relationship: HandshakeRelationship.connecting,
        ),
      );
      expect(find.text('Connecting'), findsOneWidget);
      expect(find.textContaining('up to a minute'), findsOneWidget);
    });

    testWidgets('a request held by the airtime budget says so, with no '
        'countdown', (tester) async {
      await _pump(
        tester,
        view: const HandshakeRelationshipView(
          relationship: HandshakeRelationship.requestSent,
          waitingForAirtime: true,
        ),
      );
      expect(find.text('Waiting for airtime'), findsOneWidget);
      expect(find.textContaining('minute left'), findsNothing);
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

    testWidgets('cooldown: what happened, the wait and its reason, with the '
        'button kept in place and disabled', (tester) async {
      final controller = await _pump(
        tester,
        view: const HandshakeRelationshipView(
          relationship: HandshakeRelationship.noAnswer,
          cooldown: Duration(seconds: 90),
        ),
      );
      expect(find.text('No answer. Your request expired.'), findsOneWidget);
      expect(find.text('You can ask again in 2 minutes'), findsOneWidget);
      expect(
        find.text(
          'Requests are spaced out so everyone gets a fair share of the radio.',
        ),
        findsOneWidget,
      );
      await tester.tap(find.text('Send Handshake request'));
      await tester.pump();
      expect(controller.calls, isEmpty);
    });

    testWidgets('after withdrawing, the wait is not blamed on fairness', (
      tester,
    ) async {
      await _pump(
        tester,
        view: const HandshakeRelationshipView(
          relationship: HandshakeRelationship.withdrawn,
          cooldown: Duration(seconds: 90),
        ),
      );
      expect(find.text('You withdrew your request'), findsOneWidget);
      expect(find.text('You can ask again in 2 minutes'), findsOneWidget);
      expect(find.textContaining('fair share'), findsNothing);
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

    testWidgets('restricted account: no request, no Accept, and one '
        'sentence saying why', (tester) async {
      await _pump(
        tester,
        // The relationship provider never reports a request to a
        // restricted account; the profile shows the plain state.
        view: const HandshakeRelationshipView(
          relationship: HandshakeRelationship.none,
        ),
        restricted: true,
      );
      expect(find.text('Accept'), findsNothing);
      expect(find.text('Wants to connect'), findsNothing);
      expect(find.text('Send Handshake request'), findsNothing);
      expect(
        find.text('Handshake requests are not available on this account.'),
        findsOneWidget,
      );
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

    testWidgets('Block is offered as a secondary action, named for screen '
        'readers', (tester) async {
      await _pump(
        tester,
        view: const HandshakeRelationshipView(
          relationship: HandshakeRelationship.none,
        ),
      );
      expect(find.widgetWithText(TextButton, 'Block'), findsOneWidget);
      expect(find.bySemanticsLabel('Block Sam'), findsOneWidget);
    });

    testWidgets('a labelled close button is in the header', (tester) async {
      await _pump(
        tester,
        view: const HandshakeRelationshipView(
          relationship: HandshakeRelationship.none,
        ),
      );
      expect(find.byTooltip('Close'), findsOneWidget);
    });

    testWidgets('Technical details is a button that says whether it is '
        'expanded', (tester) async {
      await _pump(
        tester,
        view: const HandshakeRelationshipView(
          relationship: HandshakeRelationship.none,
        ),
      );
      final handle = tester.ensureSemantics();
      final finder = find.bySemanticsLabel('Technical details');
      expect(
        tester.getSemantics(finder),
        matchesSemantics(
          label: 'Technical details',
          isButton: true,
          hasExpandedState: true,
          hasTapAction: true,
        ),
      );
      handle.dispose();
    });
  });

  group('largest text size on a 375pt phone', () {
    for (final view in const [
      HandshakeRelationshipView(relationship: HandshakeRelationship.none),
      HandshakeRelationshipView(
        relationship: HandshakeRelationship.requestSent,
        timeLeft: Duration(seconds: 40),
      ),
      HandshakeRelationshipView(
        relationship: HandshakeRelationship.requestReceived,
        timeLeft: Duration(seconds: 40),
      ),
      HandshakeRelationshipView(relationship: HandshakeRelationship.connecting),
      HandshakeRelationshipView(
        relationship: HandshakeRelationship.noAnswer,
        cooldown: Duration(seconds: 90),
      ),
      HandshakeRelationshipView(
        relationship: HandshakeRelationship.conversation,
      ),
    ]) {
      testWidgets('${view.relationship.name}: no overflow', (tester) async {
        await _pump(
          tester,
          view: view,
          width: 375,
          textScaler: largestTextScaler,
          features:
              SipFeatureBits.sip1 |
              SipFeatureBits.dmInkV1 |
              SipFeatureBits.dmPlayV1 |
              SipFeatureBits.dmSignalV1,
        );
        expect(tester.takeException(), isNull);
        await tester.tap(find.text('Technical details'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      });
    }
  });
}
