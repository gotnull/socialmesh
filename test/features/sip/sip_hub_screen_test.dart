// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

// The Handshake screen: connected only through the link provider, lists
// readable without a radio, one empty state, Requests with time left and
// an actionable count, blocked people kept out of every active list, and
// every section laid out at the largest text size on a 375pt phone, and
// an overflow menu whose auto-look label stays on one line in every
// locale while the screen reader hears the full sentence.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:socialmesh/core/theme.dart';
import 'package:socialmesh/features/nodedex/providers/nodedex_providers.dart';
import 'package:socialmesh/features/sip/onboarding/handshake_onboarding_permission.dart';
import 'package:socialmesh/features/sip/providers/handshake_people_providers.dart';
import 'package:socialmesh/features/sip/sip_hub_screen.dart';
import 'package:socialmesh/l10n/app_localizations.dart';
import 'package:socialmesh/providers/accessibility_providers.dart';
import 'package:socialmesh/providers/age_eligibility_provider.dart';
import 'package:socialmesh/providers/app_providers.dart';
import 'package:socialmesh/providers/mesh_explorer_providers.dart';
import 'package:socialmesh/providers/peer_safety_providers.dart';
import 'package:socialmesh/providers/sip_hub_services_providers.dart';
import 'package:socialmesh/providers/sip_providers.dart';
import 'package:socialmesh/services/protocol/protocol_service.dart';
import 'package:socialmesh/services/protocol/sip/sip_discovery.dart';
import 'package:socialmesh/services/protocol/sip/sip_dm.dart';
import 'package:socialmesh/services/protocol/sip/sip_handshake.dart';
import 'package:socialmesh/services/protocol/sip/sip_rate_limiter.dart';
import 'package:socialmesh/services/protocol/sip/sip_replay_cache.dart';
import 'package:socialmesh/services/protocol/sip/sip_types.dart';
import 'package:socialmesh/services/storage/storage_service.dart';

import 'onboarding/onboarding_test_support.dart';
import 'widgets/handshake_test_harness.dart';

const _alice = 0xA1;
const _bob = 0xB2;
const _carol = 0xC3;
const _dan = 0xD4;

/// Records every frame any path would put on the radio.
class _RecordingProtocol extends Fake implements ProtocolService {
  int transmissions = 0;

  @override
  Future<bool> sendSipGated(
    Uint8List encoded,
    SipMessageType type, {
    int channelIndex = 0,
  }) async {
    transmissions++;
    return true;
  }

  @override
  Future<bool> sendSipPacket(Uint8List payload, {int channelIndex = 0}) async {
    transmissions++;
    return true;
  }
}

/// Advances about a second of frames. The empty state animates for ever,
/// so pumpAndSettle never returns on these screens.
Future<void> _frames(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<_RecordingProtocol> _pump(
  WidgetTester tester, {
  bool connected = true,
  List<SipPeerCapability> peers = const [],
  List<int> pending = const [],
  List<int> blocked = const [],
  List<SipDmSession> sessions = const [],
  Map<int, int> expired = const {},
  bool restricted = false,
  Map<int, HandshakeRelationshipView> views = const {},
  double width = 1200,
  TextScaler textScaler = TextScaler.noScaling,
  SettingsService? settings,
  bool openedFromRequest = false,
  ThemeData? theme,
  Locale? locale,
  Map<int, int> accepted = const {},
  SipDiscovery? discovery,
  bool autoScan = false,
}) async {
  usePhoneSurface(tester, width: width);
  final protocol = _RecordingProtocol();
  final names = {_alice: 'Alice', _bob: 'Bob', _carol: 'Carol', _dan: 'Dan'};
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        settingsServiceProvider.overrideWith(
          (_) => settings != null
              ? Future.value(settings)
              : Completer<SettingsService>().future,
        ),
        handshakeNotificationPermissionProvider.overrideWithValue(
          FakeNotificationPermission(granted: true),
        ),
        protocolServiceProvider.overrideWithValue(protocol),
        isLinkConnectedProvider.overrideWith((_) => connected),
        useSystemTextScaleProvider.overrideWith((_) => false),
        sipDiscoveryProvider.overrideWith(
          (_) =>
              discovery ??
              SipDiscovery(rateLimiter: SipRateLimiter(), localNodeId: 1),
        ),
        if (autoScan) sipAutoScanProvider.overrideWith(_AutoScanOn.new),
        sipDiscoveredPeersProvider.overrideWith((_) => peers),
        sipActiveSessionsProvider.overrideWith((_) => sessions),
        sipDmManagerProvider.overrideWith((_) => null),
        sipPendingHandshakeProvider.overrideWith((_) => pending),
        sipHandshakeProvider.overrideWith(
          (_) => SipHandshakeManager(
            replayCache: SipReplayCache(),
            localNodeId: 1,
          ),
        ),
        handshakeRequestLedgerProvider.overrideWith(
          () => _LedgerStub(expired, accepted),
        ),
        nodesProvider.overrideWith(NodesStub.new),
        meshExplorerServicesProvider.overrideWith((_) => const []),
        blockedPeerNodeIdsProvider.overrideWith((_) => blocked),
        ageSafetyPolicyProvider.overrideWith(
          (_) => restricted ? teenPolicy : adultPolicy,
        ),
        meshPrivacyDmAvailableProvider.overrideWith(
          () => DmAvailableStub(true),
        ),
        peerSafetyManagerProvider.overrideWith(PeerSafetyStub.new),
        for (final id in names.keys) ...[
          handshakeDisplayNameProvider(id).overrideWith((_) => names[id]!),
          nodeDexEntryProvider(id).overrideWith((_) => null),
          peerServicesFullProvider(id).overrideWith((_) => const []),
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
        theme: theme,
        locale: locale,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: textScaler),
          child: child!,
        ),
        home: SipHubScreen(openedFromRequest: openedFromRequest),
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 100));
  return protocol;
}

