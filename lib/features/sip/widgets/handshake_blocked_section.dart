// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

// Blocked people, collapsed by default and last on the Handshake screen.
//
// Render-layer only: building this section reads the block list and
// names, nothing else. Unblock goes through a confirm sheet; no row here
// opens a conversation or sends anything.

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/logging.dart';
import '../../../core/theme.dart';
import '../../../core/widgets/app_bottom_sheet.dart';
import '../../../providers/peer_safety_providers.dart';
import '../../../services/haptic_service.dart';
import '../providers/handshake_people_providers.dart';

/// Collapsible list of blocked people with Unblock.
class HandshakeBlockedSection extends ConsumerStatefulWidget {
  const HandshakeBlockedSection({super.key, required this.blockedPeerNodeIds});

  final List<int> blockedPeerNodeIds;

  @override
  ConsumerState<HandshakeBlockedSection> createState() =>
      _HandshakeBlockedSectionState();
}

class _HandshakeBlockedSectionState
    extends ConsumerState<HandshakeBlockedSection> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final count = widget.blockedPeerNodeIds.length;
    return Material(
      color: context.card,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppTheme.radius12),
        side: BorderSide(color: context.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          MergeSemantics(
            child: Semantics(
              button: true,
              header: true,
              expanded: _expanded,
              child: InkWell(
                onTap: () {
                  ref.read(hapticServiceProvider).trigger(HapticType.selection);
                  setState(() => _expanded = !_expanded);
                },
                child: ConstrainedBox(
                  constraints: const BoxConstraints(
                    minHeight: AppTheme.spacing48,
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppTheme.spacing16,
                      vertical: AppTheme.spacing12,
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Wrap(
                                spacing: AppTheme.spacing8,
                                children: [
                                  Text(
                                    l10n.sipHubSectionBlocked,
                                    style: context.bodyStyle?.copyWith(
                                      color: context.textPrimary,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  Text(
                                    context.formatCount(count),
                                    style: context.bodyStyle?.copyWith(
                                      color: context.textTertiary,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: AppTheme.spacing2),
                              Text(
                                l10n.sipHubBlockedEmptySubtitle,
                                style: context.bodySmallStyle?.copyWith(
                                  color: context.textTertiary,
                                ),
                              ),
                            ],
                          ),
                        ),
                        ExcludeSemantics(
                          child: Icon(
                            _expanded ? Icons.expand_less : Icons.expand_more,
                            color: context.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
          if (_expanded)
            for (final nodeId in widget.blockedPeerNodeIds)
              _BlockedPersonRow(peerNodeId: nodeId),
        ],
      ),
    );
  }
}

class _BlockedPersonRow extends ConsumerWidget {
  const _BlockedPersonRow({required this.peerNodeId});

  final int peerNodeId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final name = ref.watch(handshakeDisplayNameProvider(peerNodeId));
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppTheme.spacing16,
        0,
        AppTheme.spacing8,
        AppTheme.spacing8,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: MergeSemantics(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    name,
                    style: context.bodySecondaryStyle?.copyWith(
                      color: context.textPrimary,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  Text(
                    l10n.sipHubBlockedPeerSubtitle,
                    style: context.bodySmallStyle?.copyWith(
                      color: context.textTertiary,
                    ),
                  ),
                ],
              ),
            ),
          ),
          TextButton(
            onPressed: () => _onUnblock(context, ref),
            style: TextButton.styleFrom(
              foregroundColor: context.accentTextColor,
              minimumSize: const Size(0, kMinInteractiveDimension),
            ),
            child: Text(l10n.sipHubUnblockAction),
          ),
        ],
      ),
    );
  }

  Future<void> _onUnblock(BuildContext context, WidgetRef ref) async {
    ref.read(hapticServiceProvider).trigger(HapticType.medium);
    final manager = ref.read(peerSafetyManagerProvider.notifier);
    final l10n = context.l10n;
    final confirmed = await AppBottomSheet.showConfirm(
      context: context,
      title: l10n.sipHubUnblockConfirmTitle,
      message: l10n.sipHubUnblockConfirmBody,
      confirmLabel: l10n.sipHubUnblockConfirmAction,
      cancelLabel: l10n.sipHubUnblockConfirmCancel,
    );
    if (confirmed != true) return;
    AppLogging.sip(
      'HANDSHAKE_UI: unblock confirmed for '
      'peer=0x${peerNodeId.toRadixString(16)}',
    );
    await manager.unblock(peerNodeId);
  }
}
