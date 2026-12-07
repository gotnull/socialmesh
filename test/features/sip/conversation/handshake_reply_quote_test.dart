// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

// Reply quotes: markers stay on the wire and never reach the screen, the
// quote counts towards the message budget, and a reply finds what it
// quotes.

import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:socialmesh/features/sip/conversation/handshake_reply_quote.dart';
import 'package:socialmesh/l10n/app_localizations_en.dart';
import 'package:socialmesh/services/protocol/sip/sip_dm.dart';

SipDmHistoryEntry _entry(
  String text, {
  SipDmContentType type = SipDmContentType.text,
  String? replyTo,
}) {
  return SipDmHistoryEntry(
    text: text,
    timestampMs: 1,
    direction: SipDmDirection.inbound,
    contentType: type,
    payload: type == SipDmContentType.text ? null : Uint8List(4),
    replyToText: replyTo,
  );
}

void main() {
  final l10n = AppLocalizationsEn();

  test('a quoted sketch carries the marker on the wire, a word on screen', () {
    final wire = handshakeReplyWireQuote(
      l10n,
      _entry('', type: SipDmContentType.ink),
    );
    expect(wire, startsWith(handshakeInkQuoteMarker));
    expect(handshakeReplyQuoteDisplay(l10n, wire), l10n.handshakeSketchContent);
  });

  test('a quoted Morse message or tune shows as words', () {
    final wire = handshakeReplyWireQuote(
      l10n,
      _entry('', type: SipDmContentType.signal),
    );
    expect(
      handshakeReplyQuoteDisplay(l10n, wire),
      l10n.handshakeContentMorseOrTune,
    );
  });

  test('a quoted text is its body', () {
    expect(handshakeReplyWireQuote(l10n, _entry('hello there')), 'hello there');
  });

  test('the prefix counts the whole quote line', () {
    final bytes = handshakeReplyPrefixBytes('hello');
    expect(
      bytes,
      utf8
          .encode(
            SipDmManager.formatReplyMessage(quotedText: 'hello', replyText: ''),
          )
          .length,
    );
    expect(bytes, greaterThan('hello'.length));
  });

  test('a reply finds the message it quotes', () {
    final original = _entry('see you at the hut');
    final other = _entry('unrelated');
    final reply = _entry(
      '> see you at the hut\nok',
      replyTo: 'see you at the hut',
    );
    final history = [original, other, reply];
    expect(findHandshakeReplyTarget(reply, history), same(original));
  });
}
