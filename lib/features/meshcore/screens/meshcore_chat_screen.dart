// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)
import '../../../core/l10n/l10n_extension.dart';
import '../../../utils/text_sanitizer.dart';

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/constants.dart';
import '../../../core/logging.dart';
import '../../../core/safety/lifecycle_mixin.dart';
import '../../../core/meshcore_constants.dart';
import '../../../core/routing/conversation_routes.dart';
import '../../../core/theme.dart';
import '../../../core/widgets/animated_empty_state.dart';
import '../../../core/widgets/app_bottom_sheet.dart';
import '../../../core/widgets/auto_scroll_text.dart';
import '../../../core/widgets/chat_bubble_text.dart';
import '../../../core/widgets/chat_composer.dart';
import '../../../core/widgets/glass_scaffold.dart';
import '../../../core/widgets/info_table.dart';
import '../../../core/widgets/jump_to_latest_pill.dart';
import '../../../core/widgets/linkified_text.dart';
import '../../../core/widgets/node_avatar.dart';
import '../../../core/widgets/section_header.dart';
import '../../../core/widgets/status_banner.dart';
import '../../../models/meshcore_contact.dart';
import '../../../models/meshcore_channel.dart';
import '../contact_l10n.dart';
import '../../../providers/app_providers.dart';
import '../../../providers/meshcore_providers.dart';
import '../../../providers/meshcore_message_providers.dart';
import '../../../services/meshcore/meshcore_send_rate_limiter.dart';
import '../../../services/meshcore/routing/meshcore_auto_route_orchestrator.dart';
import '../../../services/meshcore/protocol/meshcore_chat_meta_envelope.dart';
import '../../../services/meshcore/protocol/meshcore_frame.dart';
import '../../../services/meshcore/protocol/meshcore_text_frame_builders.dart';
import '../../../services/protocol/text_message_payload_budget.dart';
import '../../../services/meshcore/storage/meshcore_message_store.dart';
import '../parsers/meshcore_message_frame_parser.dart';
import '../../../providers/meshcore_chat_text_scale_provider.dart';
import '../../../services/meshcore/storage/meshcore_chat_text_scale_store.dart';
import '../../../services/meshcore/storage/meshcore_contact_store.dart';
import '../../../utils/snackbar.dart';
import '../meshcore_messages_pane.dart';
import '../providers/meshcore_room_access_provider.dart';
import '../widgets/meshcore_chat_unread_divider.dart';
import '../widgets/meshcore_message_path_sheet.dart';
import 'meshcore_room_login_dialog.dart';
import '../widgets/meshcore_sigil_avatar.dart';

/// Types of MeshCore chat conversations.
enum MeshCoreChatType { contact, channel }

/// Firmware ack code the app waits for after sending a text message,
/// keyed by chat type. Channels are flooded with no per-recipient
/// confirmation and the firmware returns RESP_CODE_OK (0x00) with an
/// empty payload. Contact messages return RESP_CODE_SENT (0x06) with
/// a 9-byte payload (expected_ack_hash + est_time_to_send); the routed
/// delivery ack arrives separately as PUSH_CODE_SEND_CONFIRMED (0x82).
///
/// Visible for testing so the wire-level mapping is regression-pinned
/// independently of the widget tree.
@visibleForTesting
int meshCoreExpectedSendResponseCode(MeshCoreChatType chatType) {
  switch (chatType) {
    case MeshCoreChatType.contact:
      return MeshCoreResponses.sent;
    case MeshCoreChatType.channel:
      return MeshCoreResponses.ok;
  }
}

/// MeshCore Chat Screen - for messaging contacts or channels.
class MeshCoreChatScreen extends ConsumerStatefulWidget {
  final MeshCoreChatType chatType;
  final MeshCoreContact? contact;
  final MeshCoreChannel? channel;
  @visibleForTesting
  final List<MeshCoreMessage> initialMessages;

  /// True when shown in the pane beside the conversation lists rather than
  /// as its own route: no back button, and the draft is handed on when two
  /// panes become one.
  final bool inPane;

  /// State from the pane chat this full-screen chat replaces.
  final MeshCoreChatHandoff? handoff;

  const MeshCoreChatScreen.contact({
    super.key,
    required MeshCoreContact this.contact,
    this.inPane = false,
    this.handoff,
    @visibleForTesting this.initialMessages = const [],
  }) : chatType = MeshCoreChatType.contact,
       channel = null;

  const MeshCoreChatScreen.channel({
    super.key,
    required MeshCoreChannel this.channel,
    this.inPane = false,
    this.handoff,
    @visibleForTesting this.initialMessages = const [],
  }) : chatType = MeshCoreChatType.channel,
       contact = null;

  /// The conversation's route tag, the same one its full-screen route
  /// carries.
  String get routeTag => chatType == MeshCoreChatType.contact
      ? meshCoreContactRouteName(contact!.publicKeyHex)
      : meshCoreChannelRouteName(channel!.index);

  @override
  ConsumerState<MeshCoreChatScreen> createState() => _MeshCoreChatScreenState();
}

