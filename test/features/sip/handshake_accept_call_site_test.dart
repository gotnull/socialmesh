// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

// Consent invariant: `acceptSipHandshake` is called only from the Accept
// button handler in handshake_consent_actions.dart. Any other call site
// in lib/ is a consent bypass.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

const _consentFile = 'lib/features/sip/widgets/handshake_consent_actions.dart';
const _definitionFile = 'lib/services/protocol/protocol_service.dart';

void main() {
  test('acceptSipHandshake( is called only in handshake_consent_actions', () {
    final callers = <String>[];
    for (final entity in Directory('lib').listSync(recursive: true)) {
      if (entity is! File || !entity.path.endsWith('.dart')) continue;
      final path = entity.path.replaceAll(r'\', '/');
      if (path == _definitionFile) continue;
      final lines = entity.readAsLinesSync();
      for (var i = 0; i < lines.length; i++) {
        final line = lines[i].trimLeft();
        if (line.startsWith('//')) continue;
        if (line.contains('acceptSipHandshake(')) callers.add('$path:${i + 1}');
      }
    }
    expect(callers, hasLength(1), reason: callers.join('\n'));
    expect(callers.single, startsWith(_consentFile));
  });

  test('the only call sits inside _onAccept, wired to the Accept button', () {
    final src = File(_consentFile).readAsStringSync();
    final handler = src.indexOf('void _onAccept(');
    expect(handler, greaterThan(0));
    final handlerEnd = src.indexOf('\n  }\n', handler);
    final call = src.indexOf('.acceptSipHandshake(');
    expect(call, greaterThan(handler));
    expect(call, lessThan(handlerEnd));

    // _onAccept is referenced once, from the one Accept tap handler,
    // which both Accept styles (gradient, outlined) use as onPressed.
    final references = RegExp(r'_onAccept\(').allMatches(src).length;
    expect(references, 2, reason: 'one declaration, one tap handler');
    expect(
      RegExp(r'final onAccept = connected \? \(\) => _onAccept\(')
          .hasMatch(src),
      isTrue,
    );
    expect(RegExp(r'onPressed: onAccept,').allMatches(src).length, 2);
    expect(
      RegExp(r'l10n\.sipHubAccept,[\s\S]{0,200}onPressed: onAccept')
          .hasMatch(src),
      isTrue,
    );
  });

  test('the handler refuses an expired request before accepting', () {
    final src = File(_consentFile).readAsStringSync();
    final handler = src.substring(src.indexOf('void _onAccept('));
    final guard = handler.indexOf('SipHandshakeState.pendingApproval');
    final call = handler.indexOf('.acceptSipHandshake(');
    expect(guard, greaterThan(0));
    expect(guard, lessThan(call));
    expect(handler.contains('handshakeRequestExpiredFeedback'), isTrue);
  });

  test('no list tile, person tile or notification path accepts', () {
    for (final path in [
      'lib/features/sip/sip_hub_screen.dart',
      'lib/features/sip/widgets/handshake_person_tile.dart',
      'lib/features/sip/widgets/handshake_request_rows.dart',
      'lib/features/sip/widgets/handshake_peer_profile_sheet.dart',
      'lib/main.dart',
    ]) {
      final src = File(path).readAsStringSync();
      expect(src.contains('acceptSipHandshake'), isFalse, reason: path);
    }
  });
}
