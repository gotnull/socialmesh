// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

// Shared fakes for Handshake widget tests.

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:socialmesh/core/legal/age_group.dart';
import 'package:socialmesh/core/legal/age_safety_policy.dart';
import 'package:socialmesh/features/sip/providers/handshake_request_controller.dart';
import 'package:socialmesh/l10n/app_localizations.dart';
import 'package:socialmesh/models/mesh_models.dart';
import 'package:socialmesh/providers/app_providers.dart';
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
  bool advertised = true,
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
    advertised: advertised,
  );
}

class DmAvailableStub extends MeshPrivacyDmAvailableNotifier {
  DmAvailableStub(this._value);
  final bool _value;
  @override
  bool build() => _value;
}

/// The radio's node list, empty and inert.
class NodesStub extends NodesNotifier {
  @override
  Map<int, MeshNode> build() => const {};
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

Widget testApp(
  Widget child, {
  required List overrides,
  TextScaler textScaler = TextScaler.noScaling,
}) {
  return ProviderScope(
    overrides: overrides.cast(),
    child: MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(textScaler: textScaler),
        child: child!,
      ),
      home: Scaffold(body: child),
    ),
  );
}

/// Sets a phone-sized test surface: [width] logical points wide.
void usePhoneSurface(WidgetTester tester, {double width = 375}) {
  tester.view.physicalSize = Size(width, 4000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

/// The largest text size exercised: 300 per cent, near the largest iOS
/// accessibility size.
const TextScaler largestTextScaler = TextScaler.linear(3.0);
