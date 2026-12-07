// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

// The one place game widgets reach the router. Widgets never build play
// envelopes or touch the session history themselves: they call these
// actions and render the result. Every send goes through
// `sipDmRouterProvider.sendPlay`; withdraw and dismiss remove entries
// from this phone only, through `SipDmManager.removeMessage`, and send
// nothing.

import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/logging.dart';
import '../../../providers/app_providers.dart';
import '../../../providers/sip_dm_secure_router.dart';
import '../../../providers/sip_play_providers.dart';
import '../../../providers/sip_providers.dart';
import '../../../services/audio/sip_play_sound_service.dart';
import '../../../services/protocol/sip/play/sip_play_codec.dart';
import '../../../services/protocol/sip/play/sip_play_constants.dart';
import '../../../services/protocol/sip/play/sip_play_engine.dart';
import '../../../services/protocol/sip/play/sip_play_payload.dart';
import '../../../services/protocol/sip/sip_dm.dart';
import '../widgets/handshake_send_feedback.dart';

/// Result of a game action. A refusal carries the reason the router gave
/// before anything was sent; success claims only that the router took
/// it, never that the other person received it.
@immutable
class HandshakeGameSendResult {
  const HandshakeGameSendResult._({
    this.reason,
    this.alreadyInProgress = false,
  });

  /// The router accepted the action.
  static const HandshakeGameSendResult accepted = HandshakeGameSendResult._();

  /// A game of the same kind is already pending or active here.
  static const HandshakeGameSendResult inProgress = HandshakeGameSendResult._(
    alreadyInProgress: true,
  );

  /// Refused before sending.
  const HandshakeGameSendResult.notSent(HandshakeNotSentReason reason)
    : this._(reason: reason);

  final HandshakeNotSentReason? reason;
  final bool alreadyInProgress;

  bool get isAccepted => reason == null && !alreadyInProgress;
}

/// Game actions for one conversation, routed through the DM router.
class HandshakeGameActions {
  HandshakeGameActions(this._ref);

  final Ref _ref;

  /// Offers a new game of [gameType]. Refuses a second offer of the same
  /// game while one is pending or active, matching the receiver's rule.
  Future<HandshakeGameSendResult> offer({
    required int sessionTag,
    required SipPlayGameType gameType,
  }) async {
    final entries = _decodedEntries(sessionTag);
    if (SipPlayEngine.hasNonTerminalInstanceForGameType(
      entries: entries,
      gameTypeCode: gameType.code,
    )) {
      AppLogging.sipPlay(
        'offer_send_blocked reason=duplicate_active_offer '
        'gameType=${gameType.name} sessionTag=$sessionTag',
      );
      return HandshakeGameSendResult.inProgress;
    }
    // u16 instance id, random per offer and scoped to this conversation.
    // The engine ignores envelopes for an instance it has not locked, so a
    // collision drops cleanly.
    final instanceId = math.Random.secure().nextInt(0x10000);
    AppLogging.sipPlay(
      'offer_created instance=0x${instanceId.toRadixString(16)} '
      'gameType=${gameType.name}',
    );
    return _send(
      sessionTag: sessionTag,
      envelope: SipPlayEnvelope(
        typeAndVersion: SipPlayConstants.envelopeTypeAndVersionV1,
        gameTypeCode: gameType.code,
        instanceId: instanceId,
        action: SipPlayAction.offer,
        seq: 0,
        gamePayload: Uint8List(0),
      ),
    );
  }

  /// Accepts or declines an incoming offer.
  Future<HandshakeGameSendResult> respond({
    required int sessionTag,
    required SipPlayInstanceState state,
    required bool accept,
  }) {
    return _send(
      sessionTag: sessionTag,
      envelope: SipPlayEnvelope(
        typeAndVersion: SipPlayConstants.envelopeTypeAndVersionV1,
        gameTypeCode: state.gameTypeCode,
        instanceId: state.instanceId,
        action: accept ? SipPlayAction.accept : SipPlayAction.decline,
        // Strict sequence: the response always follows the offer.
        seq: state.lastAppliedSeq + 1,
        gamePayload: Uint8List(0),
      ),
    );
  }

