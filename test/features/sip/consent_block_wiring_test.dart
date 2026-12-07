// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

/// Pins the consent-UI Block invariants. Every Handshake surface blocks
/// through `confirmHandshakeBlock` (handshake_block_action.dart), which
/// confirms and then calls `HandshakeRequestController.block`
/// (handshake_request_controller.dart). Together they MUST:
///
///   1. Persist a block via `peerSafetyManagerProvider.notifier`'s
///      `block(...)` call, so future inbound HELLO / DM / MRRP frames
///      from the person hit the protocol-layer safety gate.
///
///   2. Silently clear any pending consent state by calling
///      `cancelSipHandshake` (NOT `declineSipHandshake`). Block never
///      emits a reply on the wire.
///
///   3. Gate the Block action behind a destructive confirm sheet
///      (`AppBottomSheet.showConfirm(... isDestructive: true)`).
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Handshake Block action wiring', () {
    final action = File('lib/features/sip/widgets/handshake_block_action.dart')
        .readAsStringSync();
    final controller = File(
      'lib/features/sip/providers/handshake_request_controller.dart',
    ).readAsStringSync();

    test('Block is gated by an isDestructive confirm sheet', () {
      expect(action.contains('AppBottomSheet.showConfirm'), isTrue);
      expect(action.contains('isDestructive: true'), isTrue);
      expect(action.contains('l10n.sipHubBlockConfirmTitle'), isTrue);
      expect(action.contains('l10n.sipHubBlockConfirmBody'), isTrue);
      final confirmIdx = action.indexOf('showConfirm');
      final blockIdx = action.indexOf('controller.block(peerNodeId)');
      expect(blockIdx, greaterThan(confirmIdx));
    });

    test('controller persists the block via peerSafetyManagerProvider', () {
      expect(controller.contains('peerSafetyManagerProvider.notifier'), isTrue);
      expect(RegExp(r'\.block\(\s*peerNodeId').hasMatch(controller), isTrue);
    });

    test('controller clears pending state silently, after the block', () {
      final start = controller.indexOf('Future<void> block(int peerNodeId)');
      expect(start, greaterThan(0));
      final body = controller.substring(start);
      final persistIdx = body.indexOf('manager.block(');
      final cancelIdx = body.indexOf('cancelSipHandshake(peerNodeId)');
      expect(persistIdx, greaterThan(0));
      expect(cancelIdx, greaterThan(persistIdx));
      final blockBody = body.substring(0, body.indexOf('\n  }\n'));
      expect(blockBody.contains('declineSipHandshake'), isFalse);
    });

    test('incoming request rows and the profile both use the shared '
        'Block button', () {
      for (final path in [
        'lib/features/sip/widgets/handshake_request_rows.dart',
        'lib/features/sip/widgets/handshake_peer_profile_sheet.dart',
      ]) {
        final src = File(path).readAsStringSync();
        expect(src.contains('HandshakeBlockButton('), isTrue, reason: path);
      }
    });

    test('incoming request rows explain what accepting allows', () {
      final src = File('lib/features/sip/widgets/handshake_request_rows.dart')
          .readAsStringSync();
      expect(src.contains('l10n.sipHubConsentBody'), isTrue);
    });
  });

  group('First-contact banner wiring', () {
    final src = File('lib/features/sip/sip_dm_screen.dart').readAsStringSync();

    test('imports peer_safety_providers + status_banner', () {
      expect(src.contains('peer_safety_providers.dart'), isTrue);
      expect(src.contains('status_banner.dart'), isTrue);
    });

    test('renders a _FirstContactBanner widget tied to the session peer', () {
      expect(
        src.contains('_FirstContactBanner('),
        isTrue,
        reason: 'sip_dm_screen.dart must render _FirstContactBanner',
      );
      expect(
        src.contains('_FirstContactBanner({required this.peerNodeId})'),
        isTrue,
        reason:
            'banner must be parameterised by peerNodeId so the gate '
            'and dismissal lookup are per-peer',
      );
    });

    test('banner gate reads hasFirstContact AND isDismissed', () {
      expect(src.contains('hasFirstContact(peerNodeId)'), isTrue);
      expect(src.contains('isDismissed(peerNodeId)'), isTrue);
    });

    test('banner dismiss path goes through '
        'firstContactBannerDismissalsProvider, NOT markFirstHandshake', () {
      expect(src.contains('firstContactBannerDismissalsProvider'), isTrue);
      // The banner must not piggyback on markFirstHandshake - the
      // first-contact mark is reserved for explicit Accept taps.
      // Search the banner widget body specifically.
      final bannerStart = src.indexOf('class _FirstContactBanner');
      final bannerEnd = src.indexOf('class _SessionInfoBar', bannerStart);
      expect(
        bannerStart,
        greaterThan(0),
        reason: '_FirstContactBanner class must exist',
      );
      expect(
        bannerEnd,
        greaterThan(bannerStart),
        reason: '_SessionInfoBar must follow _FirstContactBanner',
      );
      final bannerBody = src.substring(bannerStart, bannerEnd);
      expect(
        bannerBody.contains('markFirstHandshake'),
        isFalse,
        reason:
            'banner dismissal MUST NOT call markFirstHandshake - '
            'that mark is reserved for explicit Accept-tap consent',
      );
      expect(
        bannerBody.contains('declineSipHandshake'),
        isFalse,
        reason: 'banner must not mutate handshake state',
      );
      expect(
        bannerBody.contains('cancelSipHandshake'),
        isFalse,
        reason: 'banner must not mutate handshake state',
      );
    });
  });
}
