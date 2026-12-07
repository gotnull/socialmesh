// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

// The tool tray behind the composer's "+": labelled tiles for Sketch,
// Game, Morse and Tune. A tool the other person's app cannot receive is
// left out and named in one line, so nothing offered can fail for that
// reason. Every tool needs its own explicit Send; nothing is sent by
// choosing a tile. Drafts outlive the tray: the sketch draft is held by
// the conversation, Morse and tune drafts by their provider.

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

  /// Brings the current game card into view.
  final VoidCallback onJumpToGame;
}

/// Opens the tool tray.
Future<void> showHandshakeToolTray(
  BuildContext context,
  HandshakeToolTrayConfig config,
) {
  return AppBottomSheet.showScrollable<void>(
    context: context,
    initialChildSize: 0.75,
    minChildSize: 0.5,
    maxChildSize: 0.95,
    builder: (controller) =>
        HandshakeToolTray(config: config, scrollController: controller),
  );
}

/// The tray: tiles first, then the chosen tool with a way back.
class HandshakeToolTray extends ConsumerStatefulWidget {
  const HandshakeToolTray({
    super.key,
    required this.config,
    required this.scrollController,
  });

  final HandshakeToolTrayConfig config;
  final ScrollController scrollController;

  @override
  ConsumerState<HandshakeToolTray> createState() => _HandshakeToolTrayState();
}

class _HandshakeToolTrayState extends ConsumerState<HandshakeToolTray> {
  HandshakeTool? _tool;

  void _open(HandshakeTool? tool) {
    ref.read(hapticServiceProvider).trigger(HapticType.selection);
    setState(() => _tool = tool);
  }

  @override
  Widget build(BuildContext context) {
    final tool = _tool;
    if (tool == null) return _tiles(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _ToolHeader(
          title: handshakeToolLabel(context.l10n, tool),
          onBack: () => _open(null),
        ),
        Expanded(child: _toolBody(tool)),
      ],
    );
  }

  Widget _tiles(BuildContext context) {
    final l10n = context.l10n;
    final textTheme = Theme.of(context).textTheme;
    final config = widget.config;
    final missing = HandshakeTool.values
        .where((t) => !config.available.contains(t))
        .map((t) => handshakeToolLabel(l10n, t))
        .toList();
    return ListView(
      controller: widget.scrollController,
      padding: const EdgeInsets.all(AppTheme.spacing16),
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
            child: _ToolTile(tool: tool, onTap: () => _open(tool)),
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

  Widget _toolBody(HandshakeTool tool) {
    final config = widget.config;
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
          onJumpToGame: () {
            Navigator.of(context).maybePop();
            config.onJumpToGame();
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
