// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

// The Handshake screen: not-connected state, one empty state, Requests
// with time left, and blocked people kept out of every active list.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:socialmesh/features/nodedex/providers/nodedex_providers.dart';
import 'package:socialmesh/features/sip/providers/handshake_people_providers.dart';
import 'package:socialmesh/features/sip/sip_hub_screen.dart';
import 'package:socialmesh/l10n/app_localizations.dart';
import 'package:socialmesh/providers/age_eligibility_provider.dart';
import 'package:socialmesh/providers/app_providers.dart';
import 'package:socialmesh/providers/peer_safety_providers.dart';
import 'package:socialmesh/providers/sip_providers.dart';
import 'package:socialmesh/services/protocol/sip/sip_discovery.dart';
import 'package:socialmesh/services/protocol/sip/sip_rate_limiter.dart';
import 'package:socialmesh/services/storage/storage_service.dart';

import 'widgets/handshake_test_harness.dart';

const _alice = 0xA1;
const _bob = 0xB2;
const _carol = 0xC3;

Future<void> _pump(
  WidgetTester tester, {
  bool connected = true,
  List<SipPeerCapability> peers = const [],
  List<int> pending = const [],
  List<int> blocked = const [],
  Map<int, HandshakeRelationshipView> views = const {},
}) async {
  tester.view.physicalSize = const Size(1200, 4000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final names = {_alice: 'Alice', _bob: 'Bob', _carol: 'Carol'};
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        settingsServiceProvider.overrideWith(
          (_) => Completer<SettingsService>().future,
        ),
        sipDiscoveryProvider.overrideWith(
          (_) => connected
              ? SipDiscovery(rateLimiter: SipRateLimiter(), localNodeId: 1)
              : null,
        ),
        sipDiscoveredPeersProvider.overrideWith((_) => peers),
        sipActiveSessionsProvider.overrideWith((_) => const []),
        sipPendingHandshakeProvider.overrideWith((_) => pending),
        sipHandshakeProvider.overrideWith((_) => null),
        blockedPeerNodeIdsProvider.overrideWith((_) => blocked),
        ageSafetyPolicyProvider.overrideWith((_) => adultPolicy),
        meshPrivacyDmAvailableProvider.overrideWith(
          () => DmAvailableStub(true),
        ),
        peerSafetyManagerProvider.overrideWith(PeerSafetyStub.new),
        for (final id in names.keys) ...[
          handshakeDisplayNameProvider(id).overrideWith((_) => names[id]!),
          nodeDexEntryProvider(id).overrideWith((_) => null),
          handshakeRelationshipProvider(id).overrideWith(
            (_) =>
                views[id] ??
                const HandshakeRelationshipView(
                  relationship: HandshakeRelationship.none,
                ),
          ),
        ],
      ],
      child: MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const SipHubScreen(),
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 100));
}

void main() {
  testWidgets('not connected: says to connect a radio', (tester) async {
    await _pump(tester, connected: false);
    expect(
      find.textContaining('Connect a radio to use', findRichText: true),
      findsWidgets,
    );
    expect(find.text('Requests'.toUpperCase()), findsNothing);
  });

  testWidgets('connected with nothing to show: one empty state with Look '
      'for people', (tester) async {
    await _pump(tester);
    expect(find.text('Look for people'), findsWidgets);
    expect(find.text('People nearby'.toUpperCase()), findsNothing);
  });

  testWidgets('an incoming request shows who, the time left and the '
      'Accept / Decline pair', (tester) async {
    await _pump(
      tester,
      pending: const [_alice],
      views: const {
        _alice: HandshakeRelationshipView(
          relationship: HandshakeRelationship.requestReceived,
          timeLeft: Duration(minutes: 3),
        ),
      },
    );
    expect(find.text('Requests'.toUpperCase()), findsOneWidget);
    expect(find.text('Alice'), findsOneWidget);
    expect(find.text('Wants to connect'), findsOneWidget);
    expect(find.text('3 min left'), findsOneWidget);
    expect(find.text('Accept'), findsOneWidget);
    expect(find.text('Decline'), findsOneWidget);
  });

  testWidgets('people nearby show last heard, never Online or Connected', (
    tester,
  ) async {
    await _pump(tester, peers: [testPeer(nodeId: _bob)]);
    expect(find.text('People nearby'.toUpperCase()), findsOneWidget);
    expect(find.text('Bob'), findsOneWidget);
    expect(find.text('Last heard just now'), findsOneWidget);
    expect(find.textContaining('Online'), findsNothing);
    expect(find.text('Connected'), findsNothing);
    expect(find.textContaining('!'), findsNothing, reason: 'no hex ids');
  });

  testWidgets('a person not heard for over two hours says so', (tester) async {
    final old = DateTime.now()
        .subtract(const Duration(hours: 3))
        .millisecondsSinceEpoch;
    await _pump(
      tester,
      peers: [testPeer(nodeId: _bob, lastSeenMs: old)],
    );
    expect(find.text('Not heard recently'), findsOneWidget);
  });

  testWidgets('blocked people are filtered out of requests and people '
      'nearby and listed only under Blocked', (tester) async {
    await _pump(
      tester,
      peers: [
        testPeer(nodeId: _bob),
        testPeer(nodeId: _carol),
      ],
      pending: const [_carol],
      blocked: const [_carol],
    );
    expect(find.text('Requests'.toUpperCase()), findsNothing);
    expect(find.text('Bob'), findsOneWidget);
    expect(find.text('Carol'), findsNothing, reason: 'collapsed by default');
    expect(find.text('Blocked'), findsOneWidget);

    await tester.tap(find.text('Blocked'));
    await tester.pump();
    expect(find.text('Carol'), findsOneWidget);
    expect(find.text('You will not hear from them'), findsOneWidget);
  });

  testWidgets('tapping a person opens the profile and sends nothing', (
    tester,
  ) async {
    await _pump(tester, peers: [testPeer(nodeId: _bob)]);
    await tester.tap(find.text('Bob'));
    await tester.pumpAndSettle();
    expect(find.text('Send Handshake request'), findsOneWidget);
    expect(find.text('This sends a request over the radio.'), findsOneWidget);
  });
}
