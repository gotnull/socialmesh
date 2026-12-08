// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

// A conversation entry that arrived while the screen is open grows in
// instead of appearing at full height in one frame. Its height grows from
// zero, so older messages slide up over the animation rather than jumping,
// and a reader who has scrolled up stays still because the anchor absorbs
// each frame's change. Fade, size and scale share one curve, the scale
// anchored on the sender's side (docs/research/handshake-ux/
// viewport-stability.md section 5).

import 'package:flutter/material.dart';

import '../../../core/utils/reduce_motion.dart';

/// Plays the arrival animation once, when first built with [animate].
class HandshakeArrivalTransition extends StatefulWidget {
  const HandshakeArrivalTransition({
    super.key,
    required this.animate,
    required this.outbound,
    required this.child,
  });

  /// Whether this entry arrived while the screen was open. Read only when
  /// the widget is first built, so a rebuild never replays it.
  final bool animate;

  /// Sent from this phone: the scale grows from the bottom right.
  final bool outbound;

  final Widget child;

  static const Duration duration = Duration(milliseconds: 250);

  @override
  State<HandshakeArrivalTransition> createState() =>
      _HandshakeArrivalTransitionState();
}

class _HandshakeArrivalTransitionState extends State<HandshakeArrivalTransition>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: HandshakeArrivalTransition.duration,
    value: widget.animate ? 0 : 1,
  );
  late final Animation<double> _curve = CurvedAnimation(
    parent: _controller,
    curve: Curves.linearToEaseOut,
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_controller.isCompleted || _controller.isAnimating) return;
    if (shouldReduceMotion(context)) {
      _controller.value = 1;
    } else {
      _controller.forward();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: _curve,
      child: SizeTransition(
        sizeFactor: _curve,
        child: ScaleTransition(
          scale: _curve,
          alignment: widget.outbound
              ? Alignment.bottomRight
              : Alignment.bottomLeft,
          // SizeTransition aligns its child to the start with a loose
          // width; full width keeps the entry's own alignment, so an
          // outgoing bubble stays on the right.
          child: SizedBox(width: double.infinity, child: widget.child),
        ),
      ),
    );
  }
}
