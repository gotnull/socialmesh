// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/routing/conversation_routes.dart';
import '../../core/widgets/list_detail_panes.dart';

// State for the MeshCore Messages tab's list-detail layout on two-pane
// windows (docs/research/adaptive-ui/README.md, C4 and C5), the same as
// the Meshtastic tab's. UI state only.

/// The MeshCore conversation shown in the detail pane beside the
/// conversation lists: a contact by public key, or a channel by slot.
@immutable
class MeshCoreMessagesPaneSelection {
  const MeshCoreMessagesPaneSelection.contact(String this.publicKeyHex)
    : channelIndex = null;

  const MeshCoreMessagesPaneSelection.channel(int this.channelIndex)
    : publicKeyHex = null;

  final String? publicKeyHex;
  final int? channelIndex;

  /// The conversation's route tag, the same one its full-screen route
  /// carries.
  String get routeTag => publicKeyHex != null
      ? meshCoreContactRouteName(publicKeyHex!)
      : meshCoreChannelRouteName(channelIndex!);

  @override
  bool operator ==(Object other) =>
      other is MeshCoreMessagesPaneSelection && other.routeTag == routeTag;

  @override
  int get hashCode => routeTag.hashCode;
}

class MeshCoreMessagesPaneSelectionNotifier
    extends Notifier<MeshCoreMessagesPaneSelection?> {
  @override
  MeshCoreMessagesPaneSelection? build() => null;

  void select(MeshCoreMessagesPaneSelection selection) => state = selection;
}

final meshCoreMessagesPaneSelectionProvider =
    NotifierProvider<
      MeshCoreMessagesPaneSelectionNotifier,
      MeshCoreMessagesPaneSelection?
    >(MeshCoreMessagesPaneSelectionNotifier.new);

/// The contact whose chat is shown beside the Nodes list; the Nodes tab's
/// own pick, separate from the Messages tab's.
final meshCoreNodesPaneSelectionProvider =
    NotifierProvider<
      MeshCoreMessagesPaneSelectionNotifier,
      MeshCoreMessagesPaneSelection?
    >(MeshCoreMessagesPaneSelectionNotifier.new);

/// What a MeshCore chat in the detail pane hands to its full-screen
/// successor when two panes become one: the draft with its cursor, the
/// reply target, and whether the composer had focus. The chat always
/// opens at the newest message, so there is no reading position to carry.
@immutable
class MeshCoreChatHandoff {
  const MeshCoreChatHandoff({
    required this.draft,
    this.replyToMessageId,
    this.composerFocused = false,
  });

  final TextEditingValue draft;
  final String? replyToMessageId;
  final bool composerFocused;
}

final meshCoreChatHandoffSlotProvider =
    Provider<PaneHandoffSlot<MeshCoreChatHandoff>>(
      (ref) => PaneHandoffSlot<MeshCoreChatHandoff>(),
    );
