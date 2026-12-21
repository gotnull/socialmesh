// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

// The tool tray behind the composer's "+": labelled tiles for Sketch,
// Game, Morse and Tune in a compact sheet as tall as its content. A tool
// the other person's app cannot receive is left out and named in one
// line, so nothing offered can fail for that reason. Choosing a tile
// closes the tray and opens that tool in its own taller sheet, whose back
// arrow returns to the tray. Every tool needs its own explicit Send;
// nothing is sent by choosing a tile. Drafts outlive both sheets: the
// sketch draft is held by the conversation, Morse and tune drafts by
// their provider.

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/theme.dart';
import '../../../core/widgets/app_bottom_sheet.dart';
import '../../../l10n/app_localizations.dart';
import '../../../services/haptic_service.dart';
import '../../../services/protocol/sip/sip_ink_simplifier.dart';
import '../play/handshake_game_panel.dart';
import '../signal/sip_signal_composer_panel.dart';
import '../sketch/sip_ink_composer.dart';

/// A tool in the tray.
enum HandshakeTool { sketch, game, morse, tune }

/// Label of [tool] in the tray.
String handshakeToolLabel(AppLocalizations l10n, HandshakeTool tool) {
  return switch (tool) {
    HandshakeTool.sketch => l10n.handshakeToolSketch,
    HandshakeTool.game => l10n.handshakeToolGame,
    HandshakeTool.morse => l10n.handshakeToolMorse,
    HandshakeTool.tune => l10n.handshakeToolTune,
  };
}

IconData _toolIcon(HandshakeTool tool) {
  return switch (tool) {
    HandshakeTool.sketch => Icons.brush_outlined,
    HandshakeTool.game => Icons.sports_esports_outlined,
    HandshakeTool.morse => Icons.more_horiz,
    HandshakeTool.tune => Icons.music_note_outlined,
  };
}

/// Everything the tray needs from the conversation.
class HandshakeToolTrayConfig {
  const HandshakeToolTrayConfig({
    required this.sessionTag,
    required this.peerNodeId,
    required this.peerName,
    required this.available,
    required this.sketchDraft,
    required this.onSketchDraftChanged,
    required this.onSent,
    required this.onJumpToGame,
  });

  final int sessionTag;
  final int peerNodeId;
  final String peerName;

  /// Tools the other person's app can receive, in tray order.
  final List<HandshakeTool> available;

  /// Sketch strokes, owned by the conversation so they survive the tray.
  final List<SipInkRawStroke> sketchDraft;
  final VoidCallback onSketchDraftChanged;

  /// Called after any tool's send was taken by the router.
  final VoidCallback onSent;

  /// Brings the card of the game with this instance id into view.
  final ValueChanged<int> onJumpToGame;
}

// Caps the tray at the largest text sizes, where it scrolls instead of
// overflowing.
const double _trayMaxHeightFraction = 0.9;

/// Opens the tool tray. Resolves when the tray, or the tool chosen from
/// it, is closed.
Future<void> showHandshakeToolTray(
  BuildContext context,
  HandshakeToolTrayConfig config,
) async {
  while (true) {
    final tool = await AppBottomSheet.show<HandshakeTool>(
      context: context,
      maxHeightFraction: _trayMaxHeightFraction,
      child: SingleChildScrollView(child: HandshakeToolTray(config: config)),
    );
    if (tool == null || !context.mounted) return;
    final backToTray = await AppBottomSheet.showScrollable<bool>(
      context: context,
      initialChildSize: 0.75,
      minChildSize: 0.5,
      maxChildSize: 0.95,
      builder: (_) => HandshakeToolSheet(config: config, tool: tool),
    );
    if (backToTray != true || !context.mounted) return;
  }
}

/// The tray: one tile per tool the other person's app can receive.
/// Choosing a tile closes the tray with that tool.
class HandshakeToolTray extends ConsumerWidget {
  const HandshakeToolTray({super.key, required this.config});

