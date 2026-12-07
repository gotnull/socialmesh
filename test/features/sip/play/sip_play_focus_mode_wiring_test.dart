// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

// Structure pins for the game UI. Behaviour is covered by the widget
// tests beside this file; these pins keep the layering honest:
//   - one game-agnostic board section, not one per game,
//   - widgets reach the router only through the game actions provider,
//   - refusals go through the shared "Not sent" mapper, never the
//     "conversation has ended" catch-all,
//   - a move being sent never enters the entry log.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final playDir = Directory('lib/features/sip/play');
  final sources = {
    for (final file in playDir.listSync(recursive: true).whereType<File>())
      if (file.path.endsWith('.dart')) file.path: file.readAsStringSync(),
  };
  final bubble = sources['lib/features/sip/play/sip_play_bubble.dart']!;

  test('one board section serves every game', () {
    expect(bubble.contains('class _BoardSection<'), isTrue);
    expect(bubble.contains('_TttBoardSection'), isFalse);
    expect(bubble.contains('_C4BoardSection'), isFalse);
  });

  test('only the game actions reach the router; nothing reaches the '
      'protocol service', () {
    for (final entry in sources.entries) {
      expect(
        entry.value.contains('protocolServiceProvider'),
        isFalse,
        reason: '${entry.key} must not call the protocol service',
      );
      if (entry.key.endsWith('handshake_game_actions.dart')) continue;
      expect(
        entry.value.contains('sipDmRouterProvider'),
        isFalse,
        reason: '${entry.key} must send through handshakeGameActionsProvider',
      );
      expect(
        entry.value.contains('SipPlayCodec.encode'),
        isFalse,
        reason: '${entry.key} must not build play envelopes',
      );
    }
  });

  test('refusals use the shared mapper, not the ended catch-all', () {
    for (final entry in sources.entries) {
      expect(
        entry.value.contains('sipDmSessionClosed'),
        isFalse,
        reason: entry.key,
      );
    }
    expect(
      sources['lib/features/sip/play/handshake_game_actions.dart']!.contains(
        'handshakeNotSentReasonFor(outcome.error)',
      ),
      isTrue,
    );
  });

  test('no hardcoded board semantics', () {
    for (final entry in sources.entries) {
      expect(entry.value.contains('(pending)'), isFalse, reason: entry.key);
    }
  });

  test('a move being sent never enters the entry log', () {
    for (final entry in sources.entries) {
      expect(entry.value.contains('messages.add'), isFalse, reason: entry.key);
    }
  });
}
