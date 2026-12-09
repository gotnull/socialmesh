// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)
import 'package:flutter/material.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/widgets/animated_empty_state.dart';

/// Shown in the detail pane beside the conversation list when it has no
/// conversation to show: before one is picked, or while the picked
/// conversation is open full screen on top.
class MessagesPaneEmptyState extends StatelessWidget {
  const MessagesPaneEmptyState({super.key, required this.openFullScreen});

  /// True while the picked conversation is open full screen.
  final bool openFullScreen;

  static const _icons = [
    Icons.chat_bubble_outline,
    Icons.forum_outlined,
    Icons.mark_chat_unread_outlined,
    Icons.tag,
  ];

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final config = openFullScreen
        ? AnimatedEmptyStateConfig(
            icons: _icons,
            taglines: [l10n.messagesPaneOpenFullScreenTagline],
            titlePrefix: l10n.messagesPaneOpenFullScreenTitlePrefix,
            titleKeyword: l10n.messagesPaneOpenFullScreenTitleKeyword,
            titleSuffix: l10n.messagesPaneOpenFullScreenTitleSuffix,
          )
        : AnimatedEmptyStateConfig(
            icons: _icons,
            taglines: [l10n.messagesPaneEmptyTagline],
            titlePrefix: l10n.messagesPaneEmptyTitlePrefix,
            titleKeyword: l10n.messagesPaneEmptyTitleKeyword,
            titleSuffix: l10n.messagesPaneEmptyTitleSuffix,
          );
    return AnimatedEmptyState(config: config);
  }
}
