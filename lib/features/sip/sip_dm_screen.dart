// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

// A Handshake conversation with one person.
//
// The screen owns the conversation state (draft, reply, highlight,
// scroll) and composes the pieces under conversation/: the title, the
// timeline items, the composer and the tool tray. Every send, delete and
// end goes through handshakeConversationActionsProvider; nothing here
// builds a frame.
//
// What the screen shows is limited to what it knows. There is no typing
// indicator, no delivery or encryption state and no expiry chip. A send
// the router refuses before anything leaves the phone reads "Not sent"
// with the draft kept. When the conversation ends or expires the
// messages already on screen stay readable under a closing row, and the
// composer gives way to "Start a new Handshake".

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/l10n/l10n_extension.dart';
import '../../core/safety/lifecycle_mixin.dart';
import '../../core/theme.dart';
import '../../core/utils/reduce_motion.dart';
import '../../core/widgets/app_bar_overflow_menu.dart';
import '../../core/widgets/app_bottom_sheet.dart';
import '../../core/widgets/glass_scaffold.dart';
import '../../core/widgets/jump_to_latest_pill.dart';
import '../../core/widgets/message_date_separator.dart';
import '../../core/widgets/platform_text_scale.dart';
import '../../providers/app_lifecycle_provider.dart';
import '../../providers/peer_safety_providers.dart';
import '../../providers/sip_providers.dart';
import '../../services/haptic_service.dart';
import '../../services/protocol/sip/sip_dm.dart';
import '../../services/protocol/sip/sip_ink_simplifier.dart';
import '../../services/protocol/sip/sip_messages_dm.dart';
import '../../services/protocol/sip/sip_types.dart';
import '../../utils/snackbar.dart';
import 'conversation/handshake_composer.dart';
import 'conversation/handshake_conversation_actions.dart';
import 'conversation/handshake_arrival_transition.dart';
import 'conversation/handshake_conversation_anchor.dart';
import 'conversation/handshake_conversation_empty_state.dart';
import 'conversation/handshake_conversation_header.dart';
import 'conversation/handshake_message_item.dart';
import 'conversation/handshake_message_menu.dart';
import 'conversation/handshake_reply_quote.dart';
import 'conversation/handshake_tool_tray.dart';
import 'play/handshake_game_actions.dart';
import 'providers/handshake_people_providers.dart';
import 'widgets/handshake_block_action.dart';
import 'widgets/handshake_peer_profile_sheet.dart';
import 'widgets/handshake_send_feedback.dart';

/// The Handshake conversation for one session.
class SipDmScreen extends ConsumerStatefulWidget {
  const SipDmScreen({super.key, required this.sessionTag});

  /// Session tag of the conversation.
  final int sessionTag;

  @override
  ConsumerState<SipDmScreen> createState() => _SipDmScreenState();
}

/// Overflow menu actions.
enum _ConversationMenu { mute, deleteConversation, endConversation, block }

