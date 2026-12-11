// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/layout/adaptive_layout_scope.dart';
import '../../../core/safety/lifecycle_mixin.dart';
import '../../../core/widgets/list_detail_panes.dart';
import '../../../core/widgets/no_selection_placeholder.dart';
import '../../../providers/meshcore_providers.dart';
import '../../../providers/open_routes_providers.dart';
import '../meshcore_messages_pane.dart';
import 'meshcore_chat_screen.dart';

/// A MeshCore tab whose list opens chats: the list alone on phones, and
/// the list beside the picked conversation when the shell's layout has two
/// panes, as on the Meshtastic side. Used by the Messages tab (contacts and
/// channels) and the Nodes tab (a node opens its chat).
///
/// When two panes become one while a conversation is picked, it opens full
/// screen with the pane chat's draft, reply and focus, once this tab is
/// showing again if another tab or a route covers it. The MeshCore shell
/// keeps hidden tabs alive, so the pane chat is built only while its tab
/// shows: two tabs never hold the same chat.
class MeshCoreChatWorkspace extends ConsumerStatefulWidget {
  const MeshCoreChatWorkspace({
    super.key,
    required this.list,
    required this.selection,
    required this.emptyLabel,
  });

  final Widget list;

  /// The conversation picked in this tab.
  final NotifierProvider<
    MeshCoreMessagesPaneSelectionNotifier,
    MeshCoreMessagesPaneSelection?
  >
  selection;

  /// The detail pane's text before anything is picked.
  final String Function(BuildContext context) emptyLabel;

  @override
  ConsumerState<MeshCoreChatWorkspace> createState() =>
      _MeshCoreChatWorkspaceState();
}

class _MeshCoreChatWorkspaceState extends ConsumerState<MeshCoreChatWorkspace>
    with LifecycleSafeMixin<MeshCoreChatWorkspace> {
  final _collapsed = CollapsedPick<MeshCoreMessagesPaneSelection>();
  MeshCoreChatHandoff? _handoff;

  @override
  Widget build(BuildContext context) {
    final decision = AdaptiveLayoutScope.maybeOf(context);
    final twoPanes = decision?.panes == 2;
    final picked = ref.watch(widget.selection);
    if (twoPanes) _handoff = null;
    final openNow = _collapsed.track(
      twoPanes: twoPanes,
      picked: picked,
      routeIsCurrent: listScreenShowing(context),
      // The pane chat hands off in deactivate, during this frame; take it
      // before the slot discards it.
      onCollapse: (picked) => WidgetsBinding.instance.addPostFrameCallback((_) {
        _handoff = ref
            .read(meshCoreChatHandoffSlotProvider)
            .take(picked.routeTag);
      }),
    );
    if (openNow != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _open(openNow));
    }

    return ListDetailPanes(
      listWidth: twoPanes ? decision!.listPaneWidth : null,
      list: widget.list,
      detail: (_) => _detailPane(picked),
    );
  }

  Widget _detailPane(MeshCoreMessagesPaneSelection? picked) {
    final chat = picked == null ? null : _chatFor(picked, watch: true);
    if (picked == null || chat == null) {
      return NoSelectionPlaceholder(label: widget.emptyLabel(context));
    }
    // A hidden tab drops its pane chat, so the tab on screen is the only
    // one holding this conversation.
    if (!Visibility.of(context)) return const SizedBox.shrink();
    final openFullScreen = ref.watch(
      openTaggedRoutesProvider.select(
        (open) => open.containsKey(picked.routeTag),
      ),
    );
    // Nothing to show while the picked conversation is open full screen on
    // top.
    if (openFullScreen) return const SizedBox.shrink();
    return chat(inPane: true, handoff: null);
  }

  // Builds the chat for [picked] from the contact or channel as it is now,
  // or returns null when it no longer exists (deleted or forgotten).
  MeshCoreChatScreen Function({
    required bool inPane,
    required MeshCoreChatHandoff? handoff,
  })?
  _chatFor(MeshCoreMessagesPaneSelection picked, {required bool watch}) {
    final key = ValueKey(picked.routeTag);
    final publicKeyHex = picked.publicKeyHex;
    if (publicKeyHex != null) {
      final contacts = watch
          ? ref.watch(meshCoreContactsProvider.select((s) => s.contacts))
          : ref.read(meshCoreContactsProvider).contacts;
      final contact = contacts
          .where((c) => c.publicKeyHex == publicKeyHex)
          .firstOrNull;
      if (contact == null) return null;
      return ({required inPane, required handoff}) =>
          MeshCoreChatScreen.contact(
            key: key,
            contact: contact,
            inPane: inPane,
            handoff: handoff,
          );
    }
    final channels = watch
        ? ref.watch(meshCoreChannelsProvider.select((s) => s.channels))
        : ref.read(meshCoreChannelsProvider).channels;
    final channel = channels
        .where((c) => c.index == picked.channelIndex)
        .firstOrNull;
    if (channel == null) return null;
    return ({required inPane, required handoff}) => MeshCoreChatScreen.channel(
      key: key,
      channel: channel,
      inPane: inPane,
      handoff: handoff,
    );
  }

  void _open(MeshCoreMessagesPaneSelection target) {
    if (!mounted) return;
    final handoff = _handoff;
    _handoff = null;
    if (ref.read(openTaggedRoutesProvider).containsKey(target.routeTag)) {
      return;
    }
    final chat = _chatFor(target, watch: false);
    if (chat == null) return;
    Navigator.push(
      context,
      MaterialPageRoute<void>(
        settings: RouteSettings(name: target.routeTag),
        builder: (_) => chat(inPane: false, handoff: handoff),
      ),
    );
  }
}
