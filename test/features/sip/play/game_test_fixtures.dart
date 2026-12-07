// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

// Shared fixtures for the game card and game panel tests: a real
// conversation history built from encoded play envelopes, and game
// actions that record calls instead of reaching the router.

import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:socialmesh/features/sip/play/handshake_game_actions.dart';
import 'package:socialmesh/features/sip/providers/handshake_people_providers.dart';
import 'package:socialmesh/features/sip/widgets/handshake_send_feedback.dart';
import 'package:socialmesh/providers/peer_safety_providers.dart';
import 'package:socialmesh/providers/sip_providers.dart';
import 'package:socialmesh/services/protocol/sip/play/sip_play_codec.dart';
import 'package:socialmesh/services/protocol/sip/play/sip_play_constants.dart';
import 'package:socialmesh/services/protocol/sip/play/sip_play_engine.dart';
import 'package:socialmesh/services/protocol/sip/play/sip_play_payload.dart';
import 'package:socialmesh/services/protocol/sip/sip_dm.dart';
import 'package:socialmesh/services/protocol/sip/sip_rate_limiter.dart';

import '../widgets/handshake_test_harness.dart';

const int gamePeerId = 0x29A9;
const int gameSessionTag = 0x77;
const int gameInstanceId = 0x42;

SipDmManager gameManager() {
  final dm = SipDmManager(rateLimiter: SipRateLimiter());
  dm.createSession(sessionTag: gameSessionTag, peerNodeId: gamePeerId);
  return dm;
}

/// One play entry, encoded as the router would store it.
SipDmHistoryEntry playEntry({
  required SipPlayAction action,
  required int seq,
  required bool outbound,
  SipPlayGameType game = SipPlayGameType.ticTacToe,
  int instanceId = gameInstanceId,
  List<int> gamePayload = const [],
  int? timestampMs,
}) {
  final bytes = SipPlayCodec.encode(
    SipPlayEnvelope(
      typeAndVersion: SipPlayConstants.envelopeTypeAndVersionV1,
      gameTypeCode: game.code,
      instanceId: instanceId,
      action: action,
      seq: seq,
      gamePayload: Uint8List.fromList(gamePayload),
    ),
  )!;
  return SipDmHistoryEntry(
    text: '',
    timestampMs: timestampMs ?? 1700000000000 + seq * 1000,
    direction: outbound ? SipDmDirection.outbound : SipDmDirection.inbound,
    contentType: SipDmContentType.play,
    payload: bytes,
  );
}

void addEntries(SipDmManager dm, List<SipDmHistoryEntry> entries) {
  dm.getSession(gameSessionTag)!.messages.addAll(entries);
}

/// Records each action and answers with [next]. Local removal is real.
class RecordingGameActions extends HandshakeGameActions {
  RecordingGameActions(super.ref);

  final List<String> calls = [];
  HandshakeGameSendResult next = HandshakeGameSendResult.accepted;

  @override
  Future<HandshakeGameSendResult> offer({
    required int sessionTag,
    required SipPlayGameType gameType,
  }) async {
    calls.add('offer:${gameType.name}');
    return next;
  }

  @override
  Future<HandshakeGameSendResult> respond({
    required int sessionTag,
    required SipPlayInstanceState state,
    required bool accept,
  }) async {
    calls.add('respond:$accept');
    return next;
  }

  @override
  Future<HandshakeGameSendResult> move({
    required int sessionTag,
    required SipPlayInstanceState state,
    required Uint8List movePayload,
  }) async {
    calls.add('move:${movePayload.join(',')}');
    return next;
  }

  @override
  Future<HandshakeGameSendResult> resign({
    required int sessionTag,
    required SipPlayInstanceState state,
  }) async {
    calls.add('resign');
    return next;
  }
}

const HandshakeGameSendResult airtimeRefusal = HandshakeGameSendResult.notSent(
  HandshakeNotSentReason.airtime,
);

/// The recording actions once a widget first reads them.
class GameActionsProbe {
  RecordingGameActions? actions;
  List<String> get calls => actions?.calls ?? const [];
}

/// Pumps [child] in a scrolling list on a 375pt phone, as the
/// conversation shows it.
Future<GameActionsProbe> pumpGame(
  WidgetTester tester,
  Widget child, {
  required SipDmManager dm,
  TextScaler textScaler = TextScaler.noScaling,
  HandshakeGameSendResult? next,
}) async {
  usePhoneSurface(tester);
  final probe = GameActionsProbe();
  await tester.pumpWidget(
    testApp(
      ListView(padding: const EdgeInsets.all(16), children: [child]),
      textScaler: textScaler,
      overrides: [
        sipDmManagerProvider.overrideWithValue(dm),
        handshakeDisplayNameProvider(gamePeerId).overrideWith((_) => 'Sam'),
        peerSafetyManagerProvider.overrideWith(PeerSafetyStub.new),
        handshakeGameActionsProvider.overrideWith((ref) {
          final actions = RecordingGameActions(ref);
          if (next != null) actions.next = next;
          return probe.actions = actions;
        }),
      ],
    ),
  );
  await tester.pump(const Duration(milliseconds: 400));
  return probe;
}