class _SipDmScreenState extends ConsumerState<SipDmScreen>
    with LifecycleSafeMixin {
  final TextEditingController _messageController = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  final FocusNode _inputFocusNode = FocusNode();

  /// Sketch strokes, held here so they survive the tool tray closing.
  final List<SipInkRawStroke> _sketchDraft = [];

  SipDmHistoryEntry? _replyingTo;
  bool _toolTrayOpen = false;
  bool _inputHasFocus = false;
  bool _showJumpToLatest = false;

  /// True while a text send is with the router: a second tap does nothing.
  bool _sending = false;

  /// Why the last text send was refused, shown until the next attempt.
  HandshakeNotSentReason? _notSent;

  /// The messages last read from the manager. The manager forgets a
  /// session once it ends or expires; this copy keeps what was on screen
  /// readable for as long as the screen is open.
  List<SipDmHistoryEntry> _history = const [];
  int? _peerNodeId;
  bool _endedHere = false;

  /// History length at the first build. Only messages after it are
  /// announced, so opening the screen does not read out old messages.
  int? _initialLength;

  /// Keeps a scrolled-up reader's message in place (K-C26).
  final HandshakeConversationAnchor _anchor = HandshakeConversationAnchor();

  /// Timeline entries already shown, and those that arrived since the
  /// last build. Only an entry that arrives while the screen is open, and
  /// is built in that frame, animates in; one first built later by
  /// scrolling does not.
  Set<SipDmHistoryEntry>? _shown;
  final Set<SipDmHistoryEntry> _arriving = Set.identity();

  SipDmHistoryEntry? _highlighted;
  Timer? _highlightClearTimer;

  static const double _atBottomThresholdPx = 120;
  static const Duration _scrollDuration = Duration(milliseconds: 200);
  static const Duration _jumpDuration = Duration(milliseconds: 350);
  static const Duration _highlightDuration = Duration(milliseconds: 1800);

  /// Counts this screen as an open Handshake screen, so a newly found
  /// person is not also announced by notification.
  late final HandshakeScreensOpen _screensOpen;

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
    _inputFocusNode.addListener(_onInputFocusChanged);
    // Provider state cannot change while the tree builds or tears down.
    _screensOpen = ref.read(handshakeScreensOpenProvider.notifier);
    Future.microtask(_screensOpen.opened);
  }

  @override
  void dispose() {
    Future.microtask(_screensOpen.closed);
    _scrollController.removeListener(_onScroll);
    _inputFocusNode.removeListener(_onInputFocusChanged);
    _messageController.dispose();
    _scrollController.dispose();
    _inputFocusNode.dispose();
    _highlightClearTimer?.cancel();
    super.dispose();
  }

  void _onInputFocusChanged() {
    final hasFocus = _inputFocusNode.hasFocus;
    if (hasFocus != _inputHasFocus && mounted) {
      setState(() => _inputHasFocus = hasFocus);
    }
  }

  // The list is reversed: offset 0 is the newest message, just above the
  // composer, so "at the bottom" is near the minimum extent.
  void _onScroll() {
    if (!_scrollController.hasClients) return;
    final position = _scrollController.position;
    final fromBottom = position.pixels - position.minScrollExtent;
    _anchor.record(
      pixels: position.pixels,
      atBottom: fromBottom <= position.physics.toleranceFor(position).distance,
    );
    final shouldShow = fromBottom > _atBottomThresholdPx;
    if (shouldShow != _showJumpToLatest && mounted) {
      setState(() => _showJumpToLatest = shouldShow);
    }
    _markVisibleRead();
  }

  /// Moves the read mark up to the newest message from the other person
  /// whose row is on screen. Nothing is marked while the conversation is
  /// covered by a sheet or another screen or the app is in the
  /// background, and a message out of view stays unread. A game move
  /// counts as seen when its game's card is on screen.
  void _markVisibleRead() {
    if (!mounted || _endedHere) return;
    if (!(ModalRoute.isCurrentOf(context) ?? true)) return;
    if (!ref.read(appLifecycleProvider)) return;
    final readUpTo = ref.read(
      handshakeConversationReadMarksProvider,
    )[widget.sessionTag];
    Map<int, SipDmHistoryEntry>? cards;
    for (final entry in _history.reversed) {
      if (readUpTo != null && entry.timestampMs <= readUpTo) return;
      if (entry.direction != SipDmDirection.inbound) continue;
      final play = decodeHandshakePlayEntry(entry);
      final SipDmHistoryEntry? row;
      if (play == null) {
        row = entry;
      } else {
        cards ??= {
          for (final e in handshakeTimelineEntries(_history))
            if (decodeHandshakePlayEntry(e) case final d?)
              d.envelope.instanceId: e,
        };
        row = cards[play.envelope.instanceId];
      }
      if (row != null && _isOnScreen(row)) {
        ref
            .read(handshakeConversationReadMarksProvider.notifier)
            .markRead(widget.sessionTag, entry.timestampMs);
        return;
      }
    }
  }

  /// Whether any part of [row]'s item is inside the conversation list's
  /// viewport.
  bool _isOnScreen(SipDmHistoryEntry row) {
    final rowContext = GlobalObjectKey(row).currentContext;
    if (rowContext == null) return false;
    final box = rowContext.findRenderObject();
    final list = Scrollable.maybeOf(rowContext)?.context.findRenderObject();
    if (box is! RenderBox || !box.hasSize || list is! RenderBox) return false;
    final rowRect = box.localToGlobal(Offset.zero) & box.size;
    final listRect = list.localToGlobal(Offset.zero) & list.size;
    final overlap = rowRect.intersect(listRect);
    return overlap.width > 0 && overlap.height > 0;
  }

  /// Takes the reader to the newest message. Only ever the user's own
  /// action: sending, or tapping the jump to latest pill.
  void _scrollToBottom() {
    if (!_scrollController.hasClients) return;
    _anchor.clear();
    if (shouldReduceMotion(context)) {
      _scrollController.jumpTo(0);
    } else {
      _scrollController.animateTo(
        0,
        duration: _scrollDuration,
        curve: Curves.easeOut,
      );
    }
  }

  void _jumpToLatest() {
    ref.read(hapticServiceProvider).trigger(HapticType.light);
    _scrollToBottom();
    setState(() => _showJumpToLatest = false);
  }

  // ---------------------------------------------------------------------------
  // Sending
  // ---------------------------------------------------------------------------

  String? _wireQuote(SipDmHistoryEntry? entry) =>
      entry == null ? null : handshakeReplyWireQuote(context.l10n, entry);

  int _textBudget(String? wireQuote) {
    if (wireQuote == null) return SipDmConstants.maxDmTextBytes;
    return math.max(
      0,
      SipDmConstants.maxDmTextBytes - handshakeReplyPrefixBytes(wireQuote),
    );
  }

  Future<void> _sendText() async {
    if (_sending) return;
    final submitted = _messageController.text;
    final submittedReply = _replyingTo;
    final text = submitted.trim();
    if (text.isEmpty) return;
    final wireQuote = _wireQuote(submittedReply);
    final message = wireQuote == null
        ? text
        : SipDmManager.formatReplyMessage(
            quotedText: wireQuote,
            replyText: text,
          );
    final actions = ref.read(handshakeConversationActionsProvider);
    final haptics = ref.read(hapticServiceProvider);
    // The field empties on the tap, as in every chat, so whatever is
    // typed while the router has the message is a new draft. The field
    // is never edited later, under a word the keyboard may still be
    // composing. A refusal puts the message back.
    _messageController.clear();
    setState(() {
      _sending = true;
      _notSent = null;
      _replyingTo = null;
    });
    final reason = await actions.sendText(
      sessionTag: widget.sessionTag,
      text: message,
    );
    if (!mounted) return;
    if (reason == null) {
      haptics.trigger(HapticType.light);
      setState(() => _sending = false);
      _scrollToBottom();
    } else {
      haptics.trigger(HapticType.error);
      // The message goes back for Try again, ahead of anything typed
      // since, and so does its reply unless another was chosen.
      final since = _messageController.text;
      final restored = since.isEmpty ? submitted : '$submitted $since';
      _messageController.value = TextEditingValue(
        text: restored,
        selection: TextSelection.collapsed(offset: restored.length),
      );
      setState(() {
        _sending = false;
        _notSent = reason;
        _replyingTo ??= submittedReply;
      });
    }
  }

  // ---------------------------------------------------------------------------
  // Message actions
  // ---------------------------------------------------------------------------

  void _startReply(SipDmHistoryEntry entry) {
    ref.read(hapticServiceProvider).trigger(HapticType.light);
    setState(() => _replyingTo = entry);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _inputFocusNode.requestFocus();
    });
  }

  void _cancelReply() {
    ref.read(hapticServiceProvider).trigger(HapticType.light);
    setState(() => _replyingTo = null);
  }

  Future<void> _showActions(SipDmHistoryEntry entry) async {
    final action = await showHandshakeMessageActions(context, ref, entry);
    if (!mounted || action == null) return;
    switch (action) {
      case HandshakeReactAction(:final emojiIndex):
        await _react(entry, emojiIndex);
      case HandshakeReplyAction():
        _startReply(entry);
      case HandshakeCopyAction():
        _copy(entry);
      case HandshakeDeleteForMeAction():
        await _confirmDeleteForMe(entry);
    }
  }

  Future<void> _react(SipDmHistoryEntry entry, int emojiIndex) async {
    final actions = ref.read(handshakeConversationActionsProvider);
    final l10n = context.l10n;
    final reason = await actions.react(
      sessionTag: widget.sessionTag,
      entry: entry,
      emojiIndex: emojiIndex,
    );
    if (!mounted) return;
    if (reason != null) {
      showErrorSnackBar(context, handshakeNotSentText(l10n, reason));
    }
    setState(() {});
  }

  void _copy(SipDmHistoryEntry entry) {
    Clipboard.setData(
      ClipboardData(text: SipDmManager.extractReplyBody(entry.text)),
    );
    ref.read(hapticServiceProvider).trigger(HapticType.light);
    showInfoSnackBar(context, context.l10n.handshakeMessageCopied);
  }

  Future<void> _confirmDeleteForMe(SipDmHistoryEntry entry) async {
    final l10n = context.l10n;
    final name = _peerName();
    final actions = ref.read(handshakeConversationActionsProvider);
    final confirmed = await AppBottomSheet.showConfirm(
      context: context,
      title: l10n.handshakeDeleteMessageTitle,
      message: l10n.handshakeDeleteMessageBody(name),
      confirmLabel: l10n.handshakeDeleteAction,
      cancelLabel: l10n.sipDmConfirmCancel,
      isDestructive: true,
    );
    if (confirmed != true || !mounted) return;
    actions.deleteMessageForMe(widget.sessionTag, entry);
    setState(() {
      _history = _history.where((e) => !identical(e, entry)).toList();
      if (identical(_replyingTo, entry)) _replyingTo = null;
    });
  }

  void _onReplyQuoteTap(SipDmHistoryEntry reply) {
    final target = findHandshakeReplyTarget(reply, _history);
    if (target != null) _jumpAndHighlight(target);
  }

  /// Shows the card of game [instanceId]: the game the user chose, never
  /// simply the newest one.
  void _jumpToGame(int instanceId) {
    for (final entry in handshakeTimelineEntries(_history)) {
      if (decodeHandshakePlayEntry(entry)?.envelope.instanceId == instanceId) {
        _jumpAndHighlight(entry);
        return;
      }
    }
  }

  /// Scrolls [target] into view and outlines it briefly.
  void _jumpAndHighlight(SipDmHistoryEntry target) {
    ref.read(hapticServiceProvider).trigger(HapticType.light);
    setState(() => _highlighted = target);
    _highlightClearTimer?.cancel();
    _highlightClearTimer = Timer(_highlightDuration, () {
      if (mounted) setState(() => _highlighted = null);
    });
    final still = shouldReduceMotion(context);
    final duration = still ? Duration.zero : _jumpDuration;
    // The reader asked to move, so the old anchor no longer applies; the
    // scroll that follows records a new one.
    _anchor.clear();
    final key = GlobalObjectKey(target);
    final targetContext = key.currentContext;
    if (targetContext != null) {
      Scrollable.ensureVisible(
        targetContext,
        duration: duration,
        alignment: 0.3,
      );
      return;
    }
    // Not built yet: scroll near it by position in the list, then align.
    if (!_scrollController.hasClients) return;
    final timeline = handshakeTimelineEntries(_history);
    final index = timeline.indexOf(target);
    if (index < 0) return;
    // Newest first: the newest message is at offset 0.
    final fromNewest = timeline.length - 1 - index;
    final maxOffset = _scrollController.position.maxScrollExtent;
    final approx = (maxOffset * fromNewest / math.max(timeline.length - 1, 1))
        .clamp(0.0, maxOffset);
    _scrollController.jumpTo(approx);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final later = key.currentContext;
      if (!mounted || later == null || !later.mounted) return;
      Scrollable.ensureVisible(later, duration: duration, alignment: 0.3);
    });
  }

  // ---------------------------------------------------------------------------
  // Tools
  // ---------------------------------------------------------------------------

  List<HandshakeTool> _availableTools(int peerNodeId) {
    final peer = ref.read(sipDiscoveryProvider)?.getPeer(peerNodeId);
    if (peer == null) return const [];
    final blocked = _isBlocked(peerNodeId);
    return [
      if (peer.supportsDmInkV1 && !blocked) HandshakeTool.sketch,
      if (peer.supportsDmPlayV1 && !blocked) HandshakeTool.game,
      if (peer.supportsDmSignalV1 && !blocked) ...[
        HandshakeTool.morse,
        HandshakeTool.tune,
      ],
    ];
  }

  /// Their tools are known only from their own capability frame. A row
  /// filled from a handshake request or a first-frame placeholder holds
  /// only the bits that frame carried, so until the advertised features
  /// arrive the tools are "checking", never "hidden".
  bool _peerFeaturesKnown(int peerNodeId) {
    final peer = ref.read(sipDiscoveryProvider)?.getPeer(peerNodeId);
    if (peer == null || !peer.advertised) return false;
    return (peer.features & SipFeatureBits.sip1) == SipFeatureBits.sip1;
  }

  bool _isBlocked(int peerNodeId) {
    if (ref.read(peerSafetyManagerProvider).value == null) return false;
    return ref.read(peerSafetyManagerProvider.notifier).isBlocked(peerNodeId);
  }

  Future<void> _openTools(int peerNodeId) async {
    if (_toolTrayOpen) return;
    _inputFocusNode.unfocus();
    setState(() => _toolTrayOpen = true);
    try {
      await showHandshakeToolTray(
        context,
        HandshakeToolTrayConfig(
          sessionTag: widget.sessionTag,
          peerNodeId: peerNodeId,
          peerName: _peerName(),
          available: _availableTools(peerNodeId),
          sketchDraft: _sketchDraft,
          onSketchDraftChanged: () {
            if (mounted) setState(() {});
          },
          onSent: _scrollToBottom,
          onJumpToGame: _jumpToGame,
        ),
      );
    } finally {
      if (mounted) setState(() => _toolTrayOpen = false);
    }
  }

  // ---------------------------------------------------------------------------
  // Overflow menu
  // ---------------------------------------------------------------------------

  String _peerName() {
    final peer = _peerNodeId;
    if (peer == null) return context.l10n.handshakeConversationTitleFallback;
    return ref.read(handshakeDisplayNameProvider(peer));
  }

  Widget _buildMenu(BuildContext context, int peerNodeId, bool ended) {
    final l10n = context.l10n;
    ref.watch(peerSafetyManagerProvider);
    final isMuted = ref
        .read(peerSafetyManagerProvider.notifier)
        .isMuted(peerNodeId);
    final destructive = TextStyle(color: context.errorTextColor);
    PopupMenuItem<_ConversationMenu> item(
      _ConversationMenu value,
      IconData icon,
      String label, {
      bool isDestructive = false,
    }) {
      final colour = isDestructive
          ? context.errorTextColor
          : context.textPrimary;
      return PopupMenuItem<_ConversationMenu>(
        value: value,
        child: ListTile(
          leading: Icon(icon, color: colour),
          title: Text(
            label,
            style: isDestructive ? destructive : TextStyle(color: colour),
          ),
          dense: true,
          contentPadding: EdgeInsets.zero,
        ),
      );
    }

    return AppBarOverflowMenu<_ConversationMenu>(
      itemBuilder: (context) => [
        item(
          _ConversationMenu.mute,
          isMuted
              ? Icons.notifications_active_outlined
              : Icons.notifications_off_outlined,
          isMuted ? l10n.handshakeMenuUnmute : l10n.handshakeMenuMute,
        ),
        if (_history.isNotEmpty)
          item(
            _ConversationMenu.deleteConversation,
            Icons.delete_outline,
            l10n.handshakeMenuDeleteConversation,
            isDestructive: true,
          ),
        if (!ended)
          item(
            _ConversationMenu.endConversation,
            Icons.close,
            l10n.handshakeMenuEndConversation,
            isDestructive: true,
          ),
        item(
          _ConversationMenu.block,
          Icons.block,
          l10n.handshakeBlockPerson(_peerName()),
          isDestructive: true,
        ),
      ],
      onSelected: (value) => switch (value) {
        _ConversationMenu.mute => _toggleMute(peerNodeId),
        _ConversationMenu.deleteConversation => _confirmDeleteConversation(),
        _ConversationMenu.endConversation => _confirmEndConversation(),
        _ConversationMenu.block => _block(peerNodeId),
      },
    );
  }

  Future<void> _toggleMute(int peerNodeId) async {
    final manager = ref.read(peerSafetyManagerProvider.notifier);
    final wasMuted = manager.isMuted(peerNodeId);
    final l10n = context.l10n;
    final name = _peerName();
    ref.read(hapticServiceProvider).trigger(HapticType.selection);
    if (wasMuted) {
      await manager.unmute(peerNodeId);
      if (!mounted) return;
      showInfoSnackBar(context, l10n.handshakeUnmutedSnack(name));
    } else {
      await manager.mute(peerNodeId);
      if (!mounted) return;
      showInfoSnackBar(context, l10n.handshakeMutedSnack(name));
    }
  }

  Future<void> _confirmDeleteConversation() async {
    final l10n = context.l10n;
    final actions = ref.read(handshakeConversationActionsProvider);
    ref.read(hapticServiceProvider).trigger(HapticType.medium);
    final confirmed = await AppBottomSheet.showConfirm(
      context: context,
      title: l10n.handshakeDeleteConversationTitle,
      message: l10n.handshakeDeleteConversationBody(_peerName()),
      confirmLabel: l10n.handshakeDeleteAction,
      cancelLabel: l10n.sipDmConfirmCancel,
      isDestructive: true,
    );
    if (confirmed != true || !mounted) return;
    actions.deleteConversationForMe(widget.sessionTag);
    setState(() {
      _history = const [];
      _replyingTo = null;
    });
  }

  Future<void> _confirmEndConversation() async {
    final l10n = context.l10n;
    final actions = ref.read(handshakeConversationActionsProvider);
    ref.read(hapticServiceProvider).trigger(HapticType.medium);
    final confirmed = await AppBottomSheet.showConfirm(
      context: context,
      title: l10n.handshakeEndConversationTitle,
      message: l10n.handshakeEndConversationBody(_peerName()),
      confirmLabel: l10n.handshakeEndConversationAction,
      cancelLabel: l10n.sipDmConfirmCancel,
      isDestructive: true,
    );
    if (confirmed != true || !mounted) return;
    _inputFocusNode.unfocus();
    actions.endConversation(widget.sessionTag);
    setState(() => _endedHere = true);
  }

  // One Block for every Handshake surface: the same confirm, the same
  // words and the same controller path, which sends nothing.
  Future<void> _block(int peerNodeId) async {
    final navigator = Navigator.of(context);
    final blocked = await confirmHandshakeBlock(context, ref, peerNodeId);
    if (!blocked || !mounted) return;
    navigator.pop();
  }

  void _startNewHandshake() {
    ref.read(hapticServiceProvider).trigger(HapticType.light);
    final peer = _peerNodeId;
    if (peer == null) {
      safeNavigatorPop();
      return;
    }
    HandshakePeerProfileSheet.show(context, peer);
  }

  // ---------------------------------------------------------------------------
  // Build
  // ---------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final dm = ref.watch(sipDmManagerProvider);
    ref.watch(sipDmEpochProvider);
    // Feature bits can arrive after the conversation opens; the tools
    // follow them.
    ref.watch(sipPeerCacheEpochProvider);

    // Read the history before the session: looking up a closed session
    // makes the manager forget it.
    final liveHistory = dm?.getHistory(widget.sessionTag);
    final closed = dm?.isSessionClosed(widget.sessionTag) ?? false;
    final session = closed ? null : dm?.getSession(widget.sessionTag);
    if (liveHistory != null) _history = liveHistory;
    if (session != null) _peerNodeId = session.peerNodeId;
    final ended =
        _endedHere ||
        session == null ||
        session.status != SipDmSessionStatus.active;
    final peerNodeId = _peerNodeId;
    final history = _history;
    // What the list lays out: a game's later entries update its card in
    // place and add no row, so only a new row can move the reader.
    final timeline = handshakeTimelineEntries(history);

    // A new message from the other person needs no scroll: the reversed
    // list lays it out at the composer when the reader is at the newest
    // message, and the anchor keeps a scrolled-up reader where they are.
    _initialLength ??= timeline.length;
    _noteArrivals(timeline);
    // Rebuilt when the screen is covered or uncovered and when the app
    // comes back to the foreground, so the read mark follows.
    final readable =
        (ModalRoute.of(context)?.isCurrent ?? true) &&
        ref.watch(appLifecycleProvider);
    if (history.isNotEmpty && !ended && readable) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _markVisibleRead());
    }

    final peerName = peerNodeId == null
        ? l10n.handshakeConversationTitleFallback
        : ref.watch(handshakeDisplayNameProvider(peerNodeId));

    return FullSystemTextScale(
      child: GestureDetector(
        onTap: () => FocusScope.of(context).unfocus(),
        child: GlassScaffold.body(
          title: peerNodeId == null ? peerName : null,
          titleWidget: peerNodeId == null
              ? null
              : HandshakeConversationTitle(peerNodeId: peerNodeId),
          hasScrollBody: true,
          // The composer follows the keyboard itself.
          resizeToAvoidBottomInset: false,
          actions: [
            if (peerNodeId != null) _buildMenu(context, peerNodeId, ended),
          ],
          bottomNavigationBar: ended
              ? HandshakeConversationEndedBar(onStartNew: _startNewHandshake)
              : _buildComposer(context, peerNodeId, peerName),
          body: Stack(
            children: [
              if (timeline.isEmpty && !ended)
                HandshakeConversationEmptyState(peerName: peerName)
              else
                _buildTimeline(context, timeline, peerName, ended),
              Positioned(
                left: 0,
                right: 0,
                bottom: AppTheme.spacing12,
                child: JumpToLatestPill(
                  visible: _showJumpToLatest,
                  onTap: _jumpToLatest,
                  label: l10n.sipDmJumpToLatest,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _noteArrivals(List<SipDmHistoryEntry> timeline) {
    final shown = _shown;
    if (shown == null) {
      _shown = Set.identity()..addAll(timeline);
      return;
    }
    var arrived = false;
    for (final entry in timeline) {
      if (shown.add(entry)) {
        _arriving.add(entry);
        arrived = true;
      }
    }
    if (!arrived) return;
    WidgetsBinding.instance.addPostFrameCallback((_) => _arriving.clear());
  }

  Widget _buildTimeline(
    BuildContext context,
    List<SipDmHistoryEntry> history,
    String peerName,
    bool ended,
  ) {
    final peerNodeId = _peerNodeId ?? 0;
    final callbacks = HandshakeMessageCallbacks(
      onReply: _startReply,
      onShowActions: _showActions,
      onCopy: _copy,
      onDeleteForMe: _confirmDeleteForMe,
      onReplyQuoteTap: _onReplyQuoteTap,
    );
    var newestInbound = -1;
    for (var i = history.length - 1; i >= 0; i--) {
      if (history[i].direction == SipDmDirection.inbound) {
        newestInbound = i;
        break;
      }
    }
    final initial = _initialLength ?? history.length;
    final endedRows = ended ? 1 : 0;
    // Newest first: list index 0 is the ended row when there is one,
    // then the newest message, so offset 0 sits at the composer.
    final indexOfEntry = Map<SipDmHistoryEntry, int>.identity();
    for (var i = 0; i < history.length; i++) {
      indexOfEntry[history[i]] = i;
    }
    int listIndexOf(int historyIndex) =>
        endedRows + history.length - 1 - historyIndex;
    _anchor.entryAt = (listIndex) {
      final historyIndex = endedRows + history.length - 1 - listIndex;
      if (historyIndex < 0 || historyIndex >= history.length) return null;
      return history[historyIndex];
    };
    return CustomScrollView(
      controller: _scrollController,
      reverse: true,
      physics: HandshakeAnchoredScrollPhysics(anchor: _anchor),
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.all(AppTheme.spacing16),
          sliver: SliverList(
            key: _anchor.sliverKey,
            delegate: SliverChildBuilderDelegate(
              childCount: history.length + endedRows,
              // Entries keep their element (and any replay or board
              // state) when a new message shifts every index.
              findChildIndexCallback: (key) {
                if (key is! ObjectKey) return null;
                final historyIndex = indexOfEntry[key.value];
                return historyIndex == null ? null : listIndexOf(historyIndex);
              },
              (context, listIndex) {
                if (listIndex < endedRows) {
                  return HandshakeConversationEndedRow(
                    endedByYou: _endedHere,
                    historyGone: history.isEmpty,
                  );
                }
                final index = endedRows + history.length - 1 - listIndex;
                final entry = history[index];
                final current = DateTime.fromMillisecondsSinceEpoch(
                  entry.timestampMs,
                );
                final previous = index == 0
                    ? null
                    : DateTime.fromMillisecondsSinceEpoch(
                        history[index - 1].timestampMs,
                      );
                final item = HandshakeMessageItem(
                  key: GlobalObjectKey(entry),
                  entry: entry,
                  sessionTag: widget.sessionTag,
                  peerNodeId: peerNodeId,
                  peerName: peerName,
                  callbacks: callbacks,
                  interactive: !_inputHasFocus && !ended,
                  announce: index == newestInbound && index >= initial,
                  isHighlighted: identical(entry, _highlighted),
                );
                // The entry's key is on the outermost widget, with the
                // date separator inside it, so the separator never
                // changes which element an entry is.
                return KeyedSubtree(
                  key: ObjectKey(entry),
                  child: HandshakeArrivalTransition(
                    animate: _arriving.contains(entry),
                    outbound: entry.direction == SipDmDirection.outbound,
                    child: showsMessageDateSeparator(previous, current)
                        ? Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              MessageDateSeparator(timestamp: current),
                              item,
                            ],
                          )
                        : item,
                  ),
                );
              },
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildComposer(
    BuildContext context,
    int? peerNodeId,
    String peerName,
  ) {
    final l10n = context.l10n;
    final reply = _replyingTo;
    final wireQuote = _wireQuote(reply);
    final HandshakeToolsState toolsState;
    if (peerNodeId == null) {
      toolsState = HandshakeToolsState.hidden;
    } else if (_availableTools(peerNodeId).isNotEmpty) {
      toolsState = HandshakeToolsState.ready;
    } else if (!_peerFeaturesKnown(peerNodeId)) {
      toolsState = HandshakeToolsState.checking;
    } else {
      toolsState = HandshakeToolsState.hidden;
    }
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    return AnimatedPadding(
      duration: shouldReduceMotion(context)
          ? Duration.zero
          : const Duration(milliseconds: 100),
      padding: EdgeInsets.only(bottom: keyboard),
      child: ColoredBox(
        color: context.card,
        child: SafeArea(
          top: false,
          bottom: keyboard == 0,
          child: HandshakeComposer(
            controller: _messageController,
            focusNode: _inputFocusNode,
            maxBytes: _textBudget(wireQuote),
            onSend: _sending ? null : _sendText,
            toolsState: toolsState,
            onOpenTools: () {
              if (peerNodeId != null) _openTools(peerNodeId);
            },
            reply: reply == null || wireQuote == null
                ? null
                : HandshakeReplyDraft(
                    heading: reply.direction == SipDmDirection.outbound
                        ? l10n.handshakeReplyingToYou
                        : l10n.handshakeReplyingTo(peerName),
                    quote: handshakeReplyQuoteDisplay(l10n, wireQuote),
                  ),
            onCancelReply: _cancelReply,
            notSent: _notSent,
            onRetry: _sendText,
          ),
        ),
      ),
    );
  }
}
