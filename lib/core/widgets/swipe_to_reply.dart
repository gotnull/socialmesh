// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)
// lint-allow: haptic-feedback - onTap delegates to parent callback

import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';

import '../theme.dart';

/// Recognises a horizontal swipe towards the trailing edge of a message.
class SwipeToReply extends StatefulWidget {
  const SwipeToReply({
    super.key,
    required this.child,
    this.onReply,
    this.onTap,
    this.onLongPress,
  });

  final Widget child;
  final VoidCallback? onReply;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;

  @override
  State<SwipeToReply> createState() => _SwipeToReplyState();
}

class _SwipeToReplyState extends State<SwipeToReply> {
  double _distance = 0;

  void _reset() => setState(() => _distance = 0);

  void _finish(DragEndDetails _) {
    final shouldReply = _distance >= AppTheme.spacing48;
    _reset();
    if (shouldReply) widget.onReply?.call();
  }

  @override
  Widget build(BuildContext context) {
    final direction = Directionality.of(context) == TextDirection.ltr ? 1 : -1;
    final canReply = widget.onReply != null;
    // An accepted horizontal drag also ends on a pointer cancellation.
    return Listener(
      onPointerCancel: canReply ? (_) => _reset() : null,
      child: GestureDetector(
        dragStartBehavior: DragStartBehavior.down,
        onTap: widget.onTap,
        onLongPress: widget.onLongPress,
        onHorizontalDragUpdate: canReply
            ? (details) =>
                  setState(() => _distance += details.delta.dx * direction)
            : null,
        onHorizontalDragEnd: canReply ? _finish : null,
        onHorizontalDragCancel: canReply ? _reset : null,
        child: Transform.translate(
          offset: Offset(
            _distance.clamp(0.0, AppTheme.spacing12).toDouble() * direction,
            0,
          ),
          child: widget.child,
        ),
      ),
    );
  }
}