class _LedgerStub extends HandshakeRequestLedger {
  _LedgerStub(this._expired, [this._accepted = const {}]);
  final Map<int, int> _expired;
  final Map<int, int> _accepted;
  @override
  HandshakeRequestLedgerState build() => HandshakeRequestLedgerState(
    expiredIncomingAtMs: _expired,
    acceptedAtMs: _accepted,
  );
}

/// Counts the automatic and tapped looks for people.
class _CountingDiscovery extends SipDiscovery {
  _CountingDiscovery() : super(rateLimiter: SipRateLimiter(), localNodeId: 1);
  int looks = 0;

  @override
  SipOutbound? buildRollcallReq({bool force = false}) {
    looks++;
    return super.buildRollcallReq(force: force);
  }
}

class _AutoScanOn extends SipAutoScanNotifier {
  @override
  bool build() => true;
}

const _incoming = HandshakeRelationshipView(
  relationship: HandshakeRelationship.requestReceived,
  timeLeft: Duration(minutes: 3),
);

void main() {
  testWidgets('no radio and nothing to show: says to connect a radio', (
    tester,
  ) async {
    await _pump(tester, connected: false);
    expect(
      find.textContaining('Connect a radio to use', findRichText: true),
      findsWidgets,
    );
    expect(find.text('Requests'.toUpperCase()), findsNothing);
  });

  testWidgets('no radio: the lists stay readable, a status line says why, '
      'and looking for people is off', (tester) async {
    await _pump(tester, connected: false, peers: [testPeer(nodeId: _bob)]);
    expect(find.text('Bob'), findsOneWidget);
    expect(find.text('Connect a radio to use Handshake.'), findsOneWidget);
    final scan = tester.widget<IconButton>(
      find.widgetWithIcon(IconButton, Icons.person_search),
    );
    expect(scan.onPressed, isNull);
  });

  testWidgets('connected with nothing to show: one empty state with Look '
      'for people and the brand line', (tester) async {
    await _pump(tester);
    expect(find.text('Look for people'), findsWidgets);
    expect(find.textContaining('Exclusive to SocialMesh'), findsOneWidget);
    expect(find.text('People nearby'.toUpperCase()), findsNothing);
  });

  testWidgets('with no scan running the empty state invites a look and '
      'does not claim one is under way', (tester) async {
    await _pump(tester);
    expect(find.textContaining('Find', findRichText: true), findsWidgets);
    expect(
      find.textContaining('Looking for', findRichText: true),
      findsNothing,
    );
  });

  testWidgets('an accepted request keeps its row in Requests, reading '
      'Connecting, until the conversation exists', (tester) async {
    await _pump(
      tester,
      accepted: {_alice: 1},
      peers: [testPeer(nodeId: _alice)],
      views: {
        _alice: const HandshakeRelationshipView(
          relationship: HandshakeRelationship.connecting,
        ),
      },
    );
    expect(find.text('Requests'.toUpperCase()), findsOneWidget);
    expect(find.text('Alice'), findsOneWidget);
    expect(find.text('Connecting'), findsOneWidget);
    expect(find.text('People nearby'.toUpperCase()), findsNothing);
  });

  testWidgets('counts as an open Handshake screen while it is there', (
    tester,
  ) async {
    await _pump(tester);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(SipHubScreen)),
    );
    expect(container.read(handshakeScreensOpenProvider), 1);
    Navigator.of(tester.element(find.byType(SipHubScreen))).pushReplacement(
      MaterialPageRoute<void>(builder: (_) => const SizedBox.expand()),
    );
    await _frames(tester);
    expect(find.byType(SipHubScreen), findsNothing);
    expect(container.read(handshakeScreensOpenProvider), 0);
  });

  group('while the hub is covered', () {
    Future<void> cover(WidgetTester tester) async {
      Navigator.of(
        tester.element(find.byType(SipHubScreen)),
      ).push(MaterialPageRoute<void>(builder: (_) => const SizedBox.expand()));
      await _frames(tester);
    }

    testWidgets('automatic looks for people wait, and resume once it shows '
        'again', (tester) async {
      final discovery = _CountingDiscovery();
      await _pump(tester, discovery: discovery, autoScan: true);
      final restored = discovery.looks;
      await cover(tester);
      await tester.pump(const Duration(seconds: 61));
      await tester.pump(const Duration(seconds: 61));
      expect(discovery.looks, restored, reason: 'no look while covered');

      Navigator.of(tester.element(find.byType(SizedBox).last)).pop();
      await _frames(tester);
      await tester.pump(const Duration(seconds: 61));
      expect(discovery.looks, greaterThan(restored));
    });

    testWidgets('people found while it is covered stay unseen until it '
        'shows again', (tester) async {
      await _pump(tester);
      final container = ProviderScope.containerOf(
        tester.element(find.byType(SipHubScreen)),
      );
      await cover(tester);
      container.read(newMeshPeerCountProvider.notifier).bump();
      await _frames(tester);
      expect(container.read(newMeshPeerCountProvider), 1);

      Navigator.of(tester.element(find.byType(SizedBox).last)).pop();
      await _frames(tester);
      expect(container.read(newMeshPeerCountProvider), 0);
    });
  });

  testWidgets('an incoming request shows who, the time left and the '
      'Accept / Decline pair', (tester) async {
    await _pump(tester, pending: const [_alice], views: {_alice: _incoming});
    expect(find.text('Requests'.toUpperCase()), findsOneWidget);
    expect(find.text('Alice'), findsOneWidget);
    expect(find.text('Wants to connect'), findsOneWidget);
    expect(find.text('3 minutes left'), findsOneWidget);
    expect(find.text('Accept'), findsOneWidget);
    expect(find.text('Decline'), findsOneWidget);
    expect(find.bySemanticsLabel('Accept request from Alice'), findsOneWidget);
  });

  testWidgets('the Requests count shows only requests to answer', (
    tester,
  ) async {
    await _pump(
      tester,
      pending: const [_alice],
      expired: const {_bob: 1},
      views: {_alice: _incoming},
    );
    expect(find.text('Request expired'), findsOneWidget);
    expect(
      find.text('1'),
      findsOneWidget,
      reason: 'the expired row is not counted',
    );
  });

  testWidgets('a restricted account sees no expired request rows', (
    tester,
  ) async {
    await _pump(
      tester,
      restricted: true,
      expired: const {_bob: 1},
      peers: [testPeer(nodeId: _carol)],
    );
    expect(find.text('Request expired'), findsNothing);
    expect(find.text('Requests'.toUpperCase()), findsNothing);
  });

  testWidgets('people nearby show last heard, never Online or Connected, '
      'and say what a row leads to', (tester) async {
    await _pump(tester, peers: [testPeer(nodeId: _bob)]);
    expect(find.text('People nearby'.toUpperCase()), findsOneWidget);
    expect(find.text('Bob'), findsOneWidget);
    expect(find.text('Last heard just now'), findsOneWidget);
    expect(
      find.text('Tap someone to see what you can do together.'),
      findsOneWidget,
    );
    expect(find.byIcon(Icons.chevron_right), findsOneWidget);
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

  testWidgets('tapping a person opens the profile and transmits nothing', (
    tester,
  ) async {
    final protocol = await _pump(tester, peers: [testPeer(nodeId: _bob)]);
    await tester.tap(find.text('Bob'));
    await tester.pumpAndSettle();
    expect(find.text('Send Handshake request'), findsOneWidget);
    expect(find.text('This sends a request over the radio.'), findsOneWidget);
    expect(protocol.transmissions, 0);
  });

  testWidgets('every section lays out at the largest text size on a 375pt '
      'phone', (tester) async {
    await _pump(
      tester,
      width: 375,
      textScaler: largestTextScaler,
      peers: [
        testPeer(nodeId: _bob),
        testPeer(nodeId: _dan),
      ],
      pending: const [_alice],
      expired: const {_dan: 1},
      blocked: const [_carol],
      sessions: [
        SipDmSession(
          sessionTag: 42,
          peerNodeId: _bob,
          createdAtMs: DateTime.now().millisecondsSinceEpoch,
          ttlS: 3600,
        ),
      ],
      views: {_alice: _incoming},
    );
    expect(tester.takeException(), isNull);
    for (final header in ['Requests', 'Conversations', 'People nearby']) {
      await tester.scrollUntilVisible(
        find.text(header.toUpperCase()),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(tester.takeException(), isNull, reason: header);
    }
    await tester.scrollUntilVisible(
      find.text('Blocked'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('Blocked'));
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  testWidgets('the empty states lay out at the largest text size', (
    tester,
  ) async {
    await _pump(tester, width: 375, textScaler: largestTextScaler);
    expect(tester.takeException(), isNull);
    await _pump(
      tester,
      width: 375,
      textScaler: largestTextScaler,
      connected: false,
    );
    expect(tester.takeException(), isNull);
  });

  group('first-visit introduction', () {
    testWidgets('opens on a first visit with nothing pending', (tester) async {
      final settings = await freshSettings();
      await _pump(tester, settings: settings);
      await _frames(tester);
      expect(find.text('Step 1 of 2'), findsOneWidget);
    });

    testWidgets('waits while a request is pending', (tester) async {
      final settings = await freshSettings();
      await _pump(tester, settings: settings, pending: const [_alice]);
      await _frames(tester);
      expect(find.text('Step 1 of 2'), findsNothing);
      expect(settings.handshakeOnboardingSeen, isFalse);
    });

    testWidgets('waits when opened from a request notification', (
      tester,
    ) async {
      final settings = await freshSettings();
      await _pump(tester, settings: settings, openedFromRequest: true);
      await _frames(tester);
      expect(find.text('Step 1 of 2'), findsNothing);
      expect(settings.handshakeOnboardingSeen, isFalse);
    });

    testWidgets('How Handshake works in the overflow replays it', (
      tester,
    ) async {
      final settings = await freshSettings();
      await settings.setHandshakeOnboardingSeen(true);
      await _pump(tester, settings: settings);
      await _frames(tester);
      expect(find.text('Step 1 of 2'), findsNothing);

      await tester.tap(find.byIcon(Icons.more_vert));
      await _frames(tester);
      await tester.tap(find.text('How Handshake works'));
      await _frames(tester);
      expect(find.text('Step 1 of 2'), findsOneWidget);
    });
  });

  group('overflow menu', () {
    // The real monospace font, so line breaks match the phone.
    setUpAll(() async {
      TestWidgetsFlutterBinding.ensureInitialized();
      final loader = FontLoader(AppTheme.brandedFontFamily)
        ..addFont(rootBundle.load('assets/fonts/JetBrainsMono-Regular.ttf'))
        ..addFont(rootBundle.load('assets/fonts/JetBrainsMono-Medium.ttf'));
      await loader.load();
    });

    int lineCount(WidgetTester tester, String text) {
      final paragraph = tester.renderObject<RenderParagraph>(
        find.descendant(of: find.text(text), matching: find.byType(RichText)),
      );
      final boxes = paragraph.getBoxesForSelection(
        TextSelection(baseOffset: 0, extentOffset: text.length),
      );
      return boxes.map((box) => box.top.round()).toSet().length;
    }

    Future<void> openMenu(WidgetTester tester) async {
      await tester.tap(find.byIcon(Icons.more_vert));
      await _frames(tester);
    }

    for (final locale in AppLocalizations.supportedLocales) {
      testWidgets('every label fits one line on a 375pt phone '
          '(${locale.languageCode})', (tester) async {
        await _pump(
          tester,
          width: 375,
          locale: locale,
          theme: AppTheme.darkTheme(AccentColors.magenta),
        );
        await openMenu(tester);
        final l10n = lookupAppLocalizations(locale);
        for (final label in [
          l10n.handshakeMenuAutoLookOff,
          l10n.handshakeSettingsTitle,
          l10n.handshakeOnboardingReplayMenu,
          l10n.sipHubHelp,
        ]) {
          expect(lineCount(tester, label), 1, reason: label);
        }
      });
    }

    testWidgets('the screen reader hears the full sentence', (tester) async {
      final handle = tester.ensureSemantics();
      await _pump(
        tester,
        width: 375,
        theme: AppTheme.darkTheme(AccentColors.magenta),
      );
      await openMenu(tester);
      expect(
        find.bySemanticsLabel('Look for people automatically: off'),
        findsOneWidget,
      );
      handle.dispose();
    });

    testWidgets('at the largest text size on a 375pt phone the label wraps '
        'whole and nothing overflows', (tester) async {
      await _pump(
        tester,
        width: 375,
        textScaler: largestTextScaler,
        theme: AppTheme.darkTheme(AccentColors.magenta),
      );
      await openMenu(tester);
      expect(tester.takeException(), isNull);
      expect(find.text('Auto look: off'), findsOneWidget);
      expect(lineCount(tester, 'Auto look: off'), greaterThan(1));
    });
  });
}
