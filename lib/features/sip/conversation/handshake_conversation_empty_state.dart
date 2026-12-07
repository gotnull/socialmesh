// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

// Empty state of an open Handshake conversation with no messages yet.

import 'package:flutter/material.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/widgets/animated_empty_state.dart';

/// Shown in an open conversation that holds no messages.
class HandshakeConversationEmptyState extends StatelessWidget {
  const HandshakeConversationEmptyState({super.key, required this.peerName});

  final String peerName;

  static const List<IconData> _icons = [Icons.handshake_outlined];

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return AnimatedEmptyState(
      config: AnimatedEmptyStateConfig(
        icons: _icons,
        taglines: [l10n.handshakeConversationEmptyTagline],
        titlePrefix: l10n.handshakeConversationEmptyTitlePrefix,
        titleKeyword: peerName,
        titleSuffix: l10n.handshakeConversationEmptyTitleSuffix,
      ),
    );
  }
}
