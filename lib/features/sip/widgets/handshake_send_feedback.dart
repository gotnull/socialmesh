// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

// Shared send feedback for every Handshake composer (text, sketch, Morse,
// tune, game). A refusal the router returns before anything is sent reads
// "Not sent: <reason>" with a Try again; nothing here claims a message was
// sent, delivered or encrypted. The fill meter replaces byte counters with
// plain words; the exact size is one tap away.

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/theme.dart';
import '../../../l10n/app_localizations.dart';
import '../../../services/haptic_service.dart';
import '../../../services/protocol/sip/sip_dm.dart';

/// Why a Handshake send was refused before it left the phone.
enum HandshakeNotSentReason {
  notConnected,
  blocked,
  tooFast,
  airtime,
  tooLong,
  ended,
  unsupported,
  failed,
}

/// The one mapping from a router refusal to a reason. Every composer uses
/// it, so no refusal falls through to a catch-all sentence.
HandshakeNotSentReason handshakeNotSentReasonFor(SipDmSendError? error) {
  return switch (error) {
    SipDmSendError.peerBlocked => HandshakeNotSentReason.blocked,
    SipDmSendError.peerRateLimited => HandshakeNotSentReason.tooFast,
    SipDmSendError.budgetExhausted => HandshakeNotSentReason.airtime,
    SipDmSendError.textTooLong => HandshakeNotSentReason.tooLong,
    SipDmSendError.sessionClosed ||
    SipDmSendError.sessionNotFound => HandshakeNotSentReason.ended,
    SipDmSendError.peerUnsupported => HandshakeNotSentReason.unsupported,
    SipDmSendError.emptyText ||
    SipDmSendError.encodingFailed ||
    SipDmSendError.invalidSketch ||
    null => HandshakeNotSentReason.failed,
  };
}

/// The sentence shown for [reason], always starting "Not sent:".
String handshakeNotSentText(
  AppLocalizations l10n,
  HandshakeNotSentReason reason,
) {
  return switch (reason) {
    HandshakeNotSentReason.notConnected => l10n.handshakeNotSentNotConnected,
    HandshakeNotSentReason.blocked => l10n.handshakeNotSentBlocked,
    HandshakeNotSentReason.tooFast => l10n.handshakeNotSentTooFast,
    HandshakeNotSentReason.airtime => l10n.handshakeNotSentAirtime,
    HandshakeNotSentReason.tooLong => l10n.handshakeNotSentTooLong,
    HandshakeNotSentReason.ended => l10n.handshakeNotSentEnded,
    HandshakeNotSentReason.unsupported => l10n.handshakeNotSentUnsupported,
    HandshakeNotSentReason.failed => l10n.handshakeNotSentFailed,
  };
}

/// Inline "Not sent: reason" line with an optional Try again. It is a
/// live region, so a screen reader announces it when it appears.
class HandshakeNotSentNotice extends StatelessWidget {
  const HandshakeNotSentNotice({super.key, required this.reason, this.onRetry});

  final HandshakeNotSentReason reason;

  /// Retries the same draft. Null hides Try again (for example when the
  /// person is blocked and a retry cannot succeed).
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final text = handshakeNotSentText(l10n, reason);
    final textTheme = Theme.of(context).textTheme;
    // Stacked rather than side by side, so the sentence and the button
    // both fit at the largest text sizes.
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Semantics(
          liveRegion: true,
          child: Text(
            text,
            style: textTheme.bodyMedium?.copyWith(
              color: context.errorTextColor,
            ),
          ),
        ),
        if (onRetry != null)
          TextButton(
            onPressed: onRetry,
            style: TextButton.styleFrom(
              minimumSize: const Size(
                kMinInteractiveDimension,
                kMinInteractiveDimension,
              ),
              padding: const EdgeInsets.symmetric(
                horizontal: AppTheme.spacing0,
              ),
              foregroundColor: context.accentTextColor,
            ),
            child: Text(l10n.handshakeTryAgain),
          ),
      ],
    );
  }
}

/// How full a draft is, in words.
String handshakeFillWords(AppLocalizations l10n, int used, int max) {
  if (max <= 0 || used > max) return l10n.handshakeFillTooMuch;
  if (used == max) return l10n.handshakeFillFull;
  if (used >= max * HandshakeFillMeter.nearlyFullFraction) {
    return l10n.handshakeFillNearlyFull;
  }
  return l10n.handshakeFillPlenty;
}

/// Fill meter for a Handshake draft: a bar and plain words. Tapping it
/// shows the exact size, which is technical detail and hidden by default.
class HandshakeFillMeter extends ConsumerStatefulWidget {
  const HandshakeFillMeter({super.key, required this.used, required this.max});

  /// Encoded size of the draft.
  final int used;

  /// The most one message can carry.
  final int max;

  /// From this share of [max] on, the words read "Nearly full".
  static const double nearlyFullFraction = 0.75;

  @override
  ConsumerState<HandshakeFillMeter> createState() => _HandshakeFillMeterState();
}

class _HandshakeFillMeterState extends ConsumerState<HandshakeFillMeter> {
  bool _showDetail = false;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final textTheme = Theme.of(context).textTheme;
    final over = widget.used > widget.max;
    final fraction = widget.max <= 0
        ? 1.0
        : (widget.used / widget.max).clamp(0.0, 1.0);
    final words = handshakeFillWords(l10n, widget.used, widget.max);
    final barColour = over ? SemanticColors.error : context.accentColor;
    final wordsColour = over ? context.errorTextColor : context.textSecondary;
    void toggle() {
      ref.read(hapticServiceProvider).trigger(HapticType.selection);
      setState(() => _showDetail = !_showDetail);
    }

    // excludeSemantics drops the InkWell's own tap, so the node carries
    // the same tap itself, and says whether the size is showing.
    return Semantics(
      button: true,
      expanded: _showDetail,
      label: words,
      value: _showDetail
          ? l10n.handshakeFillDetail(widget.used, widget.max)
          : null,
      hint: _showDetail
          ? l10n.handshakeFillDetailsHide
          : l10n.handshakeFillDetailsShow,
      onTap: toggle,
      excludeSemantics: true,
      child: InkWell(
        onTap: toggle,
        borderRadius: BorderRadius.circular(AppTheme.radius8),
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            minHeight: kMinInteractiveDimension,
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: AppTheme.spacing4),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(AppTheme.radius4),
                  child: LinearProgressIndicator(
                    value: fraction,
                    minHeight: AppTheme.spacing6,
                    color: barColour,
                    backgroundColor: context.border,
                  ),
                ),
                const SizedBox(height: AppTheme.spacing4),
                Text(
                  // Over the limit the words carry the state, not only the
                  // bar colour.
                  words,
                  style: textTheme.bodySmall?.copyWith(color: wordsColour),
                ),
                if (_showDetail)
                  Text(
                    l10n.handshakeFillDetail(widget.used, widget.max),
                    style: textTheme.bodySmall?.copyWith(
                      color: context.textSecondary,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