  final HandshakeToolTrayConfig config;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final textTheme = Theme.of(context).textTheme;
    final missing = HandshakeTool.values
        .where((t) => !config.available.contains(t))
        .map((t) => handshakeToolLabel(l10n, t))
        .toList();
    void choose(HandshakeTool tool) {
      ref.read(hapticServiceProvider).trigger(HapticType.selection);
      Navigator.of(context).pop(tool);
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          header: true,
          child: Text(
            l10n.handshakeToolTrayTitle,
            style: textTheme.titleMedium?.copyWith(color: context.textPrimary),
          ),
        ),
        const SizedBox(height: AppTheme.spacing12),
        for (final tool in config.available)
          Padding(
            padding: const EdgeInsets.only(bottom: AppTheme.spacing8),
            child: _ToolTile(tool: tool, onTap: () => choose(tool)),
          ),
        if (missing.isNotEmpty) ...[
          const SizedBox(height: AppTheme.spacing4),
          Text(
            l10n.handshakeToolsUnavailable(config.peerName, missing.join(', ')),
            style: textTheme.bodySmall?.copyWith(color: context.textSecondary),
          ),
        ],
      ],
    );
  }
}

/// One tool in its own sheet. The back arrow closes it with true, which
/// returns to the tray.
class HandshakeToolSheet extends ConsumerWidget {
  const HandshakeToolSheet({
    super.key,
    required this.config,
    required this.tool,
  });

  final HandshakeToolTrayConfig config;
  final HandshakeTool tool;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _ToolHeader(
          title: handshakeToolLabel(context.l10n, tool),
          onBack: () {
            ref.read(hapticServiceProvider).trigger(HapticType.selection);
            Navigator.of(context).pop(true);
          },
        ),
        Expanded(child: _toolBody(context)),
      ],
    );
  }

  Widget _toolBody(BuildContext context) {
    return switch (tool) {
      HandshakeTool.sketch => SipInkComposer(
        sessionTag: config.sessionTag,
        enabled: true,
        draft: config.sketchDraft,
        onDraftChanged: config.onSketchDraftChanged,
        onSent: config.onSent,
      ),
      HandshakeTool.game => SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: AppTheme.spacing16),
        child: HandshakeGamePanel(
          sessionTag: config.sessionTag,
          peerNodeId: config.peerNodeId,
          onJumpToGame: (instanceId) {
            Navigator.of(context).maybePop();
            config.onJumpToGame(instanceId);
          },
          onOfferSent: () {
            Navigator.of(context).maybePop();
            config.onSent();
          },
        ),
      ),
      HandshakeTool.morse => SipSignalComposerPanel(
        sessionTag: config.sessionTag,
        kind: SipSignalComposerKind.morse,
        onSent: config.onSent,
      ),
      HandshakeTool.tune => SipSignalComposerPanel(
        sessionTag: config.sessionTag,
        kind: SipSignalComposerKind.tune,
        onSent: config.onSent,
      ),
    };
  }
}

class _ToolTile extends StatelessWidget {
  const _ToolTile({required this.tool, required this.onTap});

  final HandshakeTool tool;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final label = handshakeToolLabel(context.l10n, tool);
    return Semantics(
      button: true,
      label: label,
      excludeSemantics: true,
      onTap: onTap,
      child: Material(
        color: context.background,
        borderRadius: BorderRadius.circular(AppTheme.radius12),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(AppTheme.radius12),
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              minHeight: kMinInteractiveDimension + AppTheme.spacing8,
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: AppTheme.spacing16,
                vertical: AppTheme.spacing12,
              ),
              child: Row(
                children: [
                  Icon(_toolIcon(tool), color: context.accentColor),
                  const SizedBox(width: AppTheme.spacing12),
                  Expanded(
                    child: Text(
                      label,
                      style: Theme.of(context).textTheme.titleSmall
                          ?.copyWith(color: context.textPrimary),
                    ),
                  ),
                  Icon(Icons.chevron_right, color: context.textSecondary),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ToolHeader extends StatelessWidget {
  const _ToolHeader({required this.title, required this.onBack});

  final String title;
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: AppTheme.spacing4),
      child: Row(
        children: [
          IconButton(
            onPressed: onBack,
            tooltip: context.l10n.handshakeToolsBack,
            icon: Icon(Icons.arrow_back, color: context.textPrimary),
          ),
          const SizedBox(width: AppTheme.spacing4),
          Expanded(
            child: Semantics(
              header: true,
              child: Text(
                title,
                style: textTheme.titleMedium?.copyWith(
                  color: context.textPrimary,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