class _MeshCoreChatScreenState extends ConsumerState<MeshCoreChatScreen>
    with LifecycleSafeMixin<MeshCoreChatScreen> {
  void _dismissKeyboard() {
    HapticFeedback.selectionClick();
    FocusScope.of(context).unfocus();
  }

  final TextEditingController _messageController = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  final FocusNode _focusNode = FocusNode();
  bool _isSending = false;
  StreamSubscription<MeshCoreFrame>? _frameSubscription;
  final MeshCoreMessageStore _messageStore = MeshCoreMessageStore();
  final MeshCoreContactStore _contactStore = MeshCoreContactStore();

  /// D30: jump-to-latest pill visibility. True when the user has
  /// scrolled the message list up far enough that they're no longer
  /// reading the bottom (most-recent) entry. Mirrors the SIP DM screen.
  bool _showJumpToLatest = false;

  /// Distance in pixels from the bottom within which we still consider
  /// the user "at the latest". Mirrors the SIP DM threshold so the
  /// affordance feels consistent across chat surfaces.
  static const double _atBottomThresholdPx = 120;

  /// D43-A3: distance from the top within which a scroll event arms
  /// the next `loadOlder` page. Twice the bottom threshold so the
  /// load completes before the user reaches the literal top of the
  /// list.
  static const double _atTopThresholdPx = 240;

  /// D43-A3: pre-prepend `maxScrollExtent` captured before each
  /// `loadOlder`. After the rebuild, the post-frame callback uses
  /// `newExtent - capturedExtent` to translate the scroll offset by
  /// the prepended content height - the user stays parked on the
  /// same message instead of being teleported.
  double? _oldMaxExtentBeforeLoadOlder;

  /// D33: source message the user is currently composing a reply to.
  /// Null when the composer is not in reply mode. Set by the long-press
  /// Reply action, cleared by Cancel reply, by a successful send, or
  /// when the source message disappears (e.g. local-delete).
  MeshCoreMessage? _replyingTo;

  /// D-Q1: unread count snapshot captured at chat-open time before
  /// `clearUnreadCount` runs. Stays static for the screen's lifetime
  /// so the "New messages" divider doesn't migrate as more inbound
  /// messages arrive during the session. Clamped at 0 when there's
  /// nothing to mark.
  int _initialUnreadCount = 0;

  String get _conversationId {
    if (widget.chatType == MeshCoreChatType.contact) {
      return widget.contact!.publicKeyHex;
    } else {
      return 'channel_${widget.channel!.index}';
    }
  }

  /// D43-A3: family key for the chat-history provider. Sealed so the
  /// notifier picks the right store partition without parsing a
  /// `channel_<n>` string.
  MeshCoreChatHistoryKey get _historyKey {
    if (widget.chatType == MeshCoreChatType.contact) {
      return MeshCoreChatContactKey(widget.contact!.publicKeyHex);
    } else {
      return MeshCoreChatChannelKey(widget.channel!.index);
    }
  }

  MeshCoreChatHistoryNotifier get _historyNotifier =>
      ref.read(meshCoreChatHistoryProvider(_historyKey).notifier);

  MeshCoreChatHistoryState get _historyState =>
      ref.read(meshCoreChatHistoryProvider(_historyKey));

  String get _title {
    if (widget.chatType == MeshCoreChatType.contact) {
      // D23: prefer the contact's `displayName` getter, which falls
      // through to the redacted pubkey fingerprint
      // (`<79426d8d…0831782b>`) when the firmware entry has an empty
      // name. Only the rare empty-name + empty-pubkey case lands on
      // the localized "Unknown" placeholder.
      final display = widget.contact!.displayName;
      return display.isNotEmpty
          ? display
          : context.l10n.meshcoreContactUnknownName;
    } else {
      return widget.channel!.displayName;
    }
  }

  Color get _accentColor {
    if (widget.chatType == MeshCoreChatType.contact) {
      return AccentColors.cyan;
    } else {
      return AccentColors.purple;
    }
  }

  @override
  void initState() {
    super.initState();
    AppLogging.meshcore(
      'event=screen.opened name=chat '
      'type=${widget.chatType == MeshCoreChatType.contact ? "contact" : "channel"}',
    );
    _scrollController.addListener(_onScroll);
    if (widget.initialMessages.isNotEmpty) {
      // D43-A3: test-injected path. Pipe each seed through the
      // chat-history provider as if it had arrived from the wire or
      // been queued by the composer - keeps the rendered list the
      // single source of truth without faking a store partition.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        for (final m in widget.initialMessages) {
          if (m.isOutgoing) {
            _historyNotifier.appendOutbound(m);
          } else {
            _historyNotifier.appendInbound(m);
          }
        }
      });
    } else {
      _loadMessages();
    }
    _subscribeToIncomingMessages();
    _restoreHandoff();
    final room = _room;
    if (room != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        ref
            .read(meshCoreRoomAccessProvider.notifier)
            .joinWithRememberedPassword(room);
      });
    }
  }

  /// The room server this chat is with, or null for any other chat.
  MeshCoreContact? get _room {
    final contact = widget.contact;
    return contact != null && contact.isRoom ? contact : null;
  }

  void _openRoomLogin() {
    final room = _room;
    if (room == null) return;
    HapticFeedback.selectionClick();
    showMeshCoreRoomLoginDialog(context, contact: room);
  }

  void _restoreHandoff() {
    final handoff = widget.handoff;
    if (handoff == null) return;
    _messageController.value = handoff.draft;
    final replyId = handoff.replyToMessageId;
    if (replyId != null) {
      _replyingTo = _historyState.messages
          .where((m) => m.id == replyId)
          .firstOrNull;
    }
    if (handoff.composerFocused) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _focusNode.requestFocus();
      });
    }
  }

  @override
  void deactivate() {
    // A pane chat leaving the tree hands its state to a successor, which
    // the messages workspace opens full screen when two panes become one.
    // Focus is read here, before the focus tree is torn down.
    if (widget.inPane) {
      ref
          .read(meshCoreChatHandoffSlotProvider)
          .put(
            widget.routeTag,
            MeshCoreChatHandoff(
              draft: _messageController.value,
              replyToMessageId: _replyingTo?.id,
              composerFocused: _focusNode.hasFocus,
            ),
          );
    }
    super.deactivate();
  }

  @override
  void dispose() {
    _frameSubscription?.cancel();
    _scrollController.removeListener(_onScroll);
    _messageController.dispose();
    _scrollController.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  /// D30: toggle [_showJumpToLatest] based on scroll position relative
  /// to the bottom of the message list.
  ///
  /// D43-A3: also arms the next `loadOlder` page when the user
  /// approaches the top of the loaded window. The notifier owns the
  /// rate-limit guards (`isLoadingOlder` + `hasMore`); this listener
  /// only fires when the screen is mounted and the cursor is close
  /// enough to need more rows.
  void _onScroll() {
    if (!_scrollController.hasClients) return;
    final position = _scrollController.position;
    final distanceFromBottom = position.maxScrollExtent - position.pixels;
    final shouldShow = distanceFromBottom > _atBottomThresholdPx;
    if (shouldShow != _showJumpToLatest && mounted) {
      setState(() => _showJumpToLatest = shouldShow);
    }

    if (position.pixels <= _atTopThresholdPx) {
      final state = _historyState;
      if (state.hasMore && !state.isLoadingOlder && !state.isInitialLoading) {
        _triggerLoadOlder();
      }
    }
  }

  /// D43-A3: kick off the next older page and preserve the visual
  /// scroll anchor across the prepend. Captures `maxScrollExtent`
  /// before the load and, after the rebuild, translates the scroll
  /// offset by the delta in extent so the user stays parked on the
  /// same message rather than being teleported.
  Future<void> _triggerLoadOlder() async {
    _oldMaxExtentBeforeLoadOlder = _scrollController.hasClients
        ? _scrollController.position.maxScrollExtent
        : null;
    await _historyNotifier.loadOlder();
    if (!mounted) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final captured = _oldMaxExtentBeforeLoadOlder;
      _oldMaxExtentBeforeLoadOlder = null;
      if (captured == null || !_scrollController.hasClients) return;
      final newExtent = _scrollController.position.maxScrollExtent;
      final delta = newExtent - captured;
      if (delta > 0) {
        _scrollController.jumpTo(_scrollController.offset + delta);
      }
    });
  }

  /// D30: tap handler for the jump-to-latest pill.
  void _jumpToLatest() {
    HapticFeedback.lightImpact();
    _scrollToBottom();
    if (mounted) {
      setState(() => _showJumpToLatest = false);
    }
  }

  Future<void> _loadMessages() async {
    // D43-A3: delegate window load to the chat-history provider. The
    // provider owns paging state (initial/loadOlder/hasMore); this
    // method's remaining job is the on-open side-effects: mark-as-read
    // for D38 unread tracking, and the post-load scroll-to-bottom.
    try {
      await _messageStore.init();
      await _contactStore.init();
      // D-Q1: snapshot the unread count BEFORE clearing it so the
      // "New messages" divider can anchor at the boundary the user
      // had when they opened the chat. Contact and channel paths
      // both feed into the same `_initialUnreadCount` integer.
      final unreadSnapshot = await _readUnreadCountForBoundary();
      await _historyNotifier.loadInitial();
      if (!mounted) return;
      // Clear unread count when opening chat. D19.D extends this
      // to channels too: pre-D19 only the contact path called
      // markAsRead, so a channel with unread messages stayed
      // unread forever on the Channels list tile until contact
      // mode also opened. Both paths now mark-read on chat open.
      if (widget.chatType == MeshCoreChatType.contact) {
        await _contactStore.clearUnreadCount(_conversationId);
      }
      if (!mounted) return;
      ref
          .read(meshCoreConversationsProvider.notifier)
          .markAsRead(_conversationId);
      setState(() => _initialUnreadCount = unreadSnapshot);
      WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToBottom());
    } catch (e) {
      AppLogging.storage('MeshCore Chat: Error loading messages: $e');
    }
  }

  /// D-Q1: read the unread count for the current conversation from
  /// the per-type store. Returns 0 on any failure so the divider
  /// silently disappears rather than blocking the chat-open flow.
  Future<int> _readUnreadCountForBoundary() async {
    try {
      if (widget.chatType == MeshCoreChatType.contact) {
        return await _contactStore.getUnreadCount(_conversationId);
      }
      final devicePrefix = ref.read(meshCoreSelfPubKeyPrefixProvider);
      if (devicePrefix.isEmpty) return 0;
      return await _contactStore.getChannelUnreadCount(
        devicePrefix,
        widget.channel!.index,
      );
    } catch (_) {
      return 0;
    }
  }

  void _subscribeToIncomingMessages() {
    // Subscribe to incoming messages from the session
    final session = ref.read(meshCoreSessionProvider);
    if (session != null && session.isActive) {
      _frameSubscription = session.frameStream.listen(_handleIncomingFrame);
    }
  }

  void _handleIncomingFrame(MeshCoreFrame frame) {
    // D17.B note: the unconditional `event=frame.received` tap moved
    // to `MeshCoreSession._onFrameDecoded`. The chat widget no longer
    // emits a duplicate of that event because (a) it would only fire
    // when a chat screen happened to be mounted, masking real bridge
    // failures (see D15), and (b) it produced two log lines per frame.
    // The widget is still the per-handler dispatcher for chat-scoped
    // frames; parse.ok / parse.rejected logs continue to fire here.
    if (widget.chatType == MeshCoreChatType.contact) {
      if (frame.command == MeshCoreResponses.contactMsgRecv ||
          frame.command == MeshCoreResponses.contactMsgRecvV3) {
        _handleIncomingContactMessage(frame);
      }
    } else {
      if (frame.command == MeshCoreResponses.channelMsgRecv ||
          frame.command == MeshCoreResponses.channelMsgRecvV3) {
        _handleIncomingChannelMessage(frame);
      }
    }

    // Push-code visibility for the diag bundle: proves the radio is
    // alive and the transport is delivering pushes. A send confirmation
    // is matched to its message by ack hash in the conversation's
    // history (MeshCoreChatHistoryNotifier.trackDelivery), not here.
    if (frame.command == MeshCorePushCodes.sendConfirmed) {
      AppLogging.meshcore('event=push.observed code=0x82 name=send_confirmed');
    } else if (frame.command == MeshCorePushCodes.msgWaiting) {
      AppLogging.meshcore('event=push.observed code=0x83 name=msg_waiting');
    }
  }

  void _handleIncomingContactMessage(MeshCoreFrame frame) {
    final result = MeshCoreMessageFrameParser.parseContactMessage(frame);
    if (!result.ok) {
      AppLogging.meshcore(
        'event=message.parse.rejected scope=contact '
        'code=0x${frame.command.toRadixString(16).padLeft(2, '0')} '
        'len=${frame.payload.length} '
        'reason=${result.rejectReason}',
        error: true,
      );
      return;
    }
    final parsed = result.value!;
    if (parsed.isCliReply) return;

    AppLogging.meshcore(
      'event=message.parse.ok scope=contact '
      'protocol=${parsed.protocol.name} '
      'pathLen=${parsed.pathLen} '
      'txtType=${parsed.txtType} '
      'snrQ=${parsed.snrQuarter ?? "-"} '
      'size=${parsed.text.length}',
    );

    // Match by 6-byte sender prefix. Firmware never sends the full
    // 32-byte pubkey for inbound contact messages, so an exact-equality
    // check against the contact's full publicKeyHex is structurally
    // wrong and was the pre-D12 bug.
    final isMine = MeshCoreMessageFrameParser.senderPrefixMatches(
      contactPublicKeyHex: widget.contact!.publicKeyHex,
      senderPrefixHex: parsed.senderPrefixHex,
    );
    if (!isMine) return;

    // We have the contact's full pubkey on the widget. Preserve it on
    // the persisted message rather than the truncated 6-byte prefix
    // firmware just gave us, so message metadata is consistent with
    // the contacts list.
    final senderKey = widget.contact!.publicKey;

    // D19.B: deterministic id matches the conversations notifier so
    // when the chat reopens later, `_loadMessages` reads from the
    // store and finds the same id (no duplicate bubble vs the
    // transient in-memory entry we add below). The id derives from
    // the RAW wire text (envelope-bearing) so both paths agree even
    // when the chat-screen's in-memory branch strips the envelope
    // for display below.
    final stableId = meshCoreInboundContactMessageId(
      senderPrefixHex: parsed.senderPrefixHex,
      timestamp: parsed.timestamp,
      text: parsed.text,
    );

    // D33: mirror the provider's envelope-decode + author-prefix MMF
    // stamp on the in-memory bubble. Without this the freshly
    // received bubble has `mmf == null` until the chat closes and
    // reloads from the store, hiding the long-press Reply action on
    // a just-arrived message (live smoke 2026-05-07). The provider
    // path persists with the same fields; we match it 1:1 so a
    // store-reload doesn't change the rendered bubble.
    final decoration = meshCoreInboundContactDecoration(
      text: parsed.text,
      timestamp: parsed.timestamp,
      senderPrefixHex: parsed.senderPrefixHex,
    );

    final message = MeshCoreMessage(
      id: stableId,
      text: decoration.displayText,
      timestamp: parsed.timestamp,
      isOutgoing: false,
      status: MeshCoreMessageDeliveryStatus.delivered,
      senderKey: senderKey,
      pathLength: parsed.pathLen,
      snrQuarter: parsed.snrQuarter,
      mmf: decoration.mmf,
      replyToMmf: decoration.replyToMmf,
    );

    if (mounted) {
      // D19.B: in-memory only. The conversations notifier owns
      // inbound persistence; calling `_persistMessage` here too
      // would risk a double-write race against the off-frame
      // microtask in the notifier. Both paths use the same
      // deterministic id, so the store dedupes regardless, but
      // not writing twice keeps the diag log surface clean.
      _historyNotifier.appendInbound(message);
      // D30: only auto-scroll when the user is parked at the bottom.
      // Honour the jump-to-latest pill - if it's showing, the user is
      // reading earlier history and we must not yank them away.
      if (!_showJumpToLatest) {
        WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToBottom());
      }
    }
    AppLogging.meshcore(
      'event=message.received type=contact size=${parsed.text.length} '
      'sender=${AppLogging.publicKeyFingerprint(senderKey)}',
    );
  }

  void _handleIncomingChannelMessage(MeshCoreFrame frame) {
    final result = MeshCoreMessageFrameParser.parseChannelMessage(frame);
    if (!result.ok) {
      // Log + drop. Reason carried so the diag bundle pins which
      // firmware shape we hit (V3 too short, legacy too short,
      // unknown command code). No exception, no UI surface, this is
      // the routine drop path for frames that aren't for us.
      AppLogging.meshcore(
        'event=message.parse.rejected scope=channel '
        'code=0x${frame.command.toRadixString(16).padLeft(2, '0')} '
        'len=${frame.payload.length} '
        'reason=${result.rejectReason}',
        error: true,
      );
      return;
    }
    final parsed = result.value!;

    AppLogging.meshcore(
      'event=message.parse.ok scope=channel '
      'protocol=${parsed.protocol.name} '
      'channel=${parsed.channelIndex} '
      'pathLen=${parsed.pathLen} '
      'txtType=${parsed.txtType} '
      'snrQ=${parsed.snrQuarter ?? "-"} '
      'size=${parsed.text.length}',
    );

    // Filter to the channel slot the user is currently viewing.
    if (parsed.channelIndex != widget.channel!.index) return;

    // Channel messages never carry sender identity in firmware, so
    // there is no senderKey to populate. The message model field
    // exists but downstream persistence treats empty as "unknown
    // sender" and renders the channel-anonymous bubble.
    //
    // D19.B: deterministic id matches the conversations notifier so
    // the in-memory bubble we add here merges cleanly with the
    // store-persisted entry on next chat reopen. Persistence itself
    // is owned by `MeshCoreConversationsNotifier`; we only update the
    // local UI list here.
    final stableId = meshCoreInboundChannelMessageId(
      channelIndex: parsed.channelIndex,
      timestamp: parsed.timestamp,
      text: parsed.text,
    );

    // D33: mirror the provider's envelope-decode + MMF stamp on the
    // in-memory bubble so the long-press Reply action lights up
    // immediately on freshly received channel messages, before any
    // chat reload. Same rationale as `_handleIncomingContactMessage`.
    final decoration = meshCoreInboundChannelDecoration(
      text: parsed.text,
      timestamp: parsed.timestamp,
      channelIndex: parsed.channelIndex,
    );
    final rxPath = ref
        .read(meshCoreConversationsProvider.notifier)
        .channelPacketPath(parsed);

    final message = MeshCoreMessage(
      id: stableId,
      text: decoration.displayText,
      timestamp: parsed.timestamp,
      isOutgoing: false,
      status: MeshCoreMessageDeliveryStatus.delivered,
      senderKey: null,
      pathLength: parsed.pathLen,
      pathBytes: rxPath?.bytes,
      pathHashSize: rxPath?.hashSize ?? 1,
      snrQuarter: parsed.snrQuarter,
      mmf: decoration.mmf,
      replyToMmf: decoration.replyToMmf,
    );

    if (mounted) {
      _historyNotifier.appendInbound(message);
      // D30: respect the jump-to-latest pill - only auto-scroll when
      // the user is already parked at the bottom.
      if (!_showJumpToLatest) {
        WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToBottom());
      }
    }
    AppLogging.meshcore(
      'event=message.received type=channel slot=${parsed.channelIndex} '
      'size=${parsed.text.length}',
    );
  }

  Future<void> _persistMessage(MeshCoreMessage message) async {
    try {
      // Get sender key - for outgoing messages use self, for incoming use the provided key
      final selfInfo = ref.read(meshCoreSelfInfoProvider).selfInfo;
      final senderKey = message.isOutgoing
          ? (selfInfo?.pubKey ?? Uint8List(32))
          : (message.senderKey ?? Uint8List(32));

      final stored = MeshCoreStoredMessage(
        id: message.id,
        senderKey: senderKey,
        text: message.text,
        timestamp: message.timestamp,
        isOutgoing: message.isOutgoing,
        status: _convertToStoredStatus(message.status),
        pathLength: message.pathLength,
        isChannelMessage: widget.chatType == MeshCoreChatType.channel,
        channelIndex: widget.channel?.index,
        snrQuarter: message.snrQuarter,
        // D33: round-trip MMF + replyToMmf so the on-disk record matches
        // the in-memory bubble. On reload, `_loadMessages` reads these
        // back so the reply quote-preview row renders without re-decoding.
        mmf: message.mmf,
        replyToMmf: message.replyToMmf,
      );

      if (widget.chatType == MeshCoreChatType.contact) {
        await _messageStore.addContactMessage(_conversationId, stored);
      } else {
        await _messageStore.addChannelMessage(widget.channel!.index, stored);
      }
    } catch (e) {
      AppLogging.storage('MeshCore Chat: Error persisting message: $e');
    }
  }

  MeshCoreMessageStatus _convertToStoredStatus(
    MeshCoreMessageDeliveryStatus status,
  ) {
    switch (status) {
      case MeshCoreMessageDeliveryStatus.pending:
        return MeshCoreMessageStatus.pending;
      case MeshCoreMessageDeliveryStatus.sent:
        return MeshCoreMessageStatus.sent;
      case MeshCoreMessageDeliveryStatus.delivered:
        return MeshCoreMessageStatus.delivered;
      case MeshCoreMessageDeliveryStatus.failed:
        return MeshCoreMessageStatus.failed;
    }
  }

  void _scrollToBottom() {
    if (_scrollController.hasClients) {
      _scrollController.animateTo(
        _scrollController.position.maxScrollExtent,
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOut,
      );
    }
  }

  Future<void> _sendMessage() async {
    final text = _messageController.text.trim();
    if (text.isEmpty || _isSending) return;

    // D33: lock in one wire timestamp so the same value lands in BOTH
    // the wire frame's timestamp field AND the outbound MMF. Receivers
    // echo the wire timestamp verbatim, so as long as we use the same
    // integer at both places, the receiver-derived MMF matches our
    // outbound MMF byte-for-byte.
    final now = DateTime.now();
    final timestampS = now.millisecondsSinceEpoch ~/ 1000;
    // D33: nullable when self pubkey isn't yet loaded (rare; chat
    // can't be opened pre-identification). Persisting `mmf=null` is
    // fine - the message just doesn't participate in the reply MMF
    // index until the next send/load cycle stamps it.
    final ownMmf = _outboundMmfFor(timestampS)?.toStableString();

    // D33: snapshot reply state and clear UI state up-front so a quick
    // re-tap on Send doesn't double-send into the same reply.
    final replyTarget = _replyingTo;

    final message = MeshCoreMessage(
      id: now.millisecondsSinceEpoch.toString(),
      text: text,
      timestamp: now,
      isOutgoing: true,
      status: MeshCoreMessageDeliveryStatus.pending,
      mmf: ownMmf,
      replyToMmf: replyTarget?.mmf,
    );

    _historyNotifier.appendOutbound(message);
    setState(() {
      _messageController.clear();
      _replyingTo = null;
    });

    // Persist immediately as pending so a kill-mid-send still surfaces
    // the bubble after relaunch.
    await _persistMessage(message);

    // First send goes straight to the bottom. Retry (which calls
    // `_doSend` directly) skips this so we don't fight the user's
    // scroll position.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _scrollToBottom();
    });

    await _doSend(message, timestampS: timestampS, replyTarget: replyTarget);
  }

  /// D33: compute the outbound MMF for a message stamped at
  /// [timestampS] (Unix-epoch seconds). Channel scope uses the
  /// channel index; contact scope uses the FIRST 6 BYTES of the
  /// **author's** (i.e. self's) public key. Receivers observe the
  /// same prefix verbatim in the wire frame's `senderPrefix` field,
  /// so receiver-derived inbound MMFs (which use that senderPrefix)
  /// match the author's outbound MMF byte-for-byte.
  ///
  /// Pre-fix this used `widget.contact!.publicKey.sublist(0, 6)` -
  /// "the other party's" prefix - which produced asymmetric MMFs
  /// across the conversation: the author's stored MMF used the
  /// receiver's prefix while the receiver's stored MMF (from the
  /// wire's senderPrefix) used the author's prefix. Replies that
  /// embedded the author-side MMF as `target` then failed to
  /// resolve on the receiver side, surfacing the
  /// "Reply to a message you don't have" fallback even when the
  /// target was clearly in the receiver's local store. Field-test
  /// confirmed this on 2026-05-07; spec was internally inconsistent.
  ///
  /// Returns null if self-pubkey isn't available yet (e.g. selfInfo
  /// hasn't loaded). Callers fall through to the legacy mmf=null
  /// path so the message persists without an MMF rather than
  /// crashing.
  MeshCoreMmf? _outboundMmfFor(int timestampS) {
    if (widget.chatType == MeshCoreChatType.contact) {
      final selfPubkey = ref.read(meshCoreSelfInfoProvider).selfInfo?.pubKey;
      if (selfPubkey == null || selfPubkey.length < 6) return null;
      return MeshCoreMmf.contact(
        peerPubkeyPrefix: Uint8List.fromList(selfPubkey.sublist(0, 6)),
        targetTimestampS: timestampS,
      );
    }
    return MeshCoreMmf.channel(
      channelIndex: widget.channel!.index,
      targetTimestampS: timestampS,
    );
  }

  /// D33: build the human-readable fallback summary appended after
  /// `[/mrrp]`. Non-SocialMesh peers see `Sender replied: body`
  /// rendered as plain text since they don't strip the envelope.
  /// The codec self-truncates to [kChatMetaSummaryMaxBytes].
  String _replySummaryFor(String body) {
    final me = context.l10n.meshcoreChatReplyYou;
    return '$me replied: $body';
  }

  /// D33: locate the locally-stored message a given MMF refers to.
  /// Returns null if no message in the visible list matches - the
  /// caller surfaces the "Reply to a message you don't have"
  /// fallback in that case.
  MeshCoreMessage? _findMessageByMmf(String mmf) {
    for (final m in _historyState.messages) {
      if (m.mmf == mmf) return m;
    }
    return null;
  }

  /// D33: enter reply-compose mode. Latches the source message so
  /// the next send threads against it. No-op when the source has no
  /// MMF (the long-press menu hides Reply in that case, but defence
  /// in depth - a stale tap shouldn't half-arm reply state).
  void _startReply(MeshCoreMessage source) {
    if (source.mmf == null) return;
    HapticFeedback.selectionClick();
    setState(() => _replyingTo = source);
    _focusNode.requestFocus();
  }

  /// D33: exit reply-compose mode. Called by the chip's X button,
  /// after a successful send (handled inline), and any flow that
  /// invalidates the source bubble (local-delete, cleared list).
  void _cancelReply() {
    if (_replyingTo == null) return;
    HapticFeedback.selectionClick();
    setState(() => _replyingTo = null);
  }

  /// D30 Part E: long-press action sheet on a message bubble. Offers
  /// Copy (always), Retry (only for failed outbound messages), and
  /// Delete locally (always). Operating on a no-longer-tracked message
  /// is a quiet no-op so a stale long-press doesn't spam errors.
  Future<void> _showMessageActions(MeshCoreMessage message) async {
    HapticFeedback.mediumImpact();

    final canRetry =
        message.isOutgoing &&
        message.status == MeshCoreMessageDeliveryStatus.failed &&
        !_isSending;

    // D33: Reply is offered only when the feature flag is on AND the
    // source message has a derivable MMF. Pre-D33 records (and any
    // outbound message we couldn't pin a stable target on) hide
    // Reply rather than offering it and silently dropping the
    // envelope client-side.
    final canReply =
        AppFeatureFlags.enableMeshCoreReplies && message.mmf != null;
    final pathBytes = message.pathBytes;
    final hasPath =
        !message.isOutgoing && pathBytes != null && pathBytes.isNotEmpty;

    final result = await AppBottomSheet.showActions<String>(
      context: context,
      actions: [
        if (canReply)
          BottomSheetAction<String>(
            icon: Icons.reply_rounded,
            label: context.l10n.meshcoreChatActionReply,
            value: 'reply',
          ),
        BottomSheetAction<String>(
          icon: Icons.content_copy_rounded,
          label: context.l10n.meshcoreChatActionCopy,
          value: 'copy',
        ),
        if (hasPath)
          BottomSheetAction<String>(
            icon: Icons.route_rounded,
            label: context.l10n.meshcoreChatInfoPath,
            value: 'path',
          ),
        if (canRetry)
          BottomSheetAction<String>(
            icon: Icons.refresh_rounded,
            label: context.l10n.meshcoreChatActionRetry,
            value: 'retry',
          ),
        BottomSheetAction<String>(
          icon: Icons.delete_outline_rounded,
          label: context.l10n.meshcoreChatActionDelete,
          value: 'delete',
          isDestructive: true,
        ),
      ],
    );

    if (!mounted) return;
    switch (result) {
      case 'reply':
        _startReply(message);
        break;
      case 'copy':
        await Clipboard.setData(ClipboardData(text: message.text));
        if (mounted) {
          showSuccessSnackBar(context, context.l10n.meshcoreChatMessageCopied);
        }
        break;
      case 'path':
        await showMeshCoreMessagePathSheet(
          context,
          pathBytes: pathBytes!,
          pathHashSize: message.pathHashSize,
        );
        break;
      case 'retry':
        await _retryFailedMessage(message);
        break;
      case 'delete':
        await _deleteMessageLocally(message);
        break;
      default:
        break;
    }
  }

  /// D30 Part E: delete a single message from local storage and the
  /// in-memory list. Emits no wire frame; remote peers retain their
  /// copy. No-op if the message id is unknown to the store.
  Future<void> _deleteMessageLocally(MeshCoreMessage message) async {
    try {
      await _messageStore.init();
      final removed = widget.chatType == MeshCoreChatType.contact
          ? await _messageStore.deleteContactMessage(
              _conversationId,
              message.id,
            )
          : await _messageStore.deleteChannelMessage(
              widget.channel!.index,
              message.id,
            );

      if (mounted) {
        _historyNotifier.deleteLocal(message.id);
      }

      AppLogging.meshcore(
        'event=message.delete.local '
        'type=${widget.chatType == MeshCoreChatType.contact ? "contact" : "channel"} '
        'storeRemoved=$removed',
      );

      if (mounted) {
        showSuccessSnackBar(context, context.l10n.meshcoreChatMessageDeleted);
      }
    } catch (e) {
      AppLogging.meshcore(
        'event=message.delete.failed reason=${e.runtimeType}',
        error: true,
      );
      if (mounted) {
        showErrorSnackBar(
          context,
          context.l10n.meshcoreChatMessageDeleteFailed,
        );
      }
    }
  }

  /// D30: retry a failed outbound message using the existing send path.
  /// Reuses the same message id (no duplicate bubble), flips status
  /// `failed` -> `pending`, and runs the wire send. Inbound messages,
  /// non-failed outbound messages, and any send already in flight
  /// (`_isSending`) are no-ops.
  Future<void> _retryFailedMessage(MeshCoreMessage message) async {
    if (_isSending) return;
    if (!message.isOutgoing) return;
    if (message.status != MeshCoreMessageDeliveryStatus.failed) return;

    // D43-A3: drive status + MMF rewrite through the provider so the
    // rendered list stays the single source of truth. The store
    // persist call is the dual-write path the screen still owns.
    final source = _historyState.messages.firstWhere(
      (m) => m.id == message.id,
      orElse: () => message,
    );
    _historyNotifier.updateMessageStatus(
      source.id,
      MeshCoreMessageDeliveryStatus.pending,
    );
    final pending = source.copyWith(
      status: MeshCoreMessageDeliveryStatus.pending,
    );
    await _persistMessage(pending);

    AppLogging.meshcore(
      'event=message.retry.requested '
      'type=${widget.chatType == MeshCoreChatType.contact ? "contact" : "channel"} '
      'size=${pending.text.length}',
    );

    // D33: retries fire a fresh wire timestamp so the radio doesn't
    // see two distinct frames sharing the same `(senderPrefix, ts)`
    // pair (the firmware's tag-based dedupe table would silently drop
    // the retry as a duplicate). The retry's MMF + replyToMmf are
    // updated in lockstep to keep the local store consistent.
    final retryTs = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final retryMmf = _outboundMmfFor(retryTs)?.toStableString();
    final retryReplyTarget = pending.replyToMmf == null
        ? null
        : _findMessageByMmf(pending.replyToMmf!);
    if (!mounted) return;
    final retryMessage = pending.copyWith(mmf: retryMmf);
    _historyNotifier.replaceMessage(retryMessage);
    await _persistMessage(retryMessage);
    if (!mounted) return;

    await _doSend(
      retryMessage,
      timestampS: retryTs,
      replyTarget: retryReplyTarget,
    );
  }

  /// D30 P0/P1: shared send body used by both the first send and the
  /// retry path. Drives the firmware ack waiter, flips bubble status
  /// on success/failure, and surfaces user-facing errors.
  ///
  /// Caller is responsible for ensuring the message already exists in
  /// the chat-history window (and storage) with `pending` status
  /// before calling.
  ///
  /// D33: [timestampS] is the Unix-epoch-seconds timestamp the wire
  /// frame must carry - caller controls this so the outbound MMF
  /// (already stored on [message]) matches what receivers will derive.
  /// [replyTarget], when non-null, causes the wire body to be encoded
  /// as a chat-meta REPLY envelope; when null the body is sent
  /// verbatim (existing plain-text path).
  Future<void> _doSend(
    MeshCoreMessage message, {
    required int timestampS,
    MeshCoreMessage? replyTarget,
  }) async {
    if (_isSending) return;

    // Capture providers before any await. Status changes go through the
    // conversation's history, which outlives this screen, so the send's
    // outcome is recorded even if the screen closes while it is in flight.
    final coordinator = ref.read(connectionCoordinatorProvider);
    final history = _historyNotifier;
    Future<void> fail() => history.moveOutgoingStatus(
      message.id,
      MeshCoreMessageDeliveryStatus.failed,
    );

    setState(() {
      _isSending = true;
    });

    final chatTypeTag = widget.chatType == MeshCoreChatType.contact
        ? 'contact'
        : 'channel';
    // D21.A: redacted target fingerprint on contact sends so the diag
    // log can attribute later 0x82 acks to a specific peer. Channels
    // are flooded with no per-recipient ack so target attribution does
    // not apply.
    final targetTag = widget.chatType == MeshCoreChatType.contact
        ? ' target='
              '${AppLogging.publicKeyFingerprint(widget.contact!.publicKey)}'
        : '';
    AppLogging.meshcore(
      'event=message.send.attempted type=$chatTypeTag '
      'size=${message.text.length}$targetTag',
    );

    try {
      final adapter = coordinator.meshCoreAdapter;

      if (adapter == null) {
        await fail();
        AppLogging.meshcore(
          'event=message.send.failed type=$chatTypeTag reason=no_adapter',
          error: true,
        );
        if (mounted) {
          showErrorSnackBar(context, context.l10n.meshcoreNotConnectedToDevice);
        }
        return;
      }

      final session = adapter.session;
      if (session == null || !session.isActive) {
        await fail();
        AppLogging.meshcore(
          'event=message.send.failed type=$chatTypeTag reason=session_inactive',
          error: true,
        );
        if (mounted) {
          showErrorSnackBar(context, context.l10n.meshcoreSessionNotActive);
        }
        return;
      }

      // D33: when [replyTarget] is non-null AND has an MMF, encode the
      // wire body as a chat-meta REPLY envelope. The bubble's stored
      // `text` (the user's typed body) and the wire body diverge: the
      // local copy keeps the body verbatim; the wire body adds the
      // [mrrp]…[/mrrp] envelope + human summary so non-SocialMesh
      // peers see a comprehensible "<sender> replied: <body>" line.
      final wireBody = (replyTarget?.mmf != null)
          ? ChatMetaEnvelopeCodec.encodeReply(
              target: MeshCoreMmf.parseString(replyTarget!.mmf!)!,
              body: message.text,
              summary: _replySummaryFor(message.text),
            )
          : message.text;
      final isReplyEnvelope = replyTarget?.mmf != null;
      if (isReplyEnvelope) {
        AppLogging.meshcore(
          'event=chat_meta.reply.send.attempted type=$chatTypeTag '
          'target=${replyTarget!.mmf} body_size=${message.text.length} '
          'wire_size=${utf8.encode(wireBody).length}',
        );
      }

      // Build the send frame. Firmware's synchronous ack code differs
      // between the two send commands (D14 finding: contact path was
      // false-timing-out because the app waited for OK on both):
      //   * CMD_SEND_CHANNEL_TXT_MSG (0x03) -> RESP_CODE_OK (0x00),
      //     0-byte payload. Channels are flooded with no routed ack.
      //   * CMD_SEND_TXT_MSG          (0x02) -> RESP_CODE_SENT (0x06),
      //     9-byte payload (expected_ack_hash + est_time_to_send).
      //     A later PUSH_CODE_SEND_CONFIRMED (0x82) carries the
      //     routed-delivery ack from the peer.
      // [timestampS] is reused for the outbound MMF; receivers echo it.
      final frame = widget.chatType == MeshCoreChatType.contact
          ? meshCoreBuildSendContactTextFrame(
              recipientPubKey: widget.contact!.publicKey,
              text: wireBody,
              timestampS: timestampS,
            )
          : meshCoreBuildSendChannelTextFrame(
              channelIndex: widget.channel!.index,
              text: wireBody,
              timestampS: timestampS,
            );

      // D33: route through `sendTextMessage` so the new
      // `MeshCoreSendRateLimiter` gets to gate the send. The
      // budget accounting and host-side rejection live in the
      // session; the chat surface only needs to discriminate the
      // three terminal outcomes.
      //
      // D34a: pass an explicit `sendKind` so the chat-traffic
      // measurement layer can attribute bytes to the right bucket
      // (the session has no visibility into the reply target after
      // the wire body is encoded).
      final isContact = widget.chatType == MeshCoreChatType.contact;
      final sendKind = isReplyEnvelope
          ? (isContact
                ? MeshCoreSendKind.replyContact
                : MeshCoreSendKind.replyChannel)
          : (isContact
                ? MeshCoreSendKind.plainContact
                : MeshCoreSendKind.plainChannel);

      // D48-A2: contact DMs go through the auto-route orchestrator
      // when the user has opted in. The orchestrator owns the retry
      // loop (per-attempt path rotation + delivery-ack matching);
      // channels keep the single-shot flood-only path because they
      // have no `out_path` to rotate.
      final autoRouteSettings = ref.read(meshCoreAutoRouteSettingsProvider);
      final selfInfo = ref.read(meshCoreSelfInfoProvider).selfInfo;
      final confirmationRouter = ref.read(
        meshCoreSendConfirmationRouterProvider,
      );
      final useAutoRoute =
          isContact &&
          autoRouteSettings.enabled &&
          selfInfo != null &&
          selfInfo.pubKey.isNotEmpty &&
          confirmationRouter != null;

      if (useAutoRoute) {
        final orchestrator = MeshCoreAutoRouteOrchestrator(
          session: session,
          pathHistoryStore: ref.read(meshCorePathHistoryStoreProvider),
          confirmationRouter: confirmationRouter,
          settings: autoRouteSettings,
          devicePubKey: selfInfo.pubKey,
          contact: widget.contact!,
        );
        final outcome = await orchestrator.sendWithAutoRoute(
          text: wireBody,
          timestampSeconds: timestampS,
          sendKind: sendKind,
        );
        if (outcome.delivered) {
          // The orchestrator only reports delivered on the peer's own
          // confirmation of one of this message's attempts.
          await history.moveOutgoingStatus(
            message.id,
            MeshCoreMessageDeliveryStatus.delivered,
          );
          AppLogging.meshcore(
            'event=auto_route.message.delivered '
            'attempts=${outcome.attempts} '
            'trip_ms=${outcome.tripTime?.inMilliseconds}',
          );
          return;
        }
        await fail();
        AppLogging.meshcore(
          'event=auto_route.message.failed '
          'attempts=${outcome.attempts} '
          'reason=${outcome.failureReason?.name}',
          error: true,
        );
        if (mounted) {
          if (outcome.failureReason ==
              MeshCoreAutoRouteFailureReason.rateLimited) {
            showErrorSnackBar(
              context,
              context.l10n.meshcoreChatReplyRateLimited(1),
            );
          } else {
            showErrorSnackBar(
              context,
              context.l10n.meshcoreFailedToSendMessage,
            );
          }
        }
        return;
      }

      final result = await session.sendTextMessage(
        command: frame.command,
        payload: frame.payload,
        expectedResponse: meshCoreExpectedSendResponseCode(widget.chatType),
        timeout: const Duration(seconds: 5),
        sendKind: sendKind,
      );

      if (result.rateLimited) {
        await fail();
        AppLogging.meshcore(
          'event=message.send.rate_limited type=$chatTypeTag '
          'size=${message.text.length} '
          'wait_ms=${result.nextSendIn?.inMilliseconds ?? 0} '
          'reply=${isReplyEnvelope ? 1 : 0}',
          error: true,
        );
        if (mounted) {
          // D33: surface the seconds-remaining hint instead of the
          // generic failure message. Round up so a sub-second wait
          // still reads as "1s" rather than "0s".
          final waitMs = result.nextSendIn?.inMilliseconds ?? 0;
          final waitSeconds = ((waitMs + 999) ~/ 1000).clamp(1, 60);
          showErrorSnackBar(
            context,
            context.l10n.meshcoreChatReplyRateLimited(waitSeconds),
          );
        }
        return;
      }

      if (result.firmwareTimeout) {
        await fail();
        AppLogging.protocol(
          'MeshCore Chat: Send timeout / error for $_title: ${message.text}',
        );
        AppLogging.meshcore(
          'event=message.send.timeout type=$chatTypeTag '
          'size=${message.text.length}',
          error: true,
        );
        if (mounted) {
          showErrorSnackBar(context, context.l10n.meshcoreFailedToSendMessage);
        }
        return;
      }

      await history.moveOutgoingStatus(
        message.id,
        MeshCoreMessageDeliveryStatus.sent,
      );
      // Channel sends are flooded and never confirmed.
      if (isContact) {
        unawaited(
          history.trackDelivery(
            id: message.id,
            sentReply: result.response!.payload,
          ),
        );
      }

      AppLogging.protocol(
        'MeshCore Chat: Sent message to $_title: ${message.text}',
      );
      AppLogging.meshcore(
        'event=message.send.accepted type=$chatTypeTag '
        'size=${message.text.length}',
      );
    } catch (e) {
      AppLogging.protocol('MeshCore Chat: Error sending message: $e');
      AppLogging.meshcore(
        'event=message.send.failed type=$chatTypeTag reason=${e.runtimeType}',
        error: true,
      );
      await fail();
      if (mounted) {
        showErrorSnackBar(context, context.l10n.meshcoreFailedToSendMessage);
      }
    } finally {
      if (mounted) {
        setState(() {
          _isSending = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final linkStatus = ref.watch(linkStatusProvider);
    final isConnected = linkStatus.isConnected;
    final room = _room;
    if (room != null) {
      // A new radio session starts with no room logins.
      ref.listen(meshCoreSessionProvider, (previous, next) {
        if (next == null || identical(previous, next)) return;
        ref
            .read(meshCoreRoomAccessProvider.notifier)
            .joinWithRememberedPassword(room);
      });
    }

    // D43-A3: chat history window. The provider owns paging state
    // (initial / older / hasMore) and the deduped message list. The
    // screen renders from it and routes mutations back through the
    // notifier.
    final history = ref.watch(meshCoreChatHistoryProvider(_historyKey));
    final messages = history.messages;
    final showHistoryEndFooter = !history.hasMore && messages.isNotEmpty;
    // D-Q2: per-app chat text scale. Falls back to the default while
    // the AsyncNotifier loads from SharedPreferences so the chat
    // doesn't flicker through an unsized state on first paint.
    final scaleAsync = ref.watch(meshCoreChatTextScaleProvider);
    final scale = scaleAsync.value ?? kMeshCoreChatTextScaleDefault;

    return GestureDetector(
      onTap: _dismissKeyboard,
      child: GlassScaffold.body(
        hasScrollBody: true,
        // In the pane there is no route to leave; a back button would
        // close the whole Messages tab's route.
        automaticallyImplyLeading: !widget.inPane,
        titleWidget: _buildTitleWidget(),
        actions: [
          IconButton(
            icon: Icon(Icons.info_outline_rounded, color: _accentColor),
            onPressed: _showChatInfo,
          ),
        ],
        body: MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(scale)),
          child: Column(
            children: [
              // Connection status banner
              if (!isConnected)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 8,
                  ),
                  color: AppTheme.errorRed.withValues(alpha: 0.2),
                  child: Row(
                    children: [
                      Icon(
                        Icons.link_off_rounded,
                        size: 16,
                        color: AppTheme.errorRed,
                      ),
                      const SizedBox(width: AppTheme.spacing8),
                      Text(
                        context.l10n.meshcoreDisconnectedMessagesWillQueue,
                        style: TextStyle(
                          color: AppTheme.errorRed,
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ),
                ),

              Expanded(
                child: messages.isEmpty
                    ? _buildEmptyState(isLoading: history.isInitialLoading)
                    : Stack(
                        children: [
                          Builder(
                            builder: (context) {
                              // D-Q1: divider insertion index from the
                              // pure helper; -1 suppresses the divider.
                              final dividerMessageIndex =
                                  chatUnreadDividerInsertIndex(
                                    messageCount: messages.length,
                                    unreadCount: _initialUnreadCount,
                                  );
                              final dividerVisible = dividerMessageIndex >= 0;
                              final itemCount =
                                  messages.length +
                                  (showHistoryEndFooter ? 1 : 0) +
                                  (dividerVisible ? 1 : 0);
                              return ListView.builder(
                                controller: _scrollController,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: AppTheme.spacing16,
                                  vertical: AppTheme.spacing8,
                                ),
                                itemCount: itemCount,
                                itemBuilder: (context, index) {
                                  if (showHistoryEndFooter && index == 0) {
                                    return _buildHistoryEndFooter();
                                  }
                                  final logicalIndex = showHistoryEndFooter
                                      ? index - 1
                                      : index;
                                  if (dividerVisible) {
                                    // The divider sits at the message
                                    // index `dividerMessageIndex`, so
                                    // the logical slot one past it gets
                                    // pushed down by one.
                                    if (logicalIndex == dividerMessageIndex) {
                                      return const MeshCoreChatUnreadDivider();
                                    }
                                    final messageIndex =
                                        logicalIndex > dividerMessageIndex
                                        ? logicalIndex - 1
                                        : logicalIndex;
                                    return _buildMessageBubble(
                                      messages[messageIndex],
                                    );
                                  }
                                  return _buildMessageBubble(
                                    messages[logicalIndex],
                                  );
                                },
                              );
                            },
                          ),
                          Positioned(
                            left: 0,
                            right: 0,
                            bottom: AppTheme.spacing12,
                            child: JumpToLatestPill(
                              visible: _showJumpToLatest,
                              onTap: _jumpToLatest,
                              label: context.l10n.meshcoreChatJumpToLatest,
                            ),
                          ),
                        ],
                      ),
              ),

              _buildMessageInput(),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildTitleWidget() {
    final isChannel = widget.chatType == MeshCoreChatType.channel;
    final subtitle = isChannel
        ? context.l10n.messagingChannelSubtitle
        : context.l10n.messagingDirectMessageSubtitle;

    return Row(
      children: [
        if (isChannel)
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: _accentColor.withValues(alpha: 0.2),
              shape: BoxShape.circle,
            ),
            child: Icon(
              widget.channel!.isPublic ? Icons.tag_rounded : Icons.lock_rounded,
              color: _accentColor,
              size: 18,
            ),
          )
        else if (widget.contact != null &&
            widget.contact!.publicKey.length >= 4)
          MeshCoreSigilAvatar(pubKey: widget.contact!.publicKey, size: 36)
        else
          NodeAvatar(
            text: _initialsFor(_title, fallback: '?'),
            color: _accentColor,
            size: 36,
          ),
        const SizedBox(width: AppTheme.spacing12),
        Flexible(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              AutoScrollText(
                _title,
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                  color: context.textPrimary,
                ),
              ),
              Text(
                subtitle,
                style: TextStyle(fontSize: 12, color: context.textTertiary),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildEmptyState({required bool isLoading}) {
    if (isLoading) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const CircularProgressIndicator(),
            const SizedBox(height: AppTheme.spacing16),
            Text(
              context.l10n.meshcoreLoadingMessages,
              style: TextStyle(color: context.textSecondary),
            ),
          ],
        ),
      );
    }
    final isContact = widget.chatType == MeshCoreChatType.contact;
    return AnimatedEmptyState(
      config: AnimatedEmptyStateConfig(
        icons: isContact
            ? const [
                Icons.chat_bubble_outline_rounded,
                Icons.send_rounded,
                Icons.forum_outlined,
                Icons.markunread_outlined,
                Icons.alternate_email_rounded,
                Icons.bolt_outlined,
              ]
            : const [
                Icons.forum_outlined,
                Icons.tag_rounded,
                Icons.broadcast_on_personal_outlined,
                Icons.cell_tower_rounded,
                Icons.podcasts_rounded,
                Icons.public_rounded,
              ],
        taglines: [
          context.l10n.meshcoreChatEmptyTagline1,
          context.l10n.meshcoreChatEmptyTagline2,
          context.l10n.meshcoreChatEmptyTagline3,
        ],
        titlePrefix: context.l10n.meshcoreChatEmptyTitlePrefix,
        titleKeyword: context.l10n.meshcoreChatEmptyTitleKeyword,
        titleSuffix: context.l10n.meshcoreChatEmptyTitleSuffix,
        accentColor: _accentColor,
      ),
    );
  }

  /// D43-A3: subdued footer rendered above the oldest loaded bubble
  /// when paging exhausts the stored history. Visible only when
  /// `hasMore == false` AND the window is non-empty.
  Widget _buildHistoryEndFooter() {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppTheme.spacing12),
      child: Center(
        child: Text(
          context.l10n.meshcoreChatHistoryEnd,
          style: TextStyle(color: context.textTertiary, fontSize: 12),
        ),
      ),
    );
  }

  Widget _buildMessageBubble(MeshCoreMessage message) {
    final isOutgoing = message.isOutgoing;

    if (isOutgoing) {
      return AnimatedContainer(
        duration: const Duration(milliseconds: 400),
        padding: const EdgeInsets.only(bottom: AppTheme.spacing8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                Flexible(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onLongPress: () => _showMessageActions(message),
                    child: Container(
                      key: ValueKey('meshcore-message-${message.id}'),
                      margin: const EdgeInsets.only(left: 64),
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppTheme.spacing16,
                        vertical: AppTheme.spacing10,
                      ),
                      decoration: BoxDecoration(
                        color: _outgoingBubbleColor(context, message.status),
                        borderRadius: BorderRadius.circular(AppTheme.radius18),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          if (message.replyToMmf != null)
                            _buildReplyQuoteRow(message, onAccent: true),
                          LinkifiedText(
                            text: message.text,
                            // Match inbound bubble size (15pt) so a
                            // back-and-forth thread reads with one
                            // consistent rhythm. The 14/15 split was a
                            // pre-D30 inconsistency the developer
                            // surfaced during the live smoke; fixed
                            // here as part of the MeshCore polish pass.
                            style: chatBubbleBodyStyle(
                              baseFontSize: chatBubbleFontSize(
                                message.text,
                                baseFontSize: 14,
                              ),
                              color: Colors.white,
                            ),
                            linkStyle: const TextStyle(
                              color: Colors.white,
                              decoration: TextDecoration.underline,
                              decorationColor: Colors.white,
                            ),
                          ),
                          const SizedBox(height: AppTheme.spacing2),
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              _buildOutgoingStatusInline(message.status),
                              if (message.status ==
                                  MeshCoreMessageDeliveryStatus.pending)
                                const SizedBox(width: AppTheme.spacing4),
                              Text(
                                _formatTime(message.timestamp),
                                style: TextStyle(
                                  fontSize: 11,
                                  color: Colors.white.withValues(alpha: 0.7),
                                ),
                              ),
                              if (message.status !=
                                  MeshCoreMessageDeliveryStatus.pending) ...[
                                const SizedBox(width: AppTheme.spacing4),
                                _buildStatusIcon(
                                  message.status,
                                  sentByMe: true,
                                ),
                              ],
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      );
    }

    final showSender = widget.chatType == MeshCoreChatType.channel;
    return AnimatedContainer(
      duration: const Duration(milliseconds: 400),
      padding: const EdgeInsets.only(bottom: AppTheme.spacing8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          if (showSender)
            Padding(
              padding: const EdgeInsets.only(right: AppTheme.spacing8),
              child:
                  (message.senderKey != null && message.senderKey!.length >= 4)
                  ? MeshCoreSigilAvatar(pubKey: message.senderKey!, size: 32)
                  : NodeAvatar(
                      text: _initialsFor(_senderLabel(message), fallback: '?'),
                      color: _senderColor(message),
                      size: 32,
                    ),
            ),
          Flexible(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onLongPress: () => _showMessageActions(message),
                  child: Container(
                    key: ValueKey('meshcore-message-${message.id}'),
                    margin: const EdgeInsets.only(right: 64),
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppTheme.spacing16,
                      vertical: AppTheme.spacing10,
                    ),
                    decoration: BoxDecoration(
                      color: context.card,
                      borderRadius: BorderRadius.circular(AppTheme.radius18),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (showSender) ...[
                          Text(
                            _senderLabel(message),
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: _senderColor(message),
                            ),
                          ),
                          const SizedBox(height: AppTheme.spacing2),
                        ],
                        if (message.replyToMmf != null)
                          _buildReplyQuoteRow(message, onAccent: false),
                        LinkifiedText(
                          text: _bodyText(message),
                          // Canonical chat-body size (14pt) shared
                          // with the outbound bubble + Meshtastic +
                          // SIP DM. The 14/15 split was a pre-D30
                          // inconsistency surfaced during live smoke;
                          // unified on 14 across all chat surfaces.
                          style: chatBubbleBodyStyle(
                            baseFontSize: chatBubbleFontSize(
                              _bodyText(message),
                              baseFontSize: 14,
                            ),
                            color: context.textPrimary,
                          ),
                        ),
                        const SizedBox(height: AppTheme.spacing2),
                        Text(
                          _formatTime(message.timestamp),
                          style: TextStyle(
                            fontSize: 11,
                            color: context.textTertiary,
                          ),
                        ),
                        _buildInboundLinkMeta(message),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// D33: inline quote-preview row that renders above the body of any
  /// bubble whose `replyToMmf` is set. Two states:
  ///
  ///   - **Resolved**: the local store has the target message - the row
  ///     shows the target author + a single-line preview of its body
  ///     and tapping it scrolls the list to the target bubble.
  ///   - **Missing**: the target isn't in the local store (out-of-order
  ///     receive, contact-side gap, peer pre-D33). The row falls back
  ///     to a localized "Reply to a message you don't have" line and
  ///     does not attach a tap handler.
  ///
  /// [onAccent] is true when the row is rendered inside the outbound
  /// (accent-coloured) bubble so the inner background contrasts against
  /// white text instead of [context.card].
  Widget _buildReplyQuoteRow(
    MeshCoreMessage message, {
    required bool onAccent,
  }) {
    final targetMmf = message.replyToMmf;
    if (targetMmf == null) return const SizedBox.shrink();

    final target = _findMessageByMmf(targetMmf);
    final accent = onAccent
        ? Colors.white.withValues(alpha: 0.85)
        : _accentColor;
    final bodyColor = onAccent
        ? Colors.white.withValues(alpha: 0.85)
        : context.textSecondary;
    final railColor = onAccent
        ? Colors.white.withValues(alpha: 0.65)
        : _accentColor;
    final fillColor = onAccent
        ? Colors.white.withValues(alpha: 0.15)
        : _accentColor.withValues(alpha: 0.10);

    final isResolved = target != null;
    final headLabel = isResolved
        ? _replyAuthorLabel(target)
        : context.l10n.meshcoreChatReplyMissingTarget;
    final preview = isResolved ? _replyPreviewBody(target) : '';

    final inner = Container(
      decoration: BoxDecoration(
        color: fillColor,
        borderRadius: BorderRadius.circular(AppTheme.radius8),
        border: Border(left: BorderSide(color: railColor, width: 2)),
      ),
      padding: const EdgeInsets.symmetric(
        horizontal: AppTheme.spacing8,
        vertical: AppTheme.spacing4,
      ),
      margin: const EdgeInsets.only(bottom: AppTheme.spacing4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            headLabel,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: accent,
            ),
          ),
          if (preview.isNotEmpty)
            Text(
              preview,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 11, color: bodyColor),
            ),
        ],
      ),
    );

    if (!isResolved) return inner;
    return GestureDetector(
      key: ValueKey('meshcore-reply-quote-${message.id}'),
      behavior: HitTestBehavior.opaque,
      onTap: () => _jumpToMessage(target.id),
      child: inner,
    );
  }

  /// D33: scroll the list so the bubble with [messageId] is visible
  /// near the centre. Used by the reply quote-preview row's tap
  /// handler.
  ///
  /// D43-A3: when the target is older than the loaded window, page
  /// through `loadUntilContains` first so the reply can be reached.
  /// If the target can't be paged in (older than the 500-message
  /// trim wall, or beyond the `loadUntilContains` bound), surface a
  /// quiet info snackbar so the user knows the tap was registered.
  Future<void> _jumpToMessage(String messageId) async {
    HapticFeedback.selectionClick();
    final found = await _historyNotifier.loadUntilContains(messageId);
    if (!mounted) return;
    if (!found) {
      showInfoSnackBar(context, context.l10n.meshcoreChatQuoteJumpUnavailable);
      return;
    }
    final messages = _historyState.messages;
    final index = messages.indexWhere((m) => m.id == messageId);
    if (index < 0) return;
    if (!_scrollController.hasClients) return;
    // Approximate per-bubble height. The list isn't a fixed-extent
    // ListView so we can't compute exactly; estimating 76px per
    // bubble and clamping to the available scroll range keeps the
    // jump close enough that the target enters the viewport.
    const estPerBubble = 76.0;
    final position = _scrollController.position;
    final target = (index * estPerBubble).clamp(
      position.minScrollExtent,
      position.maxScrollExtent,
    );
    _scrollController.animateTo(
      target,
      duration: const Duration(milliseconds: 250),
      curve: Curves.easeOut,
    );
  }

  /// D30 Part C: inline SNR + hop-count metadata for inbound bubbles.
  /// Hidden when the firmware did not surface either field. Outbound
  /// bubbles never call this. SNR is encoded by the firmware in
  /// quarter-dB units (signed int8 / 4 = dB).
  Widget _buildInboundLinkMeta(MeshCoreMessage message) {
    final hasSnr = message.snrQuarter != null;
    final hasPath = message.pathLength != null;
    if (!hasSnr && !hasPath) return const SizedBox.shrink();

    final parts = <String>[];
    if (hasSnr) {
      final snrDb = message.snrQuarter! / 4.0;
      parts.add(
        context.l10n.meshcoreChatInboundMetaSnr(snrDb.toStringAsFixed(1)),
      );
    }
    if (hasPath) {
      // The firmware's path_len byte: 0xFF when the route is unknown (the
      // message came over a direct route), otherwise the relay count in
      // the low six bits, with the bytes per hop in the top two. Zero
      // relays is a direct reception; one relay is a hop, not direct.
      final raw = message.pathLength!;
      if (raw != 0xFF) {
        final relays = meshCoreDecodePathLen(raw);
        parts.add(
          relays == 0
              ? context.l10n.meshcoreChatInboundMetaPathDirect
              : context.l10n.meshcoreChatInboundMetaPathHops(relays),
        );
      }
    }

    return Padding(
      padding: const EdgeInsets.only(top: AppTheme.spacing2),
      child: Text(
        parts.join('  ·  '),
        style: TextStyle(fontSize: 10, color: context.textTertiary),
      ),
    );
  }

  String _formatTime(DateTime time) {
    final hour = time.hour.toString().padLeft(2, '0');
    final minute = time.minute.toString().padLeft(2, '0');
    return '$hour:$minute';
  }

  Color _outgoingBubbleColor(
    BuildContext context,
    MeshCoreMessageDeliveryStatus status,
  ) {
    switch (status) {
      case MeshCoreMessageDeliveryStatus.failed:
        return AppTheme.errorRed.withValues(alpha: 0.8);
      case MeshCoreMessageDeliveryStatus.pending:
        return context.accentColor.withValues(alpha: 0.6);
      case MeshCoreMessageDeliveryStatus.sent:
      case MeshCoreMessageDeliveryStatus.delivered:
        return context.accentColor;
    }
  }

  Widget _buildOutgoingStatusInline(MeshCoreMessageDeliveryStatus status) {
    if (status != MeshCoreMessageDeliveryStatus.pending) {
      return const SizedBox.shrink();
    }

    return const SizedBox(
      width: 12,
      height: 12,
      child: CircularProgressIndicator(strokeWidth: 1.5, color: Colors.white),
    );
  }

  Widget _buildStatusIcon(
    MeshCoreMessageDeliveryStatus status, {
    bool sentByMe = false,
  }) {
    final muted = sentByMe
        ? Colors.white.withValues(alpha: 0.7)
        : context.textTertiary;
    switch (status) {
      case MeshCoreMessageDeliveryStatus.pending:
        return SizedBox(
          width: 12,
          height: 12,
          child: CircularProgressIndicator(strokeWidth: 1.5, color: muted),
        );
      case MeshCoreMessageDeliveryStatus.sent:
        return Icon(Icons.done_rounded, size: 14, color: muted);
      case MeshCoreMessageDeliveryStatus.delivered:
        return Icon(Icons.done_all_rounded, size: 14, color: muted);
      case MeshCoreMessageDeliveryStatus.failed:
        return Icon(
          Icons.error_outline_rounded,
          size: 14,
          color: AppTheme.errorRed,
        );
    }
  }

  // The firmware's text limit for this chat: past it a DM is refused and a
  // channel post is cut short on the air.
  int _textByteLimit() {
    if (widget.chatType == MeshCoreChatType.channel) {
      final name = ref.watch(
        meshCoreSelfInfoProvider.select((s) => s.selfInfo?.nodeName),
      );
      return meshCoreChannelTextByteLimit(name);
    }
    return meshCoreContactTextMaxBytes;
  }

  // Sizes the text as it goes on the air: a reply carries the chat-meta
  // envelope and summary as well as the typed body.
  TextMessagePayloadBudget _measureWireText(String draft, int byteLimit) {
    final body = draft.trim();
    final target = _replyingTo?.mmf == null
        ? null
        : MeshCoreMmf.parseString(_replyingTo!.mmf!);
    int wireBytes;
    if (target == null || body.isEmpty) {
      wireBytes = utf8.encode(body).length;
    } else {
      try {
        wireBytes = utf8
            .encode(
              ChatMetaEnvelopeCodec.encodeReply(
                target: target,
                body: body,
                summary: _replySummaryFor(body),
              ),
            )
            .length;
      } on ArgumentError {
        // The envelope refuses bodies past its own ceiling, which is
        // already over the firmware limit.
        wireBytes = byteLimit + 1;
      }
    }
    return TextMessagePayloadBudget(
      utf8Bytes: wireBytes,
      maxUtf8Bytes: byteLimit,
      encodedDataBytes: wireBytes,
      maxEncodedDataBytes: byteLimit,
      replyId: null,
      isEmoji: false,
    );
  }

  Widget? _buildRoomAccessBanner(MeshCoreRoomAccess? access) {
    final l10n = context.l10n;
    switch (access) {
      case MeshCoreRoomAccess.readWrite:
        return null;
      case MeshCoreRoomAccess.readOnly:
        return StatusBanner.warning(
          key: const ValueKey('meshcore-room-access-read-only'),
          title: l10n.meshcoreRoomReadOnlyAccess,
          icon: Icons.visibility_outlined,
          onTap: _openRoomLogin,
        );
      case MeshCoreRoomAccess.joining:
      case null:
        return StatusBanner.info(
          key: const ValueKey('meshcore-room-access-join'),
          title: l10n.meshcoreRoomLoginSubtitle(_title),
          icon: Icons.lock_outline_rounded,
          isLoading: access == MeshCoreRoomAccess.joining,
          onTap: access == null ? _openRoomLogin : null,
        );
    }
  }

  Widget _buildMessageInput() {
    final byteLimit = _textByteLimit();
    final room = _room;
    final roomAccess = room == null
        ? null
        : ref.watch(
            meshCoreRoomAccessProvider.select((m) => m[room.publicKeyHex]),
          );
    final roomBanner = room == null ? null : _buildRoomAccessBanner(roomAccess);
    return Container(
      padding: const EdgeInsets.all(AppTheme.spacing16),
      decoration: BoxDecoration(
        color: context.card,
        border: Border(
          top: BorderSide(color: context.border.withValues(alpha: 0.3)),
        ),
      ),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (roomBanner != null) ...[
              roomBanner,
              const SizedBox(height: AppTheme.spacing12),
            ],
            if (_replyingTo != null) _buildReplyComposerChip(_replyingTo!),
            ChatComposer(
              controller: _messageController,
              focusNode: _focusNode,
              onSend: _sendMessage,
              hintText: context.l10n.meshcoreTypeMessageHint,
              sendTooltip: context.l10n.meshcoreSendMessage,
              enabled: !_isSending && roomAccess != MeshCoreRoomAccess.readOnly,
              maxLength: byteLimit,
              budgetResolver: (text) => _measureWireText(text, byteLimit),
              budgetLabelBuilder: (context, budget) =>
                  context.l10n.messagingComposerByteCounter(
                    budget.utf8Bytes,
                    budget.maxUtf8Bytes,
                  ),
              leading: GestureDetector(
                onTap: _showChatInfo,
                child: Container(
                  width: 48,
                  height: 48,
                  decoration: BoxDecoration(
                    color: context.background,
                    shape: BoxShape.circle,
                  ),
                  child: Icon(
                    Icons.info_outline_rounded,
                    color: context.textSecondary,
                    size: 20,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// D33: composer banner shown above the input while in reply mode.
  /// Renders `Replying to {name}` + the source body's first line, with
  /// an X to cancel. The widget uses the shared accent rail + tonal
  /// background so the reply context reads at a glance without
  /// stealing focus from the composer.
  Widget _buildReplyComposerChip(MeshCoreMessage source) {
    final nameText = _replyAuthorLabel(source);
    final preview = _replyPreviewBody(source);
    return Padding(
      padding: const EdgeInsets.only(bottom: AppTheme.spacing8),
      child: Container(
        key: const ValueKey('meshcore-reply-composer-chip'),
        decoration: BoxDecoration(
          color: _accentColor.withValues(alpha: 0.10),
          borderRadius: BorderRadius.circular(AppTheme.radius12),
          border: Border(left: BorderSide(color: _accentColor, width: 3)),
        ),
        padding: const EdgeInsets.symmetric(
          horizontal: AppTheme.spacing12,
          vertical: AppTheme.spacing8,
        ),
        child: Row(
          children: [
            Icon(Icons.reply_rounded, size: 16, color: _accentColor),
            const SizedBox(width: AppTheme.spacing8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    context.l10n.meshcoreChatComposerReplyingTo(nameText),
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: _accentColor,
                    ),
                  ),
                  if (preview.isNotEmpty)
                    Text(
                      preview,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        color: context.textSecondary,
                      ),
                    ),
                ],
              ),
            ),
            IconButton(
              key: const ValueKey('meshcore-reply-composer-cancel'),
              icon: const Icon(Icons.close_rounded),
              iconSize: 18,
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
              tooltip: context.l10n.meshcoreChatComposerCancelReply,
              color: context.textSecondary,
              onPressed: _cancelReply,
            ),
          ],
        ),
      ),
    );
  }

  /// D33: rendering label for the author of [source]. Outbound
  /// messages show "You"; inbound channel messages show the sender
  /// name when available, falling back to the bubble's existing
  /// `_senderLabel`; inbound contact messages show the contact's
  /// own display name.
  String _replyAuthorLabel(MeshCoreMessage source) {
    if (source.isOutgoing) return context.l10n.meshcoreChatReplyYou;
    if (widget.chatType == MeshCoreChatType.contact) {
      return _title;
    }
    return _senderLabel(source);
  }

  /// D33: short single-line preview of [source]'s body for the chip
  /// and the bubble quote-row. Strips embedded line breaks and trims
  /// to ~80 chars before the rendering layer ellipsizes further.
  String _replyPreviewBody(MeshCoreMessage source) {
    final flat = _bodyText(source).replaceAll(RegExp(r'\s+'), ' ').trim();
    if (flat.length <= 80) return flat;
    return flat.substring(0, 80);
  }

  // Channel frames carry the sender only as a `<name>: ` prefix in the
  // text, so an inbound channel message with no stored sender name is
  // split here, the same way its notification is.
  ({String sender, String body})? _channelSender(MeshCoreMessage message) {
    if (widget.chatType != MeshCoreChatType.channel || message.isOutgoing) {
      return null;
    }
    if (message.senderName != null && message.senderName!.isNotEmpty) {
      return null;
    }
    return meshCoreChannelSenderFromText(message.text);
  }

  String _bodyText(MeshCoreMessage message) =>
      _channelSender(message)?.body ?? message.text;

  String _senderLabel(MeshCoreMessage message) {
    if (message.senderName != null && message.senderName!.isNotEmpty) {
      return message.senderName!;
    }
    final parsed = _channelSender(message);
    if (parsed != null) return parsed.sender;
    final key = message.senderKey;
    if (key == null || key.isEmpty) {
      return context.l10n.meshcoreUnknown;
    }
    final hex = key
        .take(2)
        .map((b) => b.toRadixString(16).padLeft(2, '0'))
        .join()
        .toUpperCase();
    return '!$hex';
  }

  String _initialsFor(String value, {required String fallback}) {
    final trimmed = value.trim();
    if (trimmed.isEmpty) return fallback;
    return safeTruncate(trimmed, 2).toUpperCase();
  }

  Color _senderColor(MeshCoreMessage message) {
    final key = message.senderKey;
    if (key == null || key.isEmpty) {
      return AccentColors.purple;
    }
    final colors = [
      AccentColors.indigo,
      AccentColors.pink,
      AppTheme.graphBlue,
      AccentColors.orange,
      AppTheme.errorRed,
      AccentColors.emerald,
    ];
    return colors[key.first % colors.length];
  }

  void _showChatInfo() {
    AppBottomSheet.show<void>(
      context: context,
      child: widget.chatType == MeshCoreChatType.contact
          ? _buildContactInfo()
          : _buildChannelInfo(),
    );
  }

  Widget _buildContactInfo() {
    final contact = widget.contact!;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Center(
          child: CircleAvatar(
            radius: 40,
            backgroundColor: _accentColor.withValues(alpha: 0.2),
            child: Text(
              contact.name.isNotEmpty ? contact.name[0].toUpperCase() : '?',
              style: TextStyle(
                color: _accentColor,
                fontSize: 32,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
        ),
        SizedBox(height: AppTheme.spacing16),
        Center(
          child: Text(
            contact.name,
            style: TextStyle(
              color: context.textPrimary,
              fontSize: 20,
              fontWeight: FontWeight.bold,
            ),
          ),
        ),
        SizedBox(height: AppTheme.spacing8),
        Center(
          child: Text(
            contact.localizedTypeLabel(context.l10n),
            style: TextStyle(color: _accentColor, fontSize: 14),
          ),
        ),
        SizedBox(height: AppTheme.spacing16),
        SectionTitle(title: context.l10n.meshcoreDeviceInfo),
        InfoTable(
          rows: [
            InfoTableRow(
              label: context.l10n.meshcorePublicKeySettingsLabel,
              value: contact.publicKeyHex,
              icon: Icons.key_outlined,
            ),
            InfoTableRow(
              label: context.l10n.meshcoreChatInfoPath,
              value: contact.localizedPathLabel(context.l10n),
              icon: Icons.alt_route_outlined,
            ),
            InfoTableRow(
              label: context.l10n.meshcoreChatInfoLastSeen,
              value: _formatDateTime(contact.lastSeen),
              icon: Icons.schedule_outlined,
            ),
          ],
        ),
        SizedBox(height: AppTheme.spacing16),
        SizedBox(
          width: double.infinity,
          child: OutlinedButton.icon(
            onPressed: () {
              Clipboard.setData(ClipboardData(text: contact.publicKeyHex));
              showSuccessSnackBar(
                context,
                context.l10n.meshcorePublicKeyCopied,
              );
            },
            icon: const Icon(Icons.copy_rounded),
            label: Text(context.l10n.meshcoreCopyPublicKey),
          ),
        ),
      ],
    );
  }

  Widget _buildChannelInfo() {
    final channel = widget.channel!;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Center(
          child: CircleAvatar(
            radius: 40,
            backgroundColor: _accentColor.withValues(alpha: 0.2),
            child: Icon(
              channel.isPublic ? Icons.tag_rounded : Icons.lock_rounded,
              color: _accentColor,
              size: 32,
            ),
          ),
        ),
        SizedBox(height: AppTheme.spacing16),
        Center(
          child: Text(
            channel.displayName,
            style: TextStyle(
              color: context.textPrimary,
              fontSize: 20,
              fontWeight: FontWeight.bold,
            ),
          ),
        ),
        SizedBox(height: AppTheme.spacing8),
        Center(
          child: Text(
            channel.isPublic
                ? context.l10n.meshcorePublicChannel
                : context.l10n.meshcorePrivateChannel,
            style: TextStyle(color: _accentColor, fontSize: 14),
          ),
        ),
        SizedBox(height: AppTheme.spacing16),
        SectionTitle(title: context.l10n.meshcoreDeviceInfo),
        InfoTable(
          rows: [
            InfoTableRow(
              label: context.l10n.meshcoreChannelInfoIndex,
              value: '${channel.index}',
              icon: Icons.tag,
            ),
            InfoTableRow(
              label: context.l10n.meshcoreChannelInfoPsk,
              value: channel.pskHex,
              icon: Icons.vpn_key_outlined,
            ),
          ],
        ),
        SizedBox(height: AppTheme.spacing16),
        SizedBox(
          width: double.infinity,
          child: OutlinedButton.icon(
            onPressed: () {
              Clipboard.setData(ClipboardData(text: channel.pskHex));
              showSuccessSnackBar(
                context,
                context.l10n.meshcoreChannelPskCopied,
              );
            },
            icon: const Icon(Icons.copy_rounded),
            label: Text(context.l10n.meshcoreCopyChannelCode),
          ),
        ),
      ],
    );
  }

  String _formatDateTime(DateTime time) {
    final now = DateTime.now();
    final diff = now.difference(time);

    if (diff.inDays > 0) {
      return context.l10n.meshcoreTimeAgoDays(diff.inDays);
    } else if (diff.inHours > 0) {
      return context.l10n.meshcoreTimeAgoHours(diff.inHours);
    } else if (diff.inMinutes > 0) {
      return context.l10n.meshcoreTimeAgoMinutes(diff.inMinutes);
    } else {
      return context.l10n.meshcoreJustNow;
    }
  }
}

/// D33 result of the chat-screen's live-inbound chat-meta decoration
/// pass. Carries the trio the in-memory bubble needs at the moment
/// the inbound frame lands so the long-press Reply action lights up
/// without waiting for a store reload.
typedef MeshCoreInboundDecoration = ({
  String displayText,
  String? mmf,
  String? replyToMmf,
});

/// D33: decorate a freshly-received CONTACT inbound message with the
/// envelope-stripped display body and the cross-device MMFs.
///
/// Mirrors the provider-side decode at
/// `lib/providers/meshcore_message_providers.dart:872-913`. When the
/// body is a recognised REPLY envelope, the displayed text becomes
/// the reply body and `replyToMmf` carries the target MMF. The own
/// MMF uses the AUTHOR's pubkey prefix (= the wire `senderPrefixHex`
/// for inbound) per the post-0fab0026 author-prefix rule.
///
/// Returns `mmf == null` if `senderPrefixHex` doesn't decode to
/// exactly 6 bytes; callers treat that as "no MMF derivable" and the
/// bubble simply isn't reply-able until the next store reload.
MeshCoreInboundDecoration meshCoreInboundContactDecoration({
  required String text,
  required DateTime timestamp,
  required String senderPrefixHex,
}) {
  final decoded = ChatMetaEnvelopeCodec.decode(text);
  String displayText = text;
  String? replyToMmf;
  if (decoded.envelope != null && decoded.envelope!.op == ChatMetaOps.reply) {
    final reply = ChatMetaReplyPayload.parse(decoded.envelope!.payload);
    if (reply != null) {
      displayText = reply.body;
      replyToMmf = reply.target.toStableString();
    }
  }
  final senderPrefixBytes = _meshcoreChatScreenHexToBytes(senderPrefixHex);
  final mmf = senderPrefixBytes.length == 6
      ? MeshCoreMmf.contact(
          peerPubkeyPrefix: Uint8List.fromList(senderPrefixBytes),
          targetTimestampS: timestamp.millisecondsSinceEpoch ~/ 1000,
        ).toStableString()
      : null;
  return (displayText: displayText, mmf: mmf, replyToMmf: replyToMmf);
}

/// D33: channel-scope twin of [meshCoreInboundContactDecoration]. The
/// MMF is `[scope:0x01][channel_idx:u8][target_ts:u32_LE]` and never
/// depends on a sender prefix, so it always derives.
MeshCoreInboundDecoration meshCoreInboundChannelDecoration({
  required String text,
  required DateTime timestamp,
  required int channelIndex,
}) {
  final decoded = ChatMetaEnvelopeCodec.decode(text);
  String displayText = text;
  String? replyToMmf;
  if (decoded.envelope != null && decoded.envelope!.op == ChatMetaOps.reply) {
    final reply = ChatMetaReplyPayload.parse(decoded.envelope!.payload);
    if (reply != null) {
      displayText = reply.body;
      replyToMmf = reply.target.toStableString();
    }
  }
  final mmf = MeshCoreMmf.channel(
    channelIndex: channelIndex,
    targetTimestampS: timestamp.millisecondsSinceEpoch ~/ 1000,
  ).toStableString();
  return (displayText: displayText, mmf: mmf, replyToMmf: replyToMmf);
}

/// D33 helper: parse a hex string into raw bytes. Mirrors the
/// provider-side helper in `meshcore_message_providers.dart` so the
/// chat screen can derive author-prefix MMFs without taking a
/// cross-feature import. Returns an empty list when the input isn't
/// valid hex / has odd length; callers treat that as "no MMF
/// derivable" and leave `mmf = null`.
List<int> _meshcoreChatScreenHexToBytes(String hex) {
  final clean = hex.startsWith('0x') ? hex.substring(2) : hex;
  if (clean.length.isOdd) return const [];
  final out = <int>[];
  for (var i = 0; i < clean.length; i += 2) {
    final byte = int.tryParse(clean.substring(i, i + 2), radix: 16);
    if (byte == null) return const [];
    out.add(byte);
  }
  return out;
}
