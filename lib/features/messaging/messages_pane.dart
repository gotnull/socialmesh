// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/routing/conversation_routes.dart';
import '../../services/storage/conversation_read_position.dart';
import 'messaging_screen.dart';

// State for the Messages tab's list-detail layout on two-pane windows
// (docs/research/adaptive-ui/README.md, C4 and C5). UI state only.

/// The conversation shown in the detail pane beside the conversation list.
@immutable
class MessagesPaneSelection {
  const MessagesPaneSelection({
    required this.type,
    this.nodeNum,
    this.channelIndex,
    required this.title,
    this.avatarColor,
  });

  final ConversationType type;
  final int? nodeNum;
  final int? channelIndex;
  final String title;
  final int? avatarColor;

  /// The conversation's route tag, the same one its full-screen route
  /// carries.
  String get routeTag => type == ConversationType.directMessage
      ? meshtasticDmRouteName(nodeNum!)
      : meshtasticChannelRouteName(channelIndex!);

  @override
  bool operator ==(Object other) =>
      other is MessagesPaneSelection && other.routeTag == routeTag;

  @override
  int get hashCode => routeTag.hashCode;
}

class MessagesPaneSelectionNotifier extends Notifier<MessagesPaneSelection?> {
  @override
  MessagesPaneSelection? build() => null;

  void select(MessagesPaneSelection selection) => state = selection;

  void clear() => state = null;
}

final messagesPaneSelectionProvider =
    NotifierProvider<MessagesPaneSelectionNotifier, MessagesPaneSelection?>(
      MessagesPaneSelectionNotifier.new,
    );

/// What a chat in the detail pane hands to its full-screen successor when
/// two panes become one: the draft with its cursor, the reply target, where
/// the reader was, and whether the composer had focus.
@immutable
class ChatHandoff {
  const ChatHandoff({
    required this.draft,
    this.replyToMessageId,
    this.readPosition,
    this.composerFocused = false,
  });

  final TextEditingValue draft;
  final String? replyToMessageId;
  final ConversationReadPosition? readPosition;
  final bool composerFocused;
}

/// Holds a pane chat's hand-off between its `deactivate` and the messages
/// workspace taking it in the same frame's post-frame callback. An entry
/// nobody takes is discarded at the end of the next frame, so a draft never
/// outlives the layout change it was made for.
///
/// Written during the widget tree's build, so it is a plain object rather
/// than provider state.
class ChatHandoffSlot {
  final Map<String, ChatHandoff> _entries = {};

  void put(String routeTag, ChatHandoff handoff) {
    _entries[routeTag] = handoff;
    final scheduler = SchedulerBinding.instance;
    scheduler.addPostFrameCallback((_) {
      scheduler.addPostFrameCallback((_) {
        if (identical(_entries[routeTag], handoff)) _entries.remove(routeTag);
      });
      scheduler.scheduleFrame();
    });
  }

  /// Removes and returns the hand-off for [routeTag], if one is waiting.
  ChatHandoff? take(String routeTag) => _entries.remove(routeTag);

  /// Whether any hand-off is waiting.
  @visibleForTesting
  bool get isEmpty => _entries.isEmpty;
}

final chatHandoffSlotProvider = Provider<ChatHandoffSlot>(
  (ref) => ChatHandoffSlot(),
);
