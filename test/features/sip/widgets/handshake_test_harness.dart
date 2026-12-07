// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

// Shared fakes for Handshake widget tests.

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:socialmesh/core/legal/age_group.dart';
import 'package:socialmesh/core/legal/age_safety_policy.dart';
import 'package:socialmesh/features/sip/providers/handshake_request_controller.dart';
import 'package:socialmesh/l10n/app_localizations.dart';
import 'package:socialmesh/providers/peer_safety_providers.dart';
import 'package:socialmesh/providers/sip_providers.dart';
import 'package:socialmesh/services/protocol/sip/sip_discovery.dart';

const adultPolicy = AgeSafetyPolicy(
  ageGroup: AgeGroup.adult,
  source: AgeSource.selfAttestation,
);

const teenPolicy = AgeSafetyPolicy(
  ageGroup: AgeGroup.teen,
  source: AgeSource.selfAttestation,
);

SipPeerCapability testPeer({
  int nodeId = 0x1A2B,
  int features = 0,
  int? lastSeenMs,
}) {
  return SipPeerCapability(
    nodeId: nodeId,
    features: features,
    deviceClass: 1,
    maxProtoMinor: 0,
    mtuHint: 200,
    rxWindowS: 5,
    capsHash: 0,
    lastSeenMs: lastSeenMs ?? DateTime.now().millisecondsSinceEpoch,
  );
}

class DmAvailableStub extends MeshPrivacyDmAvailableNotifier {
  DmAvailableStub(this._value);
  final bool _value;
  @override
  bool build() => _value;
}

class PeerSafetyStub extends PeerSafetyManager {
  PeerSafetyStub([this._state = PeerSafetyManagerState.empty]);
  final PeerSafetyManagerState _state;
  @override
  Future<PeerSafetyManagerState> build() async => _state;
}

/// Records every controller call instead of touching the radio.
class RecordingRequestController implements HandshakeRequestController {
  final List<String> calls = [];

  @override
  Future<HandshakeSendOutcome> send(int peerNodeId) async {
    calls.add('send:$peerNodeId');
    return HandshakeSendOutcome.sent;
  }

  @override
  void withdraw(int peerNodeId) => calls.add('withdraw:$peerNodeId');

  @override
  void decline(int peerNodeId) => calls.add('decline:$peerNodeId');

  @override
  Future<void> block(int peerNodeId) async => calls.add('block:$peerNodeId');
}

Widget testApp(Widget child, {required List overrides}) {
  return ProviderScope(
    overrides: overrides.cast(),
    child: MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(body: child),
    ),
  );
}
