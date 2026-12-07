// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

// The request controller is the one presentation entry point for
// Handshake requests: it uses the gated send path, respects the cooldown
// provider and every gate, and withdraws locally.

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:socialmesh/features/sip/providers/handshake_people_providers.dart';
import 'package:socialmesh/features/sip/providers/handshake_request_controller.dart';
import 'package:socialmesh/providers/age_eligibility_provider.dart';
import 'package:socialmesh/providers/app_providers.dart';
import 'package:socialmesh/providers/peer_safety_providers.dart';
import 'package:socialmesh/providers/sip_providers.dart';
import 'package:socialmesh/services/protocol/protocol_service.dart';
import 'package:socialmesh/services/protocol/sip/sip_counters.dart';
import 'package:socialmesh/services/protocol/sip/sip_handshake.dart';
import 'package:socialmesh/services/protocol/sip/sip_replay_cache.dart';
import 'package:socialmesh/services/protocol/sip/sip_types.dart';

import '../widgets/handshake_test_harness.dart';

const _peer = 0x1A2B;

class _FakeProtocol extends Fake implements ProtocolService {
  _FakeProtocol({this.gatedResult = true});

  final bool gatedResult;
  final List<SipMessageType> gated = [];
  final List<int> cancelled = [];
  final List<int> declined = [];

  @override
  Future<bool> sendSipGated(
    Uint8List encoded,
    SipMessageType type, {
    int channelIndex = 0,
  }) async {
    gated.add(type);
    return gatedResult;
  }

  @override
  void cancelSipHandshake(int peerNodeId) {
    cancelled.add(peerNodeId);
    _manager?.cancelHandshake(peerNodeId);
  }

  @override
  Future<void> declineSipHandshake(int peerNodeId) async {
    declined.add(peerNodeId);
  }

  SipHandshakeManager? _manager;
}

({ProviderContainer container, _FakeProtocol protocol, SipHandshakeManager hs})
_container({
  bool gatedResult = true,
  int cooldownSeconds = 0,
  bool dmAvailable = true,
  bool restricted = false,
  List<int> blocked = const [],
}) {
  final hs = SipHandshakeManager(replayCache: SipReplayCache(), localNodeId: 1)
    ..isDmAvailable = true;
  final protocol = _FakeProtocol(gatedResult: gatedResult).._manager = hs;
  final container = ProviderContainer(
    overrides: [
      sipHandshakeProvider.overrideWith((_) => hs),
      protocolServiceProvider.overrideWithValue(protocol),
      sipCountersProvider.overrideWithValue(SipCounters()),
      sipActiveSessionsProvider.overrideWith((_) => const []),
      sipHandshakeCooldownSecondsProvider(_peer)
          .overrideWith((_) => cooldownSeconds),
      blockedPeerNodeIdsProvider.overrideWith((_) => blocked),
      ageSafetyPolicyProvider.overrideWith(
        (_) => restricted ? teenPolicy : adultPolicy,
      ),
      meshPrivacyDmAvailableProvider.overrideWith(
        () => DmAvailableStub(dmAvailable),
      ),
    ],
  );
  addTearDown(container.dispose);
  return (container: container, protocol: protocol, hs: hs);
}

