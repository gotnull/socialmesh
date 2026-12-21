// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

// Game tile of the conversation's tool tray. Games already under way are
// listed first with a way to show them. Choosing a game never sends it:
// the user confirms "Offer Sam a game of Connect Four" and taps Send
// offer. A refusal stays on screen as "Not sent: reason" with Try again.

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/safety/lifecycle_mixin.dart';
import '../../../core/theme.dart';
import '../../../core/widgets/primary_gradient_button.dart';
import '../../../l10n/app_localizations.dart';
import '../../../providers/sip_play_providers.dart';
import '../../../providers/sip_providers.dart';
import '../../../services/haptic_service.dart';
import '../../../services/protocol/sip/play/sip_play_constants.dart';
import '../../../services/protocol/sip/play/sip_play_engine.dart';
import '../../../services/protocol/sip/play/sip_play_registry.dart';
import '../../../services/protocol/sip/sip_dm.dart';
import '../providers/handshake_people_providers.dart';
import '../widgets/handshake_send_feedback.dart';
import 'handshake_game_actions.dart';
import 'handshake_game_adapters.dart';
import 'sip_play_bubble.dart';

/// Choose and offer a game, or jump to one already under way. The panel
/// does not scroll; the tray around it does.
class HandshakeGamePanel extends ConsumerStatefulWidget {
  const HandshakeGamePanel({
    super.key,
    required this.sessionTag,
    required this.peerNodeId,
    required this.onJumpToGame,
    required this.onOfferSent,
  });

  final int sessionTag;
  final int peerNodeId;

  /// Shows the game with this instance id in the conversation.
  final ValueChanged<int> onJumpToGame;

  /// Called once the router took the offer.
  final VoidCallback onOfferSent;

  @override
  ConsumerState<HandshakeGamePanel> createState() => _HandshakeGamePanelState();
}

class _HandshakeGamePanelState extends ConsumerState<HandshakeGamePanel>
    with LifecycleSafeMixin {
  SipPlayGameType? _selected;
  bool _sending = false;
  HandshakeGameSendResult? _refused;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final peerName = ref.watch(handshakeDisplayNameProvider(widget.peerNodeId));
    final ids = ref.watch(sipPlayInstanceIdsProvider(widget.sessionTag));
    final history =
        ref.watch(sipDmManagerProvider)?.getHistory(widget.sessionTag) ??
        const [];
    final underWay = <SipPlayInstanceState>[
      for (final id in ids)
        if (ref.watch(
              sipPlayInstanceStateProvider((
                sessionTag: widget.sessionTag,
                instanceId: id,
              )),
            )
            case final state? when !state.isTerminal)
          state,
    ];
    final busyCodes = {for (final s in underWay) s.gameTypeCode};
    final available = [
      for (final game in SipPlayRegistry.games)
        if (!busyCodes.contains(game.gameType.code)) game.gameType,
    ];
    final selected = available.contains(_selected) ? _selected : null;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final state in underWay) ...[
          _UnderWayRow(
            title: _underWayTitle(l10n, state, history, peerName),
            game: handshakeGameName(l10n, state.gameTypeCode),
            gameTypeCode: state.gameTypeCode,
            onShow: () {
              ref.read(hapticServiceProvider).trigger(HapticType.light);
              widget.onJumpToGame(state.instanceId);
            },
          ),
          const SizedBox(height: AppTheme.spacing12),
        ],
        if (available.isNotEmpty) ...[
          Semantics(
            header: true,
            child: Text(
              l10n.handshakeGameChoose,
              style: context.titleSmallStyle?.copyWith(
                color: context.textPrimary,
              ),
            ),
          ),
          const SizedBox(height: AppTheme.spacing8),
          _GameChoices(
            games: available,
            selected: selected,
            enabled: !_sending,
            onSelected: (game) {
              ref.read(hapticServiceProvider).trigger(HapticType.selection);
              setState(() {
                _selected = game;
                _refused = null;
              });
            },
          ),
          if (selected != null) ...[
            const SizedBox(height: AppTheme.spacing16),
            Text(
              l10n.handshakeGameOfferConfirm(
                peerName,
                handshakeGameName(l10n, selected.code),
              ),
              style: context.titleSmallStyle?.copyWith(
                color: context.textPrimary,
              ),
            ),
            const SizedBox(height: AppTheme.spacing4),
            Text(
              l10n.handshakeGameOfferHint(peerName),
              style: context.bodySmallStyle?.copyWith(
                color: context.textSecondary,
              ),
            ),
            const SizedBox(height: AppTheme.spacing12),
            PrimaryGradientButton(
              label: l10n.handshakeGameSendOffer,
              icon: Icons.send,
              isLoading: _sending,
              onPressed: _sending ? null : () => _send(selected),
            ),
            if (_refused case final refused?) ...[
              const SizedBox(height: AppTheme.spacing8),
              if (refused.reason case final reason?)
                HandshakeNotSentNotice(
                  reason: reason,
                  onRetry: reason == HandshakeNotSentReason.blocked
                      ? null
                      : () => _send(selected),
                )
              else
                Semantics(
                  liveRegion: true,
                  child: Text(
                    l10n.handshakeGameAlreadyInProgress(
                      handshakeGameName(l10n, selected.code),
                    ),
                    style: context.bodySecondaryStyle?.copyWith(
                      color: context.textSecondary,
                    ),
                  ),
                ),
            ],
          ],
        ],
      ],
    );
  }

  String _underWayTitle(
    AppLocalizations l10n,
    SipPlayInstanceState state,
    List<SipDmHistoryEntry> history,
    String peerName,
  ) {
    final game = handshakeGameName(l10n, state.gameTypeCode);
    if (state.status == SipPlayInstanceStatus.active) {
      return l10n.handshakeGameInProgress(game);
    }
    return handshakeGameOfferIsOutbound(history, state.instanceId)
        ? l10n.handshakeGameWaitingForAccept(peerName)
        : l10n.handshakeGameSummaryTheyOffered(peerName, game);
  }

  Future<void> _send(SipPlayGameType game) async {
    if (_sending) return;
    setState(() {
      _sending = true;
      _refused = null;
    });
    ref.read(hapticServiceProvider).trigger(HapticType.medium);
    final result = await ref
        .read(handshakeGameActionsProvider)
        .offer(sessionTag: widget.sessionTag, gameType: game);
    if (!mounted) return;
    if (result.isAccepted) {
      setState(() {
        _sending = false;
        _selected = null;
      });
      widget.onOfferSent();
      return;
    }
    ref.read(hapticServiceProvider).trigger(HapticType.error);
    setState(() {
      _sending = false;
      _refused = result;
    });
  }
}

