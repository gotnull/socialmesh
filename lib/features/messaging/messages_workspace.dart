// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/layout/adaptive_layout_scope.dart';
import '../../core/safety/lifecycle_mixin.dart';
import '../../providers/open_routes_providers.dart';
import 'messages_container_screen.dart';
import 'messages_pane.dart';
import 'messaging_screen.dart';
import '../../core/l10n/l10n_extension.dart';
import '../../core/widgets/list_detail_panes.dart';
import '../../core/widgets/no_selection_placeholder.dart';

/// The Messages tab: the conversation lists alone on phones, and the lists
/// beside the picked conversation when the shell's layout has two panes
/// (docs/research/adaptive-ui/README.md, C4).
///
/// When two panes become one while a conversation is picked, it opens full
/// screen with the pane chat's draft, reply, position and focus, once this
/// tab's route is on top again if something covers it.
class MessagesWorkspace extends ConsumerStatefulWidget {
  const MessagesWorkspace({super.key});

  @override
  ConsumerState<MessagesWorkspace> createState() => _MessagesWorkspaceState();
}

class _MessagesWorkspaceState extends ConsumerState<MessagesWorkspace>
    with LifecycleSafeMixin<MessagesWorkspace> {
  final _collapsed = CollapsedPick<MessagesPaneSelection>();
  ChatHandoff? _handoff;

  @override
  Widget build(BuildContext context) {
    final decision = AdaptiveLayoutScope.maybeOf(context);
    final twoPanes = decision?.panes == 2;
    final picked = ref.watch(messagesPaneSelectionProvider);
    if (twoPanes) _handoff = null;
    final openNow = _collapsed.track(
      twoPanes: twoPanes,
      picked: picked,
      routeIsCurrent: ModalRoute.of(context)?.isCurrent ?? true,
      // The pane chat hands off in deactivate, during this frame; take it
      // before the slot discards it.
      onCollapse: (picked) => WidgetsBinding.instance.addPostFrameCallback((_) {
        _handoff = ref.read(chatHandoffSlotProvider).take(picked.routeTag);
      }),
    );
    if (openNow != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _open(openNow));
    }

    return ListDetailPanes(
      listWidth: twoPanes ? decision!.listPaneWidth : null,
      list: const MessagesContainerScreen(),
      detail: (_) => _detailPane(picked),
    );
  }

  Widget _detailPane(MessagesPaneSelection? picked) {
    if (picked == null) {
      return NoSelectionPlaceholder(
        label: context.l10n.messagesPaneNoSelection,
      );
    }
    final openFullScreen = ref.watch(
      openTaggedRoutesProvider.select(
        (open) => open.containsKey(picked.routeTag),
      ),
    );
    // Nothing to show while the picked conversation is open full screen on
    // top.
    if (openFullScreen) return const SizedBox.shrink();
    return ChatScreen(
      key: ValueKey(picked.routeTag),
      type: picked.type,
      nodeNum: picked.nodeNum,
      channelIndex: picked.channelIndex,
      title: picked.title,
      avatarColor: picked.avatarColor,
      inPane: true,
    );
  }

  void _open(MessagesPaneSelection target) {
    if (!mounted) return;
    final handoff = _handoff;
    _handoff = null;
    if (ref.read(openTaggedRoutesProvider).containsKey(target.routeTag)) {
      return;
    }
    Navigator.push(
      context,
      MaterialPageRoute<void>(
        settings: RouteSettings(name: target.routeTag),
        builder: (_) => ChatScreen(
          type: target.type,
          nodeNum: target.nodeNum,
          channelIndex: target.channelIndex,
          title: target.title,
          avatarColor: target.avatarColor,
          handoff: handoff,
        ),
      ),
    );
  }
}
