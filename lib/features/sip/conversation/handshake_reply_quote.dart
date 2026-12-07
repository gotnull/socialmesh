// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

// Reply quotes. The wire carries a reply as "> quote\nreply" with no
// reference to the quoted message, so a quoted sketch or Morse message
// starts with a fixed marker character that both phones match on, and
// the reader sees a word in their own language in its place. The
// markers are wire content only and never appear on screen.

import 'dart:convert';

import '../../../l10n/app_localizations.dart';
import '../../../services/protocol/sip/sip_dm.dart';

/// Leading character of a quoted sketch on the wire.
const String handshakeInkQuoteMarker = '\u{1F3A8}';

/// Leading character of a quoted Morse message or tune on the wire.
const String handshakeSignalQuoteMarker = '\u{1F4E1}';

/// The quote text sent on the wire when replying to [entry].
String handshakeReplyWireQuote(AppLocalizations l10n, SipDmHistoryEntry entry) {
  return switch (entry.contentType) {
    SipDmContentType.ink =>
      '$handshakeInkQuoteMarker ${l10n.handshakeSketchContent}',
    SipDmContentType.signal =>
      '$handshakeSignalQuoteMarker ${l10n.handshakeContentMorseOrTune}',
    _ => SipDmManager.extractReplyBody(entry.text),
  };
}

/// The quote as shown to the reader: a marked quote becomes a word in the
/// reader's language.
String handshakeReplyQuoteDisplay(AppLocalizations l10n, String quote) {
  if (quote.startsWith(handshakeInkQuoteMarker)) {
    return l10n.handshakeSketchContent;
  }
  if (quote.startsWith(handshakeSignalQuoteMarker)) {
    return l10n.handshakeContentMorseOrTune;
  }
  return quote;
}

/// UTF-8 bytes the reply quote adds in front of the typed text, so the
/// composer's budget counts the whole message that goes on the wire.
int handshakeReplyPrefixBytes(String wireQuote) {
  return utf8
      .encode(
        SipDmManager.formatReplyMessage(quotedText: wireQuote, replyText: ''),
      )
      .length;
}

/// Best match for the message a reply quotes, searching back from the
/// reply. The quote is truncated text, so this is a heuristic; null when
/// nothing matches.
SipDmHistoryEntry? findHandshakeReplyTarget(
  SipDmHistoryEntry reply,
  List<SipDmHistoryEntry> history,
) {
  final replyIndex = history.indexOf(reply);
  final quote = reply.replyToText;
  if (replyIndex <= 0 || quote == null || quote.isEmpty) return null;
  final isInk = quote.startsWith(handshakeInkQuoteMarker);
  final isSignal = quote.startsWith(handshakeSignalQuoteMarker);
  final probe = quote.endsWith('...')
      ? quote.substring(0, quote.length - 3)
      : quote;
  for (var i = replyIndex - 1; i >= 0; i--) {
    final candidate = history[i];
    if (isInk) {
      if (candidate.contentType == SipDmContentType.ink) return candidate;
    } else if (isSignal) {
      if (candidate.contentType == SipDmContentType.signal) return candidate;
    } else if (candidate.contentType == SipDmContentType.text) {
      final body = SipDmManager.extractReplyBody(candidate.text);
      if (probe.isNotEmpty && body.startsWith(probe)) return candidate;
    }
  }
  return null;
}