class _UnderWayRow extends StatelessWidget {
  const _UnderWayRow({
    required this.title,
    required this.game,
    required this.gameTypeCode,
    required this.onShow,
  });

  final String title;
  final String game;
  final int gameTypeCode;
  final VoidCallback onShow;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(AppTheme.spacing12),
      decoration: BoxDecoration(
        color: context.card,
        borderRadius: BorderRadius.circular(AppTheme.radius12),
        border: Border.all(color: context.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          MergeSemantics(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ExcludeSemantics(
                  child: Icon(
                    handshakeGameIcon(gameTypeCode),
                    color: context.accentColor,
                  ),
                ),
                const SizedBox(width: AppTheme.spacing8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: context.titleSmallStyle?.copyWith(
                          color: context.textPrimary,
                        ),
                      ),
                      Text(
                        game,
                        style: context.bodySecondaryStyle?.copyWith(
                          color: context.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: AppTheme.spacing8),
          OutlinedButton(
            onPressed: onShow,
            style: OutlinedButton.styleFrom(
              minimumSize: const Size.fromHeight(kMinInteractiveDimension),
              foregroundColor: context.accentTextColor,
            ),
            child: Text(
              context.l10n.handshakeGameShow,
              // Two games under way give two of these buttons.
              semanticsLabel: context.l10n.handshakeGameShowNamed(game),
            ),
          ),
        ],
      ),
    );
  }
}

/// One grouped card of game rows; exactly one can be selected. Each row
/// is a 48dp button that reports its selected state.
class _GameChoices extends StatelessWidget {
  const _GameChoices({
    required this.games,
    required this.selected,
    required this.enabled,
    required this.onSelected,
  });

  final List<SipPlayGameType> games;
  final SipPlayGameType? selected;
  final bool enabled;
  final ValueChanged<SipPlayGameType> onSelected;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Container(
      decoration: BoxDecoration(
        color: context.card,
        borderRadius: BorderRadius.circular(AppTheme.radius12),
        border: Border.all(color: context.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          for (var i = 0; i < games.length; i += 1) ...[
            if (i > 0) Divider(height: 1, color: context.border),
            _GameChoiceRow(
              game: games[i],
              name: handshakeGameName(l10n, games[i].code),
              about: switch (games[i]) {
                SipPlayGameType.ticTacToe => l10n.handshakeGameTicTacToeAbout,
                SipPlayGameType.connectFour =>
                  l10n.handshakeGameConnectFourAbout,
              },
              selected: games[i] == selected,
              onTap: enabled ? () => onSelected(games[i]) : null,
            ),
          ],
        ],
      ),
    );
  }
}

class _GameChoiceRow extends StatelessWidget {
  const _GameChoiceRow({
    required this.game,
    required this.name,
    required this.about,
    required this.selected,
    required this.onTap,
  });

  final SipPlayGameType game;
  final String name;
  final String about;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: selected,
      inMutuallyExclusiveGroup: true,
      enabled: onTap != null,
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            minHeight: kMinInteractiveDimension,
          ),
          child: Padding(
            padding: const EdgeInsets.all(AppTheme.spacing12),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ExcludeSemantics(
                  child: Icon(
                    handshakeGameIcon(game.code),
                    color: context.accentColor,
                  ),
                ),
                const SizedBox(width: AppTheme.spacing12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        name,
                        style: context.titleSmallStyle?.copyWith(
                          color: context.textPrimary,
                        ),
                      ),
                      Text(
                        about,
                        style: context.bodySecondaryStyle?.copyWith(
                          color: context.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: AppTheme.spacing8),
                // Selection is shown by the filled radio as well as by
                // colour.
                ExcludeSemantics(
                  child: Icon(
                    selected
                        ? Icons.radio_button_checked
                        : Icons.radio_button_unchecked,
                    color: selected
                        ? context.accentColor
                        : context.textSecondary,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
