// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

// The one presentation entry point for sending, withdrawing, declining
// and blocking Handshake requests. Every Handshake surface calls this
// controller; none of them builds or sends a handshake frame itself.
//
// Accepting is deliberately absent: it happens only in the Accept button
// handler of HandshakeConsentActions, so the consent call site stays a
// single, explicit user tap.

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/logging.dart';
import '../../../providers/age_eligibility_provider.dart';
import '../../../providers/app_providers.dart';
import '../../../providers/peer_safety_providers.dart';
import '../../../providers/sip_providers.dart';
import '../../../services/protocol/sip/sip_codec.dart';
import '../../../services/protocol/sip/sip_handshake.dart';
import '../../../services/protocol/sip/sip_types.dart';
import 'handshake_people_providers.dart';

/// Result of [HandshakeRequestController.send].
enum HandshakeSendOutcome {
  /// The request went to the radio.
  sent,

  /// The request was built but the shared airtime budget held it back.
  /// The protocol layer retries the request on its own schedule.
  radioBusy,

  /// No radio is connected, so nothing was built or sent.
  notConnected,

  /// A conversation already exists; open it instead.
  alreadyConnected,

  /// A request to or from this person is already in progress.
  inProgress,

  /// This person asked first; the user answers with Accept or Decline.
  awaitingYourAnswer,

  /// The per-person wait after a failed request has not finished.
  coolingDown,

  /// Requests are turned off in Handshake settings.
  turnedOff,

  /// The account's contact restrictions, or a block, rule out a request.
  notAllowed,

  /// Handshake is not running (no radio, or the feature is off).
  unavailable,
}

/// Sends, withdraws, declines and blocks Handshake requests.
class HandshakeRequestController {
  HandshakeRequestController(this._ref);

  final Ref _ref;

  /// Sends a Handshake request to [peerNodeId] after an explicit tap.
  ///
  /// Uses the gated send path so the shared airtime budget applies, and
  /// never overrides the per-person wait after a failed request. With no
  /// radio connected nothing is built, so no request waits to time out.
  Future<HandshakeSendOutcome> send(int peerNodeId) async {
    if (_ref.read(blockedPeerNodeIdsProvider).contains(peerNodeId)) {
      return HandshakeSendOutcome.notAllowed;
    }
    if (_ref.read(ageSafetyPolicyProvider).shouldRestrictUnsolicitedContact) {
      return HandshakeSendOutcome.notAllowed;
    }
    if (!_ref.read(meshPrivacyDmAvailableProvider)) {
      return HandshakeSendOutcome.turnedOff;
    }
    if (!_ref.read(isLinkConnectedProvider)) {
      return HandshakeSendOutcome.notConnected;
    }
    final handshake = _ref.read(sipHandshakeProvider);
    if (handshake == null) return HandshakeSendOutcome.unavailable;

    final sessions = _ref.read(sipActiveSessionsProvider);
    if (sessions.any((s) => s.peerNodeId == peerNodeId)) {
      return HandshakeSendOutcome.alreadyConnected;
    }

    final state = handshake.getState(peerNodeId);
    if (state == SipHandshakeState.pendingApproval) {
      return HandshakeSendOutcome.awaitingYourAnswer;
    }
    if (state != SipHandshakeState.idle &&
        state != SipHandshakeState.declined &&
        state != SipHandshakeState.failed &&
        state != SipHandshakeState.timedOut) {
      return HandshakeSendOutcome.inProgress;
    }
    if (_ref.read(sipHandshakeCooldownSecondsProvider(peerNodeId)) > 0) {
      return HandshakeSendOutcome.coolingDown;
    }

    // Taken before the protocol session starts, so the answer window is
    // never judged to have passed early.
    final requestedAtMs = DateTime.now().millisecondsSinceEpoch;
    final frame = handshake.initiateHandshake(peerNodeId);
    if (frame == null) return HandshakeSendOutcome.unavailable;
    final encoded = SipCodec.encode(frame);
    if (encoded == null) return HandshakeSendOutcome.unavailable;

    final ledger = _ref.read(handshakeRequestLedgerProvider.notifier);
    final protocol = _ref.read(protocolServiceProvider);
    final counters = _ref.read(sipCountersProvider);
    final transmitted = await protocol.sendSipGated(
      encoded,
      SipMessageType.hsHello,
    );
    counters.recordHandshakeInitiated();
    // A false result is either the airtime budget or a transport that
    // dropped during the send; the link state tells them apart.
    final linkUp = _ref.read(isLinkConnectedProvider);
    ledger.recordSent(
      peerNodeId,
      requestedAtMs: requestedAtMs,
      held: !transmitted,
    );
    AppLogging.sip(
      'HANDSHAKE_UI: request to peer=0x${peerNodeId.toRadixString(16)} '
      'transmitted=$transmitted linkUp=$linkUp',
    );
    if (transmitted) return HandshakeSendOutcome.sent;
    return linkUp
        ? HandshakeSendOutcome.radioBusy
        : HandshakeSendOutcome.notConnected;
  }

  /// Stops waiting for [peerNodeId]'s answer on this phone.
  ///
  /// Local only: nothing is transmitted, and a request already sent
  /// cannot be recalled from the other phone. A late answer finds no
  /// session and is dropped by the protocol layer.
  void withdraw(int peerNodeId) {
    final handshake = _ref.read(sipHandshakeProvider);
    if (handshake == null) return;
    if (handshake.getState(peerNodeId) != SipHandshakeState.helloSent) return;
    _ref
        .read(handshakeRequestLedgerProvider.notifier)
        .markWithdrawn(peerNodeId);
    _ref.read(protocolServiceProvider).cancelSipHandshake(peerNodeId);
    AppLogging.sip(
      'HANDSHAKE_UI: request to peer=0x${peerNodeId.toRadixString(16)} '
      'withdrawn locally',
    );
  }

  /// Declines [peerNodeId]'s pending request after an explicit tap.
  ///
  /// Transmits nothing: the request is cleared on this phone only, and
  /// the other person's request simply runs out of time.
  void decline(int peerNodeId) {
    _ref.read(handshakeRequestLedgerProvider.notifier).markDeclined(peerNodeId);
    _ref.read(protocolServiceProvider).cancelSipHandshake(peerNodeId);
    AppLogging.sip(
      'HANDSHAKE_UI: request from peer=0x${peerNodeId.toRadixString(16)} '
      'declined on this phone, no reply sent',
    );
  }

  /// Blocks [peerNodeId] after the user confirmed.
  ///
  /// The block is persisted first so a retransmitted request hits the
  /// protocol-layer safety gate, then any pending request is cleared
  /// without a reply on the wire.
  Future<void> block(int peerNodeId) async {
    final manager = _ref.read(peerSafetyManagerProvider.notifier);
    final protocol = _ref.read(protocolServiceProvider);
    final ledger = _ref.read(handshakeRequestLedgerProvider.notifier);
    AppLogging.sip(
      'HANDSHAKE_UI: block confirmed for '
      'peer=0x${peerNodeId.toRadixString(16)}, no reply sent',
    );
    await manager.block(peerNodeId, reasonCode: 'consent_block');
    ledger.markAnswered(peerNodeId);
    ledger.forget(peerNodeId);
    protocol.cancelSipHandshake(peerNodeId);
  }
}

final handshakeRequestControllerProvider = Provider<HandshakeRequestController>(
  HandshakeRequestController.new,
);
