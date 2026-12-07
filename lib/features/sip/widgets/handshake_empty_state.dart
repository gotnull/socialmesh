// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

// Empty states for the Handshake screen: nothing to show yet (with Look
// for people), and no radio connected.

import 'package:flutter/material.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/widgets/animated_empty_state.dart';

/// Shown when every Handshake section is empty, or when no radio is
/// connected ([connected] false).
class HandshakeEmptyState extends StatelessWidget {
  const HandshakeEmptyState({
    super.key,
    required this.connected,
    required this.scanning,
    this.onLookForPeople,
  });

  final bool connected;
  final bool scanning;
  final VoidCallback? onLookForPeople;

  static const List<IconData> _icons = [
    Icons.handshake_outlined,
    Icons.people_outline,
    Icons.person_search,
    Icons.chat_bubble_outline,
    Icons.draw_outlined,
    Icons.sports_esports_outlined,
    Icons.music_note_outlined,
    Icons.cell_tower,
  ];

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    if (!connected) {
      return AnimatedEmptyState(
        config: AnimatedEmptyStateConfig(
          icons: _icons,
          taglines: [l10n.handshakeNotConnectedTagline],
          titlePrefix: l10n.handshakeNotConnectedTitlePrefix,
          titleKeyword: l10n.handshakeNotConnectedTitleKeyword,
          titleSuffix: l10n.handshakeNotConnectedTitleSuffix,
        ),
      );
    }
    return AnimatedEmptyState(
      config: AnimatedEmptyStateConfig(
        icons: _icons,
        taglines: [
          l10n.sipHubScanningTagline1,
          l10n.sipHubScanningTagline2,
          l10n.sipHubScanningTagline3,
          l10n.sipHubScanningTagline4,
        ],
        titlePrefix: l10n.sipHubScanningTitlePrefix,
        titleKeyword: l10n.sipHubScanningTitleKeyword,
        titleSuffix: l10n.sipHubScanningTitleSuffix,
        actionLabel: l10n.sipDiscoveryScanButton,
        actionIcon: Icons.person_search,
        onAction: scanning ? null : onLookForPeople,
        actionEnabled: !scanning,
        actionDisabledReason: scanning ? l10n.sipScanningIndicator : null,
      ),
    );
  }
}
