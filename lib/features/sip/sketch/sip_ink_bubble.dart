// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

// Timeline item for one sketch. Decodes the stored payload on every build
// and falls back to a localised label when decoding fails, so no input can
// crash it. With a sender and time it reads as one screen reader button
// ("From Sam, sketch, 2:40pm") whose action opens the sketch larger.

import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/theme.dart';
import '../../../core/widgets/app_bottom_sheet.dart';
import '../../../services/haptic_service.dart';
import '../../../services/protocol/sip/sip_ink_constants.dart';
import '../../../services/protocol/sip/sip_ink_decoder.dart';
import '../../../services/protocol/sip/sip_ink_payload.dart';
import 'sip_ink_painter.dart';

/// Renders one sketch inline in the conversation. Tapping it opens the
/// sketch larger.
class SipInkBubble extends ConsumerWidget {
  const SipInkBubble({
    super.key,
    required this.payload,
    required this.isOutbound,
    this.senderLabel,
    this.timeLabel,
    this.size = defaultSize,
  });

  /// Default side length of the inline sketch.
  static const double defaultSize = 160;

  /// The encoded sketch as stored on the history entry.
  final Uint8List payload;

  /// Outbound sketches take the accent tint.
  final bool isOutbound;

  /// "From Sam" or "You".
  final String? senderLabel;

  /// Localised time of the item.
  final String? timeLabel;

  /// Side length of the inline sketch.
  final double size;

  String _semanticLabel(BuildContext context) {
    final l10n = context.l10n;
    final sender = senderLabel;
    final time = timeLabel;
    if (sender != null && time != null) {
      return l10n.handshakeSketchBubbleLabel(sender, time);
    }
    return l10n.handshakeSketchContent;
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final result = SipInkDecoder.decode(payload);
    if (!result.isOk) {
      return _Fallback(size: size, isOutbound: isOutbound);
    }
    final sketch = result.sketch;
    void enlarge() {
      ref.read(hapticServiceProvider).trigger(HapticType.light);
      _showEnlarged(context, sketch);
    }

    return Semantics(
      button: true,
      label: _semanticLabel(context),
      onTapHint: context.l10n.handshakeSketchEnlarge,
      excludeSemantics: true,
      onTap: enlarge,
      child: GestureDetector(
        onTap: enlarge,
        child: _SketchSurface(
          sketch: sketch,
          size: size,
          isOutbound: isOutbound,
        ),
      ),
    );
  }

  void _showEnlarged(BuildContext context, SipInkSketch? sketch) {
    final l10n = context.l10n;
    final width = MediaQuery.sizeOf(context).width;
    final side = width - AppTheme.spacing24 * 2;
    AppBottomSheet.show<void>(
      context: context,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(
            header: true,
            child: Text(
              l10n.handshakeSketchContent,
              style: Theme.of(context).textTheme.titleMedium,
            ),
          ),
          const SizedBox(height: AppTheme.spacing12),
          Center(
            child: Semantics(
              image: true,
              label: _semanticLabel(context),
              excludeSemantics: true,
              child: _SketchSurface(
                sketch: sketch,
                size: side,
                isOutbound: isOutbound,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Painted sketch on its tinted square.
class _SketchSurface extends StatelessWidget {
  const _SketchSurface({
    required this.sketch,
    required this.size,
    required this.isOutbound,
  });

  final SipInkSketch? sketch;
  final double size;
  final bool isOutbound;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: isOutbound
            ? context.accentColor.withValues(alpha: 0.10)
            : context.card,
        borderRadius: BorderRadius.circular(AppTheme.radius12),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(AppTheme.radius12),
        child: CustomPaint(
          painter: SipInkPainter(
            sketch: sketch,
            canvasSize: sketch?.canvasSize ?? SipInkConstants.canvas64,
            color: isOutbound ? context.accentTextColor : context.textPrimary,
            // Stored sketches carry no overflow tail; the painter still
            // needs a colour for it.
            overflowColor: Theme.of(context).colorScheme.error,
          ),
          size: Size(size, size),
        ),
      ),
    );
  }
}

class _Fallback extends StatelessWidget {
  final double size;
  final bool isOutbound;
  const _Fallback({required this.size, required this.isOutbound});

  @override
  Widget build(BuildContext context) {
    // At least the sketch's size, and free to grow so the label never
    // clips at large text.
    return Container(
      constraints: BoxConstraints(minWidth: size, minHeight: size),
      decoration: BoxDecoration(
        color: context.card,
        borderRadius: BorderRadius.circular(AppTheme.radius12),
      ),
      child: Padding(
        padding: const EdgeInsets.all(AppTheme.spacing12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.broken_image_outlined, color: context.textSecondary),
            const SizedBox(height: AppTheme.spacing8),
            Text(
              context.l10n.sipInkUnsupportedSketch,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: context.textSecondary),
            ),
          ],
        ),
      ),
    );
  }
}
