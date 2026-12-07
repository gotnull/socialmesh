// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

// The request controller is the one presentation entry point for
// Handshake requests: it uses the gated send path, respects the cooldown
// provider and every gate, needs a connected radio to send, and withdraws
// and declines locally without transmitting.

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

class _Link extends Notifier<bool> {
  _Link(this._initial);
  final bool _initial;
  @override
  bool build() => _initial;
  void set(bool value) => state = value;
}

class _FakeProtocol extends Fake implements ProtocolService {
  _FakeProtocol({this.gatedResult = true});

  final bool gatedResult;
  final List<SipMessageType> gated = [];
  final List<Uint8List> raw = [];
  final List<int> cancelled = [];
  final List<int> declined = [];

  /// Every frame put on the radio, by any send path.
  int get transmissions => gated.length + raw.length;

  @override
  Future<bool> sendSipPacket(Uint8List payload, {int channelIndex = 0}) async {
    raw.add(payload);
    return true;
  }

  /// Called on every gated send, before it returns.
  void Function()? onGatedSend;

  @override
  Future<bool> sendSipGated(
    Uint8List encoded,
    SipMessageType type, {
    int channelIndex = 0,
  }) async {
    gated.add(type);
    onGatedSend?.call();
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
  bool connected = true,
  bool connectedAfterSend = true,
  List<int> blocked = const [],
}) {
  final hs = SipHandshakeManager(replayCache: SipReplayCache(), localNodeId: 1)
    ..isDmAvailable = true;
  final protocol = _FakeProtocol(gatedResult: gatedResult).._manager = hs;
  final link = NotifierProvider<_Link, bool>(() => _Link(connected));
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
      isLinkConnectedProvider.overrideWith((ref) => ref.watch(link)),
    ],
  );
  addTearDown(container.dispose);
  protocol.onGatedSend = () =>
      container.read(link.notifier).set(connectedAfterSend);
  hs.onStateChanged = () =>
      container.read(sipHandshakeEpochProvider.notifier).bump();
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

  test('budget refusal is reported as radio busy and held, with no '
      'countdown', () async {
    final (:container, :protocol, hs: _) = _container(gatedResult: false);
    final outcome = await container
        .read(handshakeRequestControllerProvider)
        .send(_peer);
    expect(outcome, HandshakeSendOutcome.radioBusy);
    expect(protocol.gated, [SipMessageType.hsHello]);
    expect(
      container.read(handshakeRequestLedgerProvider).outgoingHeld,
      contains(_peer),
    );
    final view = container.read(handshakeRelationshipProvider(_peer));
    expect(view.waitingForAirtime, isTrue);
    expect(view.timeLeft, isNull);
  });

  test('no radio connected: nothing is built or sent', () async {
    final (:container, :protocol, :hs) = _container(connected: false);
    final outcome = await container
        .read(handshakeRequestControllerProvider)
        .send(_peer);
    expect(outcome, HandshakeSendOutcome.notConnected);
    expect(protocol.transmissions, 0);
    expect(hs.getState(_peer), SipHandshakeState.idle);
  });

  test('a send that fails because the radio dropped says not connected, '
      'not busy', () async {
    final (:container, protocol: _, hs: _) = _container(
      gatedResult: false,
      connectedAfterSend: false,
    );
    final outcome = await container
        .read(handshakeRequestControllerProvider)
        .send(_peer);
    expect(outcome, HandshakeSendOutcome.notConnected);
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

  test('withdraw is local: cancels, transmits nothing, clears the time, '
      'and the wait that follows is the protocol\'s own', () async {
    final (:container, :protocol, :hs) = _container();
    final controller = container.read(handshakeRequestControllerProvider);
    await controller.send(_peer);
    controller.withdraw(_peer);
    expect(protocol.cancelled, [_peer]);
    expect(protocol.transmissions, 1, reason: 'withdraw sends nothing');
    expect(hs.getState(_peer), isNot(SipHandshakeState.helloSent));
    final ledger = container.read(handshakeRequestLedgerProvider);
    expect(ledger.outgoingSentAtMs, isNot(contains(_peer)));
    // The protocol layer ends a withdrawn request as failed; the screen
    // says the user withdrew it rather than "Could not reach them".
    expect(ledger.lastOutcome[_peer], HandshakeRelationship.withdrawn);
    expect(
      container.read(handshakeRelationshipProvider(_peer)).relationship,
      HandshakeRelationship.withdrawn,
    );
    // Withdrawing starts the per-person wait; the withdraw hint says so.
    expect(hs.cooldownRemaining(_peer), greaterThan(Duration.zero));
  });

  test('withdraw does nothing when no request is waiting', () {
    final (:container, :protocol, hs: _) = _container();
    container.read(handshakeRequestControllerProvider).withdraw(_peer);
    expect(protocol.cancelled, isEmpty);
  });

  test('decline transmits nothing and clears the request on this phone', () {
    final (:container, :protocol, hs: _) = _container();
    container.read(handshakeRequestControllerProvider).decline(_peer);
    expect(protocol.transmissions, 0, reason: 'decline sends no frame');
    expect(protocol.declined, isEmpty);
    expect(protocol.cancelled, [_peer]);
    expect(
      container.read(handshakeRequestLedgerProvider).lastOutcome[_peer],
      HandshakeRelationship.declinedByYou,
    );
  });

  test('no Handshake surface calls the protocol decline', () {
    final offenders = <String>[];
    for (final entity in Directory('lib/features').listSync(recursive: true)) {
      if (entity is! File || !entity.path.endsWith('.dart')) continue;
      if (entity.readAsStringSync().contains('declineSipHandshake(')) {
        offenders.add(entity.path);
      }
    }
    expect(offenders, isEmpty, reason: offenders.join('\n'));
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