  /// Sends one move. [movePayload] is the game codec's encoding.
  Future<HandshakeGameSendResult> move({
    required int sessionTag,
    required SipPlayInstanceState state,
    required Uint8List movePayload,
  }) {
    return _send(
      sessionTag: sessionTag,
      envelope: SipPlayEnvelope(
        typeAndVersion: SipPlayConstants.envelopeTypeAndVersionV1,
        gameTypeCode: state.gameTypeCode,
        instanceId: state.instanceId,
        action: SipPlayAction.move,
        seq: state.lastAppliedSeq + 1,
        gamePayload: movePayload,
      ),
    );
  }

  /// Resigns an active game.
  Future<HandshakeGameSendResult> resign({
    required int sessionTag,
    required SipPlayInstanceState state,
  }) {
    return _send(
      sessionTag: sessionTag,
      envelope: SipPlayEnvelope(
        typeAndVersion: SipPlayConstants.envelopeTypeAndVersionV1,
        gameTypeCode: state.gameTypeCode,
        instanceId: state.instanceId,
        action: SipPlayAction.resign,
        seq: state.lastAppliedSeq + 1,
        gamePayload: Uint8List(0),
      ),
    );
  }

  /// Removes every entry of [instanceId] from this phone. Used by
  /// Withdraw on a pending offer and Dismiss on a finished game. Sends
  /// nothing; an offer already on the air is not recalled. Returns how
  /// many entries were removed.
  int removeLocally({required int sessionTag, required int instanceId}) {
    final dm = _ref.read(sipDmManagerProvider);
    final history = dm?.getHistory(sessionTag);
    if (dm == null || history == null) return 0;
    final targets = <SipDmHistoryEntry>[
      for (final entry in history)
        if (_instanceIdOf(entry) == instanceId) entry,
    ];
    var removed = 0;
    for (final entry in targets) {
      if (dm.removeMessage(sessionTag, entry)) removed += 1;
    }
    AppLogging.sipPlay(
      'GAME_REMOVED_LOCALLY instance=0x${instanceId.toRadixString(16)} '
      'entries=$removed no wire frame',
    );
    return removed;
  }

  Future<HandshakeGameSendResult> _send({
    required int sessionTag,
    required SipPlayEnvelope envelope,
  }) async {
    final instanceHex = '0x${envelope.instanceId.toRadixString(16)}';
    if (!_ref.read(isLinkConnectedProvider)) {
      AppLogging.sipPlay(
        'PLAY_SEND_REFUSED reason=notConnected action=${envelope.action.name} '
        'instance=$instanceHex',
      );
      return const HandshakeGameSendResult.notSent(
        HandshakeNotSentReason.notConnected,
      );
    }
    final bytes = SipPlayCodec.encode(envelope);
    if (bytes == null) {
      AppLogging.sipPlay(
        'PLAY_SEND_REFUSED reason=encode action=${envelope.action.name} '
        'instance=$instanceHex',
      );
      return const HandshakeGameSendResult.notSent(
        HandshakeNotSentReason.failed,
      );
    }
    final SipDmRouterOutcome outcome;
    try {
      outcome = await _ref
          .read(sipDmRouterProvider)
          .sendPlay(sessionTag: sessionTag, playPayload: bytes);
    } catch (err) {
      AppLogging.sipPlay(
        'PLAY_SEND_REFUSED reason=throw detail=${err.runtimeType} '
        'action=${envelope.action.name} instance=$instanceHex',
      );
      return const HandshakeGameSendResult.notSent(
        HandshakeNotSentReason.failed,
      );
    }
    if (!outcome.isOk) {
      AppLogging.sipPlay(
        'PLAY_SEND_REFUSED reason=${outcome.error?.name} '
        'action=${envelope.action.name} instance=$instanceHex',
      );
      return HandshakeGameSendResult.notSent(
        handshakeNotSentReasonFor(outcome.error),
      );
    }
    AppLogging.sipPlay(
      'PLAY_SEND_ACCEPTED action=${envelope.action.name} '
      'instance=$instanceHex seq=${envelope.seq} bytes=${bytes.length}',
    );
    return HandshakeGameSendResult.accepted;
  }

