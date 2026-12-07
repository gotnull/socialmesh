// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

// Keeps the message a reader is looking at in place while the
// conversation changes below it.
//
// The conversation is a reversed list: offset 0 is the newest message,
// just above the composer. At the bottom nothing needs doing, because a
// new or growing newest message lays out at offset 0 and pushes older
// ones up. A reader who has scrolled up is anchored to the lowest message
// whose bottom edge is in view. When the list's extent changes (a new
// message, a game move, a reaction, a replay below the anchor), the
// physics returns the old offset plus however far the anchor's layout
// offset moved, inside layout, so no frame is painted at the wrong
// place. This is how native lists keep their anchor; Flutter has no
// built-in equivalent (docs/research/handshake-ux/viewport-stability.md).

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// The message a scrolled-up reader is anchored to, and where it was laid
/// out.
class HandshakeConversationAnchor {
  /// Key of the sliver that lays out the conversation, newest first.
  final GlobalKey sliverKey = GlobalKey();

  /// Maps a laid-out child's index to the timeline entry it shows, or null
  /// for a row that is not an entry. Set by the screen on every build.
  Object? Function(int index)? entryAt;

  Object? _entry;
  double? _layoutOffset;

  /// Whether a reader is anchored (scrolled up from the newest message).
  bool get isSet => _entry != null;

  RenderSliverMultiBoxAdaptor? get _sliver {
    final render = sliverKey.currentContext?.findRenderObject();
    return render is RenderSliverMultiBoxAdaptor ? render : null;
  }

  /// Records the lowest message whose bottom edge is in view at [pixels],
  /// or clears the anchor when the reader is [atBottom].
  void record({required double pixels, required bool atBottom}) {
    if (atBottom) {
      clear();
      return;
    }
    final sliver = _sliver;
    final entryAt = this.entryAt;
    if (sliver == null || entryAt == null) return;
    Object? best;
    double? bestOffset;
    for (
      var child = sliver.firstChild;
      child != null;
      child = sliver.childAfter(child)
    ) {
      final offset = sliver.childScrollOffset(child);
      if (offset == null || offset < pixels) continue;
      if (bestOffset != null && offset >= bestOffset) continue;
      final entry = entryAt(sliver.indexOf(child));
      if (entry == null) continue;
      best = entry;
      bestOffset = offset;
    }
    if (best == null) return;
    _entry = best;
    _layoutOffset = bestOffset;
  }

  /// Forgets the anchor: the reader is back at the newest message, or
  /// asked to move somewhere else.
  void clear() {
    _entry = null;
    _layoutOffset = null;
  }

  /// [pixels] moved by however far the anchored message's layout offset
  /// changed since it was recorded. Returns [pixels] unchanged when the
  /// anchor is not laid out.
  double adjust(double pixels) {
    final entry = _entry;
    final previous = _layoutOffset;
    final sliver = _sliver;
    final entryAt = this.entryAt;
    if (entry == null || previous == null || sliver == null) return pixels;
    if (entryAt == null) return pixels;
    for (
      var child = sliver.firstChild;
      child != null;
      child = sliver.childAfter(child)
    ) {
      if (!identical(entryAt(sliver.indexOf(child)), entry)) continue;
      final offset = sliver.childScrollOffset(child);
      if (offset == null) return pixels;
      _layoutOffset = offset;
      return pixels + (offset - previous);
    }
    return pixels;
  }
}

/// Scroll physics that keeps a [HandshakeConversationAnchor] in place
/// when the conversation's extent changes. Applied on top of the
/// platform's own physics.
class HandshakeAnchoredScrollPhysics extends ScrollPhysics {
  const HandshakeAnchoredScrollPhysics({required this.anchor, super.parent});

  final HandshakeConversationAnchor anchor;

  @override
  HandshakeAnchoredScrollPhysics applyTo(ScrollPhysics? ancestor) {
    return HandshakeAnchoredScrollPhysics(
      anchor: anchor,
      parent: buildParent(ancestor),
    );
  }

  @override
  double adjustPositionForNewDimensions({
    required ScrollMetrics oldPosition,
    required ScrollMetrics newPosition,
    required bool isScrolling,
    required double velocity,
  }) {
    final pixels = super.adjustPositionForNewDimensions(
      oldPosition: oldPosition,
      newPosition: newPosition,
      isScrolling: isScrolling,
      velocity: velocity,
    );
    if (!anchor.isSet) return pixels;
    return anchor.adjust(pixels);
  }
}