void main() {
  test(
    'send uses the gated path once, as HS_HELLO, and records the time',
    () async {
      final (:container, :protocol, :hs) = _container();
      final outcome = await container
          .read(handshakeRequestControllerProvider)
          .send(_peer);
      expect(outcome, HandshakeSendOutcome.sent);
      expect(protocol.gated, [SipMessageType.hsHello]);
      expect(hs.getState(_peer), SipHandshakeState.helloSent);
      expect(
        container.read(handshakeRequestLedgerProvider).outgoingSentAtMs,
        contains(_peer),
      );
    },
  );

  test('a second send while waiting is refused without transmitting', () async {
    final (:container, :protocol, hs: _) = _container();
    final controller = container.read(handshakeRequestControllerProvider);
    await controller.send(_peer);
    final second = await controller.send(_peer);
    expect(second, HandshakeSendOutcome.inProgress);
    expect(protocol.gated, hasLength(1));
  });

  test('the cooldown provider is respected and never overridden', () async {
    final (:container, :protocol, hs: _) = _container(cooldownSeconds: 90);
    final outcome = await container
        .read(handshakeRequestControllerProvider)
        .send(_peer);
    expect(outcome, HandshakeSendOutcome.coolingDown);
    expect(protocol.gated, isEmpty);
  });

  test('budget refusal is reported as radio busy', () async {
    final (:container, :protocol, hs: _) = _container(gatedResult: false);
    final outcome = await container
        .read(handshakeRequestControllerProvider)
        .send(_peer);
    expect(outcome, HandshakeSendOutcome.radioBusy);
    expect(protocol.gated, [SipMessageType.hsHello]);
  });

  test('requests turned off: nothing sent', () async {
    final (:container, :protocol, hs: _) = _container(dmAvailable: false);
    final outcome = await container
        .read(handshakeRequestControllerProvider)
        .send(_peer);
    expect(outcome, HandshakeSendOutcome.turnedOff);
    expect(protocol.gated, isEmpty);
  });

  test('restricted account: nothing sent', () async {
    final (:container, :protocol, hs: _) = _container(restricted: true);
    final outcome = await container
        .read(handshakeRequestControllerProvider)
        .send(_peer);
    expect(outcome, HandshakeSendOutcome.notAllowed);
    expect(protocol.gated, isEmpty);
  });

  test('blocked person: nothing sent', () async {
    final (:container, :protocol, hs: _) = _container(blocked: const [_peer]);
    final outcome = await container
        .read(handshakeRequestControllerProvider)
        .send(_peer);
    expect(outcome, HandshakeSendOutcome.notAllowed);
    expect(protocol.gated, isEmpty);
  });

  test(
    'withdraw is local: cancels, transmits nothing, clears the time',
    () async {
      final (:container, :protocol, :hs) = _container();
      final controller = container.read(handshakeRequestControllerProvider);
      await controller.send(_peer);
      controller.withdraw(_peer);
      expect(protocol.cancelled, [_peer]);
      expect(protocol.gated, hasLength(1), reason: 'withdraw sends nothing');
      expect(hs.getState(_peer), isNot(SipHandshakeState.helloSent));
      final ledger = container.read(handshakeRequestLedgerProvider);
      expect(ledger.outgoingSentAtMs, isNot(contains(_peer)));
      expect(ledger.withdrawn, contains(_peer));
      // The protocol layer ends a withdrawn request as failed; the screen
      // must not call it "Could not reach them".
      expect(
        container.read(handshakeRelationshipProvider(_peer)).relationship,
        HandshakeRelationship.none,
      );
    },
  );

  test('withdraw does nothing when no request is waiting', () {
    final (:container, :protocol, hs: _) = _container();
    container.read(handshakeRequestControllerProvider).withdraw(_peer);
    expect(protocol.cancelled, isEmpty);
  });

  test('decline goes through the protocol decline', () {
    final (:container, :protocol, hs: _) = _container();
    container.read(handshakeRequestControllerProvider).decline(_peer);
    expect(protocol.declined, [_peer]);
  });

  test('no Handshake surface builds or sends a request itself', () {
    final offenders = <String>[];
    for (final entity in Directory('lib/features').listSync(recursive: true)) {
      if (entity is! File || !entity.path.endsWith('.dart')) continue;
      final path = entity.path.replaceAll(r'\', '/');
      if (path.endsWith('handshake_request_controller.dart')) continue;
      final src = entity.readAsStringSync();
      if (src.contains('initiateHandshake(') ||
          src.contains('SipMessageType.hsHello')) {
        offenders.add(path);
      }
    }
    expect(offenders, isEmpty, reason: offenders.join('\n'));
  });
}