  List<SipPlayEntry> _decodedEntries(int sessionTag) {
    final history = _ref.read(sipDmManagerProvider)?.getHistory(sessionTag);
    if (history == null) return const [];
    return [
      for (final entry in history)
        if (decodeHandshakePlayEntry(entry) case final decoded?) decoded,
    ];
  }

  static int? _instanceIdOf(SipDmHistoryEntry entry) =>
      decodeHandshakePlayEntry(entry)?.envelope.instanceId;
}

/// Decodes a history entry as a play entry, or null when it is not one.
SipPlayEntry? decodeHandshakePlayEntry(SipDmHistoryEntry entry) {
  if (entry.contentType != SipDmContentType.play) return null;
  final payload = entry.payload;
  if (payload == null || payload.isEmpty) return null;
  return SipPlayEngine.decodeEntry(
    payload: Uint8List.fromList(payload),
    direction: entry.direction == SipDmDirection.outbound
        ? SipPlayEntryDirection.outbound
        : SipPlayEntryDirection.inbound,
  );
}

/// The history entries the conversation lays out. A game appears once,
/// at its offer, and every later entry of that game updates the same card
/// in place, so a move never adds a row or moves the board. Entries that
/// are not games are kept, as are game entries that cannot be decoded
/// (they show the fallback). A game whose offer is gone from this phone
/// leaves nothing.
List<SipDmHistoryEntry> handshakeTimelineEntries(
  List<SipDmHistoryEntry> history,
) {
  final offered = <int>{};
  return [
    for (final entry in history)
      if (decodeHandshakePlayEntry(entry) case final decoded?)
        if (decoded.envelope.action == SipPlayAction.offer &&
            offered.add(decoded.envelope.instanceId))
          entry
        else
          ...const <SipDmHistoryEntry>[]
      else
        entry,
  ];
}

final handshakeGameActionsProvider = Provider<HandshakeGameActions>(
  HandshakeGameActions.new,
);

/// Plays the game start and decline sounds once per transition.
///
/// A game's card is rebuilt whenever the conversation is reopened or the
/// list recycles it, so it cannot compare its own previous state. The
/// tracker remembers the last status seen per game instead.
/// The first sighting of a game only records it, so reopening a
/// conversation never replays old sounds.
class HandshakeGameCueTracker {
  final Map<(int, int), SipPlayInstanceStatus> _lastSeen = {};

  void observe({
    required int sessionTag,
    required SipPlayInstanceState state,
    required SipPlaySoundService sounds,
  }) {
    final key = (sessionTag, state.instanceId);
    final previous = _lastSeen[key];
    _lastSeen[key] = state.status;
    if (previous == null || previous == state.status) return;
    if (previous == SipPlayInstanceStatus.pendingOffer &&
        state.status == SipPlayInstanceStatus.active) {
      sounds.play(SipPlaySoundCue.gameStart);
    } else if (state.status == SipPlayInstanceStatus.declinedByLocal ||
        state.status == SipPlayInstanceStatus.declinedByRemote) {
      sounds.play(SipPlaySoundCue.rejectedDeclined);
    }
  }
}

final handshakeGameCueTrackerProvider = Provider<HandshakeGameCueTracker>(
  (ref) => HandshakeGameCueTracker(),
);

/// Records [state] and plays its transition cue, if any.
void observeHandshakeGameCue(
  WidgetRef ref, {
  required int sessionTag,
  required SipPlayInstanceState state,
}) {
  final tracker = ref.read(handshakeGameCueTrackerProvider);
  final sounds = ref.read(sipPlaySoundServiceProvider);
  tracker.observe(sessionTag: sessionTag, state: state, sounds: sounds);
}
