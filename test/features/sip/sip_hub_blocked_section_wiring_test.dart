// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

/// Pins the Handshake screen's Blocked invariants:
///
///   - Active lists (Requests, Conversations, People nearby) are filtered
///     against `blockedPeerNodeIdsProvider`. Filtering is render-layer
///     only and must not mutate any session or protocol state.
///   - The Blocked section renders only when someone is blocked, and is
///     collapsed by default.
///   - Unblock goes through `AppBottomSheet.showConfirm` before
///     `peerSafetyManager.unblock`.
///   - The Blocked section never calls a session or consent surface.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final hub = File('lib/features/sip/sip_hub_screen.dart').readAsStringSync();
  final section = File(
    'lib/features/sip/widgets/handshake_blocked_section.dart',
  ).readAsStringSync();

  group('Handshake screen render-layer filter', () {
    test('reads blockedPeerNodeIdsProvider in build()', () {
      expect(hub.contains('ref.watch(blockedPeerNodeIdsProvider)'), isTrue);
    });

    test('filters pending requests against the blocked set', () {
      expect(
        RegExp(
          r'filteredPendingRequests[\s\S]{0,300}!blockedSet\.contains\(id\)',
        ).hasMatch(hub),
        isTrue,
      );
    });

    test('filters conversations against the blocked set', () {
      expect(
        RegExp(
          r'filteredSessions[\s\S]{0,200}!blockedSet\.contains\(s\.peerNodeId',
        ).hasMatch(hub),
        isTrue,
      );
    });

    test('filters people nearby against the blocked set', () {
      expect(
        RegExp(r'unconnectedPeers[\s\S]{0,400}!blockedSet\.contains\(p\.nodeId')
            .hasMatch(hub),
        isTrue,
      );
    });
  });

  group('Blocked section structure', () {
    test('renders only when someone is blocked', () {
      expect(
        RegExp(
          r'if\s*\(\s*blockedNodeIds\.isNotEmpty\s*\)[\s\S]{0,400}HandshakeBlockedSection',
        ).hasMatch(hub),
        isTrue,
      );
    });

    test('is collapsed by default', () {
      expect(section.contains('bool _expanded = false;'), isTrue);
    });
  });

  group('Unblock action', () {
    test('confirms before calling unblock', () {
      final start = section.indexOf('Future<void> _onUnblock(');
      expect(start, greaterThan(0));
      final body = section.substring(start);
      final confirmIdx = body.indexOf('AppBottomSheet.showConfirm');
      final unblockIdx = body.indexOf('manager.unblock(peerNodeId)');
      expect(confirmIdx, greaterThan(0));
      expect(unblockIdx, greaterThan(confirmIdx));
    });

    test('does not touch any other safety or protocol surface', () {
      const banned = [
        'acceptSipHandshake',
        'declineSipHandshake',
        'cancelSipHandshake',
        'closeSession',
        'removeSessionLocally',
        'resetSession',
        'initiateHandshake',
        'sendSipPacket',
        'sendSipGated',
        'markFirstHandshake',
      ];
      for (final s in banned) {
        expect(section.contains(s), isFalse, reason: s);
      }
      expect(RegExp(r'\.block\(').hasMatch(section), isFalse);
    });
  });
}
