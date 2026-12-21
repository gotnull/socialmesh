// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

// Fakes shared by the sketch, Morse and tune composer tests.

import 'dart:async';
import 'dart:typed_data';

import 'package:socialmesh/providers/sip_dm_secure_router.dart';
import 'package:socialmesh/services/haptic_service.dart';
import 'package:socialmesh/services/protocol/sip/sip_dm.dart';

/// Records haptic requests instead of playing them.
class RecordingHaptics extends HapticService {
  RecordingHaptics(super.ref);

  final List<HapticType> types = [];

  @override
  Future<void> trigger(HapticType type) async => types.add(type);
}

/// Router that answers every send with [outcome] and records payloads.
/// While [hold] is set, each send waits for it before answering.
class ScriptedRouter extends SipDmRouter {
  ScriptedRouter(super.ref, this.outcome);

  final SipDmRouterOutcome outcome;
  final List<Uint8List> signals = [];
  final List<Uint8List> sketches = [];
  Completer<void>? hold;

  @override
  Future<SipDmRouterOutcome> sendSignal({
    required int sessionTag,
    required Uint8List signalPayload,
  }) async {
    signals.add(signalPayload);
    await hold?.future;
    return outcome;
  }

  @override
  Future<SipDmRouterOutcome> sendSketch({
    required int sessionTag,
    required Uint8List inkPayload,
  }) async {
    sketches.add(inkPayload);
    await hold?.future;
    return outcome;
  }
}

/// The router took the send.
const SipDmRouterOutcome sentOk = SipDmRouterOutcome.ok(
  transport: SipDmTransport.secure,
);

/// A refusal the router returns before anything is sent.
const SipDmRouterOutcome airtimeRefusal = SipDmRouterOutcome.fail(
  SipDmSendError.budgetExhausted,
);
