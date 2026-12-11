// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/routing/conversation_routes.dart';
import '../../core/widgets/list_detail_panes.dart';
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

final chatHandoffSlotProvider = Provider<PaneHandoffSlot<ChatHandoff>>(
  (ref) => PaneHandoffSlot<ChatHandoff>(),
);
