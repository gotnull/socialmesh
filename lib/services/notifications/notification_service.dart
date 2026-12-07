// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)
import '../../core/boot_timeline.dart';
import '../../core/constants.dart';
import '../../core/logging.dart';

import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:socialmesh/l10n/app_localizations.dart';

import '../../features/pet/models/pet_enums.dart';
import '../../models/mesh_models.dart';
import '../../providers/meshcore_ringtone_preferences.dart';
import '../protocol/sip/play/sip_play_constants.dart';
import '../../utils/text_sanitizer.dart';
import '../audio/notification_sound_service.dart';
import 'app_badge_counter.dart';

import 'package:socialmesh/core/theme.dart';
import 'package:socialmesh/l10n/l10n_utils.dart';

/// Pick the right body copy for the "peer found nearby" OS notification
/// based on which feature subsystems the operator has enabled.
///
///   - Handshake ON + MeshCanvas OFF -> Handshake-specific body
///   - Handshake OFF + MeshCanvas ON -> MeshCanvas-specific body
///   - Both ON                       -> Combined / generic body
///   - Both OFF                      -> null (caller should drop the
///                                          notification entirely; no
///                                          surface exists for the user
///                                          to act on)
///
/// Exposed as a top-level function so a focused unit test can pin the
/// branching without spinning up the whole NotificationService stack.
String? selectPeerFoundBody({
  required bool handshakeEnabled,
  required bool meshCanvasEnabled,
  required AppLocalizations l10n,
}) {
  if (handshakeEnabled && meshCanvasEnabled) {
    return l10n.notificationMeshPeerFoundBody;
  }
  if (meshCanvasEnabled) {
    return l10n.notificationMeshCanvasPeerFoundBody;
  }
  if (handshakeEnabled) {
    return l10n.notificationSipPeerFoundBody;
  }
  return null;
}

/// Represents a pending message notification for batching
class PendingMessageNotification {
  final String senderName;
  final String? senderShortName;
  final String message;
  final int fromNodeNum;
  final int? replyPacketId;
  final int? channelIndex;
  final String? channelName;
  final DateTime timestamp;

  PendingMessageNotification({
    required this.senderName,
    this.senderShortName,
    required this.message,
    required this.fromNodeNum,
    this.replyPacketId,
    this.channelIndex,
    this.channelName,
    DateTime? timestamp,
  }) : timestamp = timestamp ?? DateTime.now();

  bool get isChannelMessage => channelIndex != null;

  MessageReactionTarget? get reactionTarget {
    final replyPacketId = this.replyPacketId;
    if (replyPacketId == null) return null;
    return MessageReactionTarget(
      toNodeNum: fromNodeNum,
      channelIndex: channelIndex,
      replyPacketId: replyPacketId,
    );
  }
}

class MessageReactionTarget {
  final int toNodeNum;
  final int? channelIndex;
  final int replyPacketId;

  const MessageReactionTarget({
    required this.toNodeNum,
    required this.replyPacketId,
    this.channelIndex,
  });

  bool get isChannelMessage => channelIndex != null;

  String toPayload() {
    if (channelIndex != null) {
      return 'channel:$channelIndex:$toNodeNum:$replyPacketId';
    }
    return 'dm:$toNodeNum:$replyPacketId';
  }

  static MessageReactionTarget? fromPayload(String payload) {
    if (payload.startsWith('dm:')) {
      final parts = payload.split(':');
      if (parts.length < 3) return null;
      final toNodeNum = int.tryParse(parts[1]);
      final replyPacketId = int.tryParse(parts[2]);
      if (toNodeNum == null || replyPacketId == null) return null;
      return MessageReactionTarget(
        toNodeNum: toNodeNum,
        replyPacketId: replyPacketId,
      );
    }

    if (payload.startsWith('channel:')) {
      final parts = payload.split(':');
      if (parts.length < 4) return null;
      final channelIndex = int.tryParse(parts[1]);
      final toNodeNum = int.tryParse(parts[2]);
      final replyPacketId = int.tryParse(parts[3]);
      if (channelIndex == null || toNodeNum == null || replyPacketId == null) {
        return null;
      }
      return MessageReactionTarget(
        toNodeNum: toNodeNum,
        channelIndex: channelIndex,
        replyPacketId: replyPacketId,
      );
    }

    return null;
  }
}

/// Represents a pending node notification for batching
class PendingNodeNotification {
  final MeshNode node;
  final DateTime timestamp;

  PendingNodeNotification({required this.node, DateTime? timestamp})
    : timestamp = timestamp ?? DateTime.now();
}

/// Notification action identifiers
class NotificationActions {
  static const String thumbsUp = 'THUMBS_UP';
  static const String thumbsDown = 'THUMBS_DOWN';
  static const String messageCategory = 'MESSAGE_CATEGORY';
}

/// Callback type for sending reaction messages
typedef ReactionCallback = Future<void> Function(
  MessageReactionTarget target,
  String emoji,
);

/// Service for handling local push notifications
/// Local notifications do NOT require APNs (Apple Push Notification service)
/// They are generated and displayed entirely on-device
class NotificationService {
  static final NotificationService _instance = NotificationService._internal();
  factory NotificationService() => _instance;
  NotificationService._internal();

  /// Resolve [AppLocalizations] from the platform locale.
  /// Usable without [BuildContext] for background notifications.
  AppLocalizations get _l10n => safeL10n();

  final FlutterLocalNotificationsPlugin _notifications =
      FlutterLocalNotificationsPlugin();

  bool _initialized = false;

  /// One-shot guard for [takeNotificationLaunchPayload]: the launching tap
  /// must be routed at most once per process.
  bool _launchPayloadConsumed = false;

  /// In-memory mirror of the app-icon badge. Reset by [clearBadge] (resume /
  /// launch), overwritten with the provider unread total when the app
  /// backgrounds, bumped per unread message while notifications post in the
  /// background (provider totals are stale there).
  final AppBadgeCounter _badgeCounter = AppBadgeCounter();

  /// Per-peer last-fire timestamp (ms since epoch) for notifications that
  /// can be triggered multiple times by retransmits or rebroadcast paths
  /// (CAP_RESP arriving via direct BLE + mesh rebroadcast, HS_DECLINE
  /// retransmit, etc.). Keyed by `<eventName>:<peerNodeId>`. A 30 s
  /// window matches the typical mesh retransmit cadence so a freshly
  /// arrived peer or decline shows once, not three times.
  final Map<String, int> _lastFiredMsByEventPeer = {};
  static const Duration _kEventDedupeWindow = Duration(seconds: 30);

  /// Whether the user muted Handshake notifications from a person, by node
  /// id. Wired by the SIP providers; null means nobody is muted.
  bool Function(int peerNodeId)? isHandshakePeerMuted;

  /// The person in a Handshake conversation, by session tag, or null when
  /// the conversation is unknown. Wired by the SIP providers.
  int? Function(int sessionTag)? handshakePeerForSession;

  /// Whether a Handshake notification about [peerNodeId], or about the
  /// conversation [sessionTag], is muted. Mute is checked before every
  /// Handshake notification: message, request, connection and game turn.
  bool isHandshakeNotificationMuted({int? peerNodeId, int? sessionTag}) {
    final muted = isHandshakePeerMuted;
    if (muted == null) return false;
    final peer =
        peerNodeId ??
        (sessionTag == null ? null : handshakePeerForSession?.call(sessionTag));
    if (peer == null) return false;
    return muted(peer);
  }

  /// Whether the system allows this app's notifications now: authorised or
  /// provisional on iOS, enabled (POST_NOTIFICATIONS on Android 13 and
  /// later) on Android. False when the platform has neither or the read
  /// fails.
  Future<bool> areNotificationsAllowed() async {
    try {
      final ios = _notifications
          .resolvePlatformSpecificImplementation<
            IOSFlutterLocalNotificationsPlugin
          >();
      if (ios != null) {
        final options = await ios.checkPermissions();
        return options?.isEnabled ?? false;
      }
      final android = _notifications
          .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin
          >();
      if (android != null) {
        return await android.areNotificationsEnabled() ?? false;
      }
      return false;
    } catch (e) {
      AppLogging.notifications('Notification permission read failed: $e');
      return false;
    }
  }

  /// Shows the system notification prompt where the platform still offers
  /// it, and returns whether notifications are allowed afterwards. When the
  /// person already answered, the system shows nothing and the current
  /// answer comes back.
  Future<bool> requestNotificationsAllowed() async {
    try {
      final ios = _notifications
          .resolvePlatformSpecificImplementation<
            IOSFlutterLocalNotificationsPlugin
          >();
      if (ios != null) {
        return await ios.requestPermissions(
              alert: true,
              badge: true,
              sound: true,
            ) ??
            false;
      }
      final android = _notifications
          .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin
          >();
      if (android != null) {
        return await android.requestNotificationsPermission() ?? false;
      }
      return false;
    } catch (e) {
      AppLogging.notifications('Notification permission request failed: $e');
      return false;
    }
  }

  bool _shouldSuppressForDedupe(String eventName, int peerNodeId) {
    final key = '$eventName:$peerNodeId';
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final lastMs = _lastFiredMsByEventPeer[key];
    if (lastMs != null && nowMs - lastMs < _kEventDedupeWindow.inMilliseconds) {
      return true;
    }
    _lastFiredMsByEventPeer[key] = nowMs;
    return false;
  }

  /// Callback to send reaction messages back to senders
  ReactionCallback? onReactionSelected;

  /// Stream of push notification navigation payloads (type|deepLink format)
  final _pushTapController = StreamController<String>.broadcast();

  /// Stream that emits when a push-originated local notification is tapped.
  /// The payload format is 'type' or 'type|deepLink'.
  Stream<String> get onPushNotificationTap => _pushTapController.stream;

  /// Initialize the notification service
  Future<void> initialize() async {
    if (_initialized) return;

    // Define notification actions for iOS
    final thumbsUpAction = DarwinNotificationAction.plain(
      NotificationActions.thumbsUp,
      '👍',
      options: <DarwinNotificationActionOption>{
        DarwinNotificationActionOption.foreground,
      },
    );

    final thumbsDownAction = DarwinNotificationAction.plain(
      NotificationActions.thumbsDown,
      '👎',
      options: <DarwinNotificationActionOption>{
        DarwinNotificationActionOption.foreground,
      },
    );

    // Define the message category with reaction actions
    final messageCategory = DarwinNotificationCategory(
      NotificationActions.messageCategory,
      actions: <DarwinNotificationAction>[thumbsUpAction, thumbsDownAction],
      options: <DarwinNotificationCategoryOption>{
        DarwinNotificationCategoryOption.hiddenPreviewShowTitle,
      },
    );

    // Android settings
    const androidSettings = AndroidInitializationSettings(
      '@mipmap/ic_launcher', // lint-allow: hardcoded-string
    );

    // iOS settings - request permissions and enable foreground presentation
    final iosSettings = DarwinInitializationSettings(
      requestAlertPermission: true,
      requestBadgePermission: true,
      requestSoundPermission: true,
      // Enable foreground notifications on iOS 10+
      defaultPresentAlert: true,
      defaultPresentBadge: true,
      defaultPresentSound: true,
      notificationCategories: <DarwinNotificationCategory>[messageCategory],
    );

    // macOS settings
    final macOSSettings = DarwinInitializationSettings(
      requestAlertPermission: true,
      requestBadgePermission: true,
      requestSoundPermission: true,
      defaultPresentAlert: true,
      defaultPresentBadge: true,
      defaultPresentSound: true,
      notificationCategories: <DarwinNotificationCategory>[messageCategory],
    );

    final initSettings = InitializationSettings(
      android: androidSettings,
      iOS: iosSettings,
      macOS: macOSSettings,
    );

    await _notifications.initialize(
      settings: initSettings,
      onDidReceiveNotificationResponse: _onNotificationResponse,
    );
    BootTimeline.instance.mark('notif_plugin_init');

    // Request permissions on iOS/macOS
    if (Platform.isIOS || Platform.isMacOS) {
      final iosPlugin = _notifications
          .resolvePlatformSpecificImplementation<
            IOSFlutterLocalNotificationsPlugin
          >();
      if (iosPlugin != null) {
        final granted = await iosPlugin.requestPermissions(
          alert: true,
          badge: true,
          sound: true,
        );
        AppLogging.notifications(
          'iOS notification permissions granted: $granted',
        );
      }
    }
    BootTimeline.instance.mark('notif_permissions');

    // Request permissions on Android 13+
    if (Platform.isAndroid) {
      final androidPlugin = _notifications
          .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin
          >();
      final granted = await androidPlugin?.requestNotificationsPermission();
      AppLogging.notifications(
        'Android notification permissions granted: $granted',
      );

      // Row 11: eagerly register the MeshCore notification channels
      // that don't yet have a notification fired against them. Without
      // this step the channels would only materialise on first fire
      // and users couldn't customise their ringtones / vibration via
      // Android Settings ahead of time.
      //
      // The existing `direct_messages` and `channel_messages` channels
      // are intentionally NOT re-created here - they were
      // lazy-created earlier by `AndroidNotificationDetails` inside
      // `showMeshCoreContactMessageNotification` /
      // `showMeshCoreChannelMessageNotification`. Re-creating them
      // with potentially different importance/description would reset
      // user-customised sound/vibration prefs.
      if (androidPlugin != null) {
        await androidPlugin.createNotificationChannel(
          AndroidNotificationChannel(
            'meshcore_adverts',
            _l10n.meshcoreNotificationChannelAdvertsName,
            description: _l10n.meshcoreNotificationChannelAdvertsDescription,
            importance: Importance.defaultImportance,
          ),
        );
        await androidPlugin.createNotificationChannel(
          AndroidNotificationChannel(
            'meshcore_batch_summary',
            _l10n.meshcoreNotificationChannelBatchSummaryName,
            description:
                _l10n.meshcoreNotificationChannelBatchSummaryDescription,
            importance: Importance.defaultImportance,
          ),
        );
        AppLogging.notifications(
          'Registered MeshCore notification channels: '
          'meshcore_adverts, meshcore_batch_summary',
        );
      }
    }

    _initialized = true;
    AppLogging.notifications('NotificationService initialized successfully');
  }

  /// Handle notification tap or action
  void _onNotificationResponse(NotificationResponse response) {
    AppLogging.notifications(
      'Notification response: action=${response.actionId}, payload=${response.payload}',
    );

    final actionId = response.actionId;
    final payload = response.payload;

    // Handle reaction actions
    if (actionId == NotificationActions.thumbsUp ||
        actionId == NotificationActions.thumbsDown) {
      final emoji = actionId == NotificationActions.thumbsUp ? '👍' : '👎';
      _handleReactionAction(payload, emoji);
      return;
    }

    // Handle regular notification tap - could navigate to specific screen
    if (payload != null && payload.isNotEmpty) {
      AppLogging.notifications('Notification tapped with payload: $payload');
      // Push notification payloads use 'type' or 'type|deepLink' format
      // Emit on the stream so the app can navigate
      _pushTapController.add(payload);
    }
  }

  /// Consumes the notification tap that launched the app, if any.
  ///
  /// When the app is started from a terminated state by tapping a local
  /// notification, the tap is NOT delivered through
  /// [_onNotificationResponse] - the plugin surfaces it exactly once via the
  /// launch details instead. Returns the tap payload the first time it is
  /// called after such a launch and null on every later call ("take"
  /// semantics), so a resume can never re-route an already-handled tap.
  Future<String?> takeNotificationLaunchPayload() async {
    if (_launchPayloadConsumed) return null;
    _launchPayloadConsumed = true;
    try {
      final details = await _notifications.getNotificationAppLaunchDetails();
      if (details?.didNotificationLaunchApp != true) return null;
      final response = details?.notificationResponse;
      final actionId = response?.actionId;
      // A reaction action pressed from the shade must react, never navigate;
      // the action itself is handled by the response callback path.
      if (actionId == NotificationActions.thumbsUp ||
          actionId == NotificationActions.thumbsDown) {
        return null;
      }
      return response?.payload;
    } catch (e) {
      AppLogging.notifications('Launch details unavailable: $e');
      return null;
    }
  }

  /// Handle a reaction action from notification
  void _handleReactionAction(String? payload, String emoji) {
    if (payload == null) {
      AppLogging.notifications('Reaction action without payload, ignoring');
      return;
    }

    final target = MessageReactionTarget.fromPayload(payload);
    if (target == null) {
      AppLogging.notifications(
        'Could not parse reaction target from payload: $payload',
      );
      return;
    }

    AppLogging.notifications(
      'Sending $emoji reaction to node ${target.toNodeNum} '
      '(channel=${target.channelIndex}, replyPacketId=${target.replyPacketId})',
    );

    // Call the reaction callback if set
    if (onReactionSelected != null) {
      onReactionSelected!(target, emoji);
    } else {
      AppLogging.notifications(
        'No reaction callback set, cannot send reaction',
      );
    }
  }

  /// Show notification for new node discovery
  Future<void> showNewNodeNotification(
    MeshNode node, {
    bool playSound = true,
    bool vibrate = true,
  }) async {
    if (!_initialized) {
      AppLogging.notifications(
        'NotificationService not initialized, skipping notification',
      );
      return;
    }

    final androidDetails = AndroidNotificationDetails(
      'new_nodes',
      'New Nodes', // lint-allow: hardcoded-string
      channelDescription: _l10n.notificationChannelNodeDiscovery,
      importance: Importance.high,
      priority: Priority.high,
      icon: '@mipmap/ic_launcher',
      groupKey: 'mesh_nodes',
      playSound: playSound,
      enableVibration: vibrate,
    );

    final iosDetails = DarwinNotificationDetails(
      presentAlert: true,
      presentBadge: true,
      presentSound: playSound,
    );

    final notificationDetails = NotificationDetails(
      android: androidDetails,
      iOS: iosDetails,
      macOS: iosDetails,
    );

    final nodeName = node.displayName;
    // Use short name (4-char code) if available, otherwise last 4 hex digits
    final shortCode =
        node.shortName ??
        node.nodeNum
            .toRadixString(16)
            .substring(node.nodeNum.toRadixString(16).length - 4)
            .toUpperCase();

    // Use modulo to keep ID within 32-bit signed int range
    final notificationId = (node.nodeNum % 1000000).toInt();

    await _notifications.show(
      id: notificationId,
      title: _l10n.notificationNewNodeTitle,
      body: _l10n.notificationNewNodeBody(nodeName, shortCode),
      notificationDetails: notificationDetails,
      payload: 'node:${node.nodeNum}',
    );

    AppLogging.notifications('Showed notification for node: $nodeName');
  }

  // ---------------------------------------------------------------------
  // Node Pet - disciplined notification set.
  // ---------------------------------------------------------------------
  //
  // Two channels:
  //   pet_milestones  - hatch / evolution / dormant (low-frequency, big).
  //   pet_care        - sickness onset + attention calls (actionable).
  // Dedupe is handled upstream by PetNotificationDispatcher; these
  // methods are pure dispatch. Payloads route taps into the Pet home
  // screen via the same navigation hook the other pet-aware surfaces
  // already use.

  Future<void> showPetStageTransitionNotification({
    required PetStage toStage,
    required PetBranch branch,
    required int ownerNodeNum,
  }) async {
    if (!_initialized) return;
    final androidDetails = AndroidNotificationDetails(
      'pet_milestones', // lint-allow: hardcoded-string
      'NodePet milestones', // lint-allow: hardcoded-string
      channelDescription: _l10n.notificationChannelPetMilestones,
      importance: Importance.high,
      priority: Priority.high,
      icon: '@mipmap/ic_launcher',
      groupKey: 'pet_milestones', // lint-allow: hardcoded-string
    );
    final iosDetails = const DarwinNotificationDetails(
      presentAlert: true,
      presentBadge: true,
      presentSound: false,
    );
    final details = NotificationDetails(
      android: androidDetails,
      iOS: iosDetails,
      macOS: iosDetails,
    );
    await _notifications.show(
      id: (ownerNodeNum % 1000000) + 8000000,
      title: _petStageTitle(toStage),
      body: _petStageBody(toStage, branch),
      notificationDetails: details,
      payload: 'pet:milestone:${toStage.name}', // lint-allow: hardcoded-string
    );
    AppLogging.notifications('Pet milestone notification: ${toStage.name}');
  }

  Future<void> showPetSicknessNotification({required int ownerNodeNum}) async {
    if (!_initialized) return;
    final androidDetails = AndroidNotificationDetails(
      'pet_care', // lint-allow: hardcoded-string
      'NodePet care', // lint-allow: hardcoded-string
      channelDescription: _l10n.notificationChannelPetCare,
      importance: Importance.high,
      priority: Priority.high,
      icon: '@mipmap/ic_launcher',
      groupKey: 'pet_care', // lint-allow: hardcoded-string
    );
    final iosDetails = const DarwinNotificationDetails(
      presentAlert: true,
      presentBadge: true,
      presentSound: false,
    );
    final details = NotificationDetails(
      android: androidDetails,
      iOS: iosDetails,
      macOS: iosDetails,
    );
    await _notifications.show(
      id: (ownerNodeNum % 1000000) + 8100000,
      title: _l10n.notificationPetSickTitle,
      body: _l10n.notificationPetSickBody,
      notificationDetails: details,
      payload: 'pet:care:sick', // lint-allow: hardcoded-string
    );
    AppLogging.notifications('Pet sickness notification dispatched');
  }

  Future<void> showPetAttentionCallNotification({
    required CallReason reason,
    required int ownerNodeNum,
  }) async {
    if (!_initialized) return;
    final androidDetails = AndroidNotificationDetails(
      'pet_care', // lint-allow: hardcoded-string
      'NodePet care', // lint-allow: hardcoded-string
      channelDescription: _l10n.notificationChannelPetCare,
      importance: Importance.high,
      priority: Priority.high,
      icon: '@mipmap/ic_launcher',
      groupKey: 'pet_care', // lint-allow: hardcoded-string
    );
    final iosDetails = const DarwinNotificationDetails(
      presentAlert: true,
      presentBadge: true,
      presentSound: false,
    );
    final details = NotificationDetails(
      android: androidDetails,
      iOS: iosDetails,
      macOS: iosDetails,
    );
    await _notifications.show(
      id: (ownerNodeNum % 1000000) + 8200000,
      title: _l10n.notificationPetAttentionTitle,
      body: _petAttentionCallBody(reason),
      notificationDetails: details,
      payload:
          'pet:care:attention:${reason.name}', // lint-allow: hardcoded-string
    );
    AppLogging.notifications('Pet attention-call notification: ${reason.name}');
  }

  String _petStageTitle(PetStage stage) {
    switch (stage) {
      case PetStage.juvenile:
        return _l10n.notificationPetHatchedTitle;
      case PetStage.adolescent:
        return _l10n.notificationPetEvolvedTitle;
      case PetStage.adult:
        return _l10n.notificationPetEvolvedTitle;
      case PetStage.elder:
        return _l10n.notificationPetMaturedTitle;
      case PetStage.dormant:
        return _l10n.notificationPetDormantTitle;
      case PetStage.egg:
        // Unreachable - egg is never a transition target.
        return _l10n.notificationPetEvolvedTitle;
    }
  }

  String _petStageBody(PetStage stage, PetBranch branch) {
    switch (stage) {
      case PetStage.juvenile:
        return _l10n.notificationPetHatchedBody;
      case PetStage.adolescent:
        return _l10n.notificationPetEvolvedBody(branch.name);
      case PetStage.adult:
        return _l10n.notificationPetEvolvedBody(branch.name);
      case PetStage.elder:
        return _l10n.notificationPetMaturedBody;
      case PetStage.dormant:
        return _l10n.notificationPetDormantBody;
      case PetStage.egg:
        return _l10n.notificationPetEvolvedBody(branch.name);
    }
  }

  String _petAttentionCallBody(CallReason reason) {
    switch (reason) {
      case CallReason.hungry:
        return _l10n.notificationPetAttentionHungryBody;
      case CallReason.lonely:
        return _l10n.notificationPetAttentionLonelyBody;
      case CallReason.sick:
        return _l10n.notificationPetAttentionSickBody;
      case CallReason.hygiene:
        return _l10n.notificationPetAttentionHygieneBody;
      case CallReason.bedtime:
        return _l10n.notificationPetAttentionBedtimeBody;
      case CallReason.boredom:
        return _l10n.notificationPetAttentionBoredomBody;
    }
  }

  /// Show notification when a mesh node matches an active Aether flight.
  ///
  /// Alerts the user that a node in their mesh is currently airborne on
  /// a known flight so they can report their reception.
  Future<void> showAetherFlightDetectedNotification({
    required String flightNumber,
    required String departure,
    required String arrival,
    required String nodeName,
    bool playSound = true,
    bool vibrate = true,
  }) async {
    if (!_initialized) {
      AppLogging.notifications(
        'NotificationService not initialized, skipping Aether notification',
      );
      return;
    }

    final androidDetails = AndroidNotificationDetails(
      'aether_flights',
      'Aether Flights', // lint-allow: hardcoded-string
      channelDescription: _l10n.notificationChannelAetherFlights,
      importance: Importance.high,
      priority: Priority.high,
      icon: '@mipmap/ic_launcher',
      groupKey: 'aether_flights',
      playSound: playSound,
      enableVibration: vibrate,
      color: const Color(0xFF29B6F6), // lightBlue.shade400
    );

    final iosDetails = DarwinNotificationDetails(
      presentAlert: true,
      presentBadge: true,
      presentSound: playSound,
      threadIdentifier: 'aether_flights',
    );

    final notificationDetails = NotificationDetails(
      android: androidDetails,
      iOS: iosDetails,
      macOS: iosDetails,
    );

    final notificationId = DateTime.now().millisecondsSinceEpoch % 100000000;
    final route = '$departure → $arrival';

    await _notifications.show(
      id: notificationId,
      title: _l10n.notificationAetherFlightTitle,
      body:
          '$nodeName is airborne on $flightNumber ($route) - report your reception!',
      notificationDetails: notificationDetails,
      payload: 'aether:$flightNumber',
    );

    AppLogging.notifications(
      'Showed Aether flight notification: $flightNumber ($route)',
    );
  }

  /// Show notification for firmware alert (errors, warnings from device)
  /// These are important notifications that should be shown even when app is in background
  Future<void> showFirmwareNotification({
    required String title,
    required String message,
    required String level,
    bool playSound = true,
    bool vibrate = true,
  }) async {
    if (!_initialized) {
      AppLogging.notifications(
        'NotificationService not initialized, skipping firmware notification',
      );
      return;
    }

    // Determine urgency based on level
    final isError = level == 'ERROR' || level == 'CRITICAL';
    final isWarning = level == 'WARNING';

    final androidDetails = AndroidNotificationDetails(
      'firmware_alerts',
      'Firmware Alerts', // lint-allow: hardcoded-string
      channelDescription: _l10n.notificationChannelDeviceAlerts,
      importance: isError ? Importance.max : Importance.high,
      priority: isError ? Priority.max : Priority.high,
      icon: '@mipmap/ic_launcher',
      groupKey: 'firmware_alerts',
      playSound: playSound,
      enableVibration: vibrate,
      // Use different colors for different severity levels
      color: isError
          ? const Color(0xFFE53935) // Red for errors
          : isWarning
          ? const Color(0xFFFFA000) // Amber for warnings
          : AccentColors.blue, // Blue for info
    );

    final iosDetails = DarwinNotificationDetails(
      presentAlert: true,
      presentBadge: true,
      presentSound: playSound,
      // Add threadIdentifier for grouping
      threadIdentifier: 'firmware_alerts',
    );

    final notificationDetails = NotificationDetails(
      android: androidDetails,
      iOS: iosDetails,
      macOS: iosDetails,
    );

    // Use timestamp-based ID to avoid collision
    final notificationId = DateTime.now().millisecondsSinceEpoch % 100000000;

    await _notifications.show(
      id: notificationId,
      title: title,
      body: message,
      notificationDetails: notificationDetails,
      payload: 'firmware:$level',
    );

    AppLogging.notifications('Showed firmware notification: [$level] $message');
  }

  /// Show notification for detection sensor event
  Future<void> showDetectionSensorNotification({
    required String sensorName,
    required bool detected,
    required int nodeNum,
    String? nodeName,
    bool playSound = true,
    bool vibrate = true,
  }) async {
    if (!_initialized) {
      AppLogging.notifications(
        'NotificationService not initialized, skipping detection notification',
      );
      return;
    }

    final displayName = nodeName ?? '!${nodeNum.toRadixString(16)}';
    final state = detected ? 'Triggered' : 'Clear';

    final androidDetails = AndroidNotificationDetails(
      'detection_sensor',
      'Detection Sensors', // lint-allow: hardcoded-string
      channelDescription: _l10n.notificationChannelDetectionSensor,
      importance: Importance.high,
      priority: Priority.high,
      icon: '@mipmap/ic_launcher',
      groupKey: 'detection_sensors',
      playSound: playSound,
      enableVibration: vibrate,
      color: detected ? AccentColors.coral : const Color(0xFF4ECB71),
    );

    final iosDetails = DarwinNotificationDetails(
      presentAlert: true,
      presentBadge: true,
      presentSound: playSound,
      threadIdentifier: 'detection_sensors',
    );

    final notificationDetails = NotificationDetails(
      android: androidDetails,
      iOS: iosDetails,
      macOS: iosDetails,
    );

    // Use combination of node and timestamp for unique ID
    final notificationId =
        (nodeNum + DateTime.now().millisecondsSinceEpoch) % 100000000;

    await _notifications.show(
      id: notificationId,
      title: _l10n.notificationDetectionSensorTitle(sensorName, state),
      body: _l10n.notificationDetectionSensorBody(displayName),
      notificationDetails: notificationDetails,
      payload: 'detection:$nodeNum:$detected',
    );

    AppLogging.notifications(
      'Showed detection sensor notification: $sensorName = $state',
    );
  }

  /// Show notification when a shared waypoint is received from the mesh.
  Future<void> showWaypointNotification({
    required int waypointId,
    required String name,
    required String senderName,
    bool playSound = true,
    bool vibrate = true,
  }) async {
    if (!_initialized) {
      AppLogging.notifications(
        'NotificationService not initialized, skipping waypoint notification',
      );
      return;
    }

    final androidDetails = AndroidNotificationDetails(
      'waypoints',
      'Waypoints', // lint-allow: hardcoded-string
      channelDescription: _l10n.notificationChannelWaypoint,
      importance: Importance.high,
      priority: Priority.high,
      icon: '@mipmap/ic_launcher',
      groupKey: 'waypoints',
      playSound: playSound,
      enableVibration: vibrate,
      color: AccentColors.orange,
    );

    final iosDetails = DarwinNotificationDetails(
      presentAlert: true,
      presentBadge: true,
      presentSound: playSound,
      threadIdentifier: 'waypoints',
    );

    final notificationDetails = NotificationDetails(
      android: androidDetails,
      iOS: iosDetails,
      macOS: iosDetails,
    );

    await _notifications.show(
      id: waypointId % 100000000,
      title: _l10n.notificationWaypointTitle(name),
      body: _l10n.notificationWaypointBody(senderName),
      notificationDetails: notificationDetails,
      payload: 'waypoint:$waypointId',
    );

    AppLogging.notifications(
      'Showed waypoint notification: "$name" from $senderName',
    );
  }

  /// Show notification when a tracked TAK entity goes stale.
  Future<void> showTakStaleNotification({
    required String uid,
    required String callsign,
    required double lat,
    required double lon,
    required String timeAgo,
    bool playSound = true,
    bool vibrate = true,
  }) async {
    if (!_initialized) {
      AppLogging.notifications(
        'NotificationService not initialized, skipping TAK stale notification',
      );
      return;
    }

    final androidDetails = AndroidNotificationDetails(
      'tak_entity',
      'TAK Entities', // lint-allow: hardcoded-string
      channelDescription: _l10n.notificationChannelTakStale,
      importance: Importance.defaultImportance,
      priority: Priority.defaultPriority,
      icon: '@mipmap/ic_launcher',
      groupKey: 'tak_entities',
      playSound: playSound,
      enableVibration: vibrate,
    );

    final iosDetails = DarwinNotificationDetails(
      presentAlert: true,
      presentBadge: true,
      presentSound: playSound,
      threadIdentifier: 'tak_entities',
    );

    final notificationDetails = NotificationDetails(
      android: androidDetails,
      iOS: iosDetails,
      macOS: iosDetails,
    );

    final notificationId = uid.hashCode.abs() % 100000000;

    await _notifications.show(
      id: notificationId,
      title: _l10n.notificationEntityStaleTitle(callsign),
      body:
          'Last position: ${lat.toStringAsFixed(4)}, ' // lint-allow: hardcoded-string
          '${lon.toStringAsFixed(4)} - $timeAgo',
      notificationDetails: notificationDetails,
      payload: 'tak:$uid',
    );

    AppLogging.notifications(
      'Showed TAK stale notification for $callsign ($uid)',
    );
  }

  /// Show notification when a hostile/unknown TAK entity enters the proximity
  /// radius.
  Future<void> showTakProximityNotification({
    required String uid,
    required String callsign,
    required String body,
    bool playSound = true,
    bool vibrate = true,
  }) async {
    if (!_initialized) {
      AppLogging.notifications(
        'NotificationService not initialized, skipping TAK proximity notification',
      );
      return;
    }

    final androidDetails = AndroidNotificationDetails(
      'tak_entity',
      'TAK Entities', // lint-allow: hardcoded-string
      channelDescription: _l10n.notificationChannelTakProximity,
      importance: Importance.high,
      priority: Priority.high,
      icon: '@mipmap/ic_launcher',
      groupKey: 'tak_entities',
      playSound: playSound,
      enableVibration: vibrate,
    );

    final iosDetails = DarwinNotificationDetails(
      presentAlert: true,
      presentBadge: true,
      presentSound: playSound,
      threadIdentifier: 'tak_entities',
    );

    final notificationDetails = NotificationDetails(
      android: androidDetails,
      iOS: iosDetails,
      macOS: iosDetails,
    );

    // Use a distinct ID range from stale notifications.
    final notificationId = (uid.hashCode.abs() + 50000000) % 100000000;

    await _notifications.show(
      id: notificationId,
      title: _l10n.notificationProximityAlertTitle(callsign),
      body: body,
      notificationDetails: notificationDetails,
      payload: 'tak:$uid',
    );

    AppLogging.notifications(
      'Showed TAK proximity notification for $callsign ($uid)',
    );
  }

  /// Show notification for new message
  Future<void> showNewMessageNotification({
    required String senderName,
    required String? senderShortName,
    required String message,
    required int fromNodeNum,
    int? replyPacketId,
    bool playSound = true,
    bool vibrate = true,
  }) async {
    AppLogging.notifications(
      'showNewMessageNotification called - initialized: $_initialized',
    );
    if (!_initialized) {
      AppLogging.notifications(
        'NotificationService not initialized, skipping DM notification',
      );
      return;
    }

    final reactionTarget = replyPacketId != null
        ? MessageReactionTarget(
            toNodeNum: fromNodeNum,
            replyPacketId: replyPacketId,
          )
        : null;

    // Unread badge: one more unread message. Computed before the details so
    // the Android launcher badge (`number`) matches the iOS icon badge.
    final newBadge = _badgeCounter.value + 1;

    final androidDetails = AndroidNotificationDetails(
      'direct_messages',
      'Direct Messages', // lint-allow: hardcoded-string
      channelDescription: _l10n.notificationChannelDirectMessages,
      importance: Importance.high,
      priority: Priority.high,
      icon: '@mipmap/ic_launcher',
      groupKey: 'mesh_direct_messages',
      playSound: playSound,
      enableVibration: vibrate,
      number: newBadge,
      actions: reactionTarget == null
          ? const <AndroidNotificationAction>[]
          : <AndroidNotificationAction>[
              const AndroidNotificationAction(
                NotificationActions.thumbsUp,
                '👍',
                showsUserInterface: true,
              ),
              const AndroidNotificationAction(
                NotificationActions.thumbsDown,
                '👎',
                showsUserInterface: true,
              ),
            ],
    );

    final iosDetails = DarwinNotificationDetails(
      presentAlert: true,
      presentBadge: true,
      presentSound: playSound,
      // Badge must ride in the notification payload: while backgrounded the
      // process can be re-suspended before a follow-up platform-channel call
      // drains, so a post-show setBadge is not guaranteed to run.
      badgeNumber: newBadge,
      categoryIdentifier: reactionTarget == null
          ? null
          : NotificationActions.messageCategory,
    );

    final notificationDetails = NotificationDetails(
      android: androidDetails,
      iOS: iosDetails,
      macOS: iosDetails,
    );

    // Truncate message if too long
    final truncatedMessage = safeSubstring(message, 100);

    AppLogging.notifications(
      'Calling _notifications.show() for DM from $senderName',
    );
    try {
      // Use modulo to keep ID within 32-bit signed int range
      // Offset by 1000000 to avoid collision with node notifications
      final notificationId = (fromNodeNum % 1000000) + 1000000;

      // Use short name (4-char code) if available, otherwise last 4 hex digits
      final shortCode =
          senderShortName ??
          fromNodeNum
              .toRadixString(16)
              .substring(fromNodeNum.toRadixString(16).length - 4)
              .toUpperCase();

      await _notifications.show(
        id: notificationId,
        title: _l10n.notificationDirectMessageTitle(senderName, shortCode),
        body: truncatedMessage,
        notificationDetails: notificationDetails,
        payload: reactionTarget?.toPayload() ?? 'dm:$fromNodeNum',
      );
      await setAppBadgeCount(newBadge);
      AppLogging.notifications(
        'Successfully showed DM notification from: $senderName',
      );
    } catch (e) {
      AppLogging.notifications('Error showing DM notification: $e');
      rethrow;
    }
  }

  /// Show notification for channel message
  Future<void> showChannelMessageNotification({
    required String senderName,
    required String? senderShortName,
    required String channelName,
    required String message,
    required int channelIndex,
    required int fromNodeNum,
    int? replyPacketId,
    bool playSound = true,
    bool vibrate = true,
  }) async {
    if (!_initialized) return;

    final reactionTarget = replyPacketId != null
        ? MessageReactionTarget(
            toNodeNum: fromNodeNum,
            channelIndex: channelIndex,
            replyPacketId: replyPacketId,
          )
        : null;

    // Unread badge: one more unread message.
    final newBadge = _badgeCounter.value + 1;

    final androidDetails = AndroidNotificationDetails(
      'channel_messages',
      'Channel Messages', // lint-allow: hardcoded-string
      channelDescription: _l10n.notificationChannelMessages,
      importance: Importance.high,
      priority: Priority.high,
      icon: '@mipmap/ic_launcher',
      groupKey: 'mesh_channel_messages',
      playSound: playSound,
      enableVibration: vibrate,
      number: newBadge,
      actions: reactionTarget == null
          ? const <AndroidNotificationAction>[]
          : <AndroidNotificationAction>[
              const AndroidNotificationAction(
                NotificationActions.thumbsUp,
                '👍',
                showsUserInterface: true,
              ),
              const AndroidNotificationAction(
                NotificationActions.thumbsDown,
                '👎',
                showsUserInterface: true,
              ),
            ],
    );

    final iosDetails = DarwinNotificationDetails(
      presentAlert: true,
      presentBadge: true,
      presentSound: playSound,
      // Badge must ride in the notification payload: while backgrounded the
      // process can be re-suspended before a follow-up platform-channel call
      // drains, so a post-show setBadge is not guaranteed to run.
      badgeNumber: newBadge,
      categoryIdentifier: reactionTarget == null
          ? null
          : NotificationActions.messageCategory,
    );

    final notificationDetails = NotificationDetails(
      android: androidDetails,
      iOS: iosDetails,
      macOS: iosDetails,
    );

    // Truncate message if too long
    final truncatedMessage = safeSubstring(message, 100);

    // Use short name (4-char code) if available, otherwise last 4 hex digits
    final shortCode =
        senderShortName ??
        fromNodeNum
            .toRadixString(16)
            .substring(fromNodeNum.toRadixString(16).length - 4)
            .toUpperCase();

    await _notifications.show(
      id: channelIndex + 2000000, // Channel indices are small, this is safe
      title: _l10n.notificationChannelMessageTitle(
        senderName,
        shortCode,
        channelName,
      ),
      body: truncatedMessage,
      notificationDetails: notificationDetails,
      payload:
          reactionTarget?.toPayload() ?? 'channel:$channelIndex:$fromNodeNum',
    );
    await setAppBadgeCount(newBadge);

    AppLogging.notifications(
      'Showed channel notification: $senderName in $channelName',
    );
  }

  /// D30 Part A: show a notification for an inbound MeshCore contact (DM)
  /// message.
  ///
  /// Mirrors [showNewMessageNotification] but keys the notification id +
  /// payload off the MeshCore contact's full pubkey hex (no synthesized
  /// "fake nodeNum" - MeshCore identities are pubkeys, not 32-bit ints,
  /// and contorting them into the Meshtastic shape would round-trip-break
  /// the payload tap-handler). Reuses the same Android channel
  /// (`direct_messages`) so the user's existing notification preferences
  /// (sound, vibration, channel disable) apply uniformly across
  /// protocols.
  ///
  /// Logs only the sender display name and message length - never the
  /// pubkey, never the message body - so the structured log channel
  /// stays redaction-safe.
  ///
  /// A [backlogCount] above 1 announces that many room posts that waited
  /// on the radio while the app was disconnected, in place of one message.
  Future<void> showMeshCoreContactMessageNotification({
    required String senderName,
    required String pubKeyHex,
    required String message,
    int backlogCount = 1,
    bool playSound = true,
    bool vibrate = true,
  }) async {
    if (!_initialized) {
      AppLogging.notifications(
        'NotificationService not initialized, skipping MeshCore DM',
      );
      return;
    }
    // Unread badge: one more per unread message.
    final newBadge = _badgeCounter.value + backlogCount;
    final androidDetails = AndroidNotificationDetails(
      'direct_messages',
      'Direct Messages', // lint-allow: hardcoded-string
      channelDescription: _l10n.notificationChannelDirectMessages,
      importance: Importance.high,
      priority: Priority.high,
      icon: '@mipmap/ic_launcher',
      groupKey: 'mesh_direct_messages',
      playSound: playSound,
      enableVibration: vibrate,
      number: newBadge,
    );
    final iosDetails = DarwinNotificationDetails(
      presentAlert: true,
      presentBadge: true,
      presentSound: playSound,
      // Badge rides in the payload; a post-show channel call may never run
      // while the app is backgrounded.
      badgeNumber: newBadge,
    );
    final notificationDetails = NotificationDetails(
      android: androidDetails,
      iOS: iosDetails,
      macOS: iosDetails,
    );
    final truncatedMessage = safeSubstring(message, 100);
    // Stable, non-colliding 32-bit notification id derived from the
    // first 4 bytes of the pubkey. Offset to keep clear of the
    // Meshtastic DM range.
    final keyBytes = pubKeyHex.length >= 8
        ? int.tryParse(pubKeyHex.substring(0, 8), radix: 16) ?? 0
        : 0;
    final notificationId = (keyBytes & 0x7FFFFFFF) ~/ 16 + 3000000;
    final backlog = backlogCount > 1;
    try {
      await _notifications.show(
        id: notificationId,
        title: backlog
            ? senderName
            : _l10n.notificationDirectMessageTitle(
                senderName,
                // Short code: last 4 hex chars of the pubkey, uppercase.
                pubKeyHex.length >= 4
                    ? pubKeyHex.substring(pubKeyHex.length - 4).toUpperCase()
                    : '----',
              ),
        body: backlog
            ? _l10n.notificationMeshCoreBacklogBody(backlogCount)
            : truncatedMessage,
        notificationDetails: notificationDetails,
        payload: 'meshcore-dm:$pubKeyHex',
      );
      await setAppBadgeCount(newBadge);
      AppLogging.notifications(
        'Showed MeshCore DM notification from $senderName '
        '(len=${truncatedMessage.length} backlog=$backlogCount)',
      );
    } catch (e) {
      AppLogging.notifications('Error showing MeshCore DM notification: $e');
      rethrow;
    }
  }

  /// D30 Part A: show a notification for an inbound MeshCore channel
  /// message. Keys the id off the channel index + sender pubkey prefix
  /// so simultaneous activity on different channels surfaces as
  /// distinct notifications. Reuses the existing `channel_messages`
  /// Android channel.
  ///
  /// A [backlogCount] above 1 announces that many channel messages that
  /// waited on the radio while the app was disconnected, in place of one.
  Future<void> showMeshCoreChannelMessageNotification({
    required String senderName,
    required String channelName,
    required int channelIndex,
    required String senderPrefixHex,
    required String message,
    int backlogCount = 1,
    bool playSound = true,
    bool vibrate = true,
  }) async {
    if (!_initialized) return;
    // Unread badge: one more per unread message.
    final newBadge = _badgeCounter.value + backlogCount;
    final androidDetails = AndroidNotificationDetails(
      'channel_messages',
      'Channel Messages', // lint-allow: hardcoded-string
      channelDescription: _l10n.notificationChannelMessages,
      importance: Importance.high,
      priority: Priority.high,
      icon: '@mipmap/ic_launcher',
      groupKey: 'mesh_channel_messages',
      playSound: playSound,
      enableVibration: vibrate,
      number: newBadge,
    );
    final iosDetails = DarwinNotificationDetails(
      presentAlert: true,
      presentBadge: true,
      presentSound: playSound,
      // Badge rides in the payload; a post-show channel call may never run
      // while the app is backgrounded.
      badgeNumber: newBadge,
    );
    final notificationDetails = NotificationDetails(
      android: androidDetails,
      iOS: iosDetails,
      macOS: iosDetails,
    );
    final truncatedMessage = safeSubstring(message, 100);
    // Channel frames carry no sender key, so there is usually no short code
    // to show; the sender name (parsed from the message text) stands alone.
    final backlog = backlogCount > 1;
    final title = backlog
        ? channelName
        : senderPrefixHex.length >= 4
        ? _l10n.notificationChannelMessageTitle(
            senderName,
            senderPrefixHex.substring(0, 4).toUpperCase(),
            channelName,
          )
        : _l10n.notificationChannelMessageTitleNoCode(senderName, channelName);
    await _notifications.show(
      // 2_500_000 base separates from Meshtastic channel range (2_000_000+).
      id: 2500000 + (channelIndex & 0xFFFF),
      title: title,
      body: backlog
          ? _l10n.notificationMeshCoreBacklogBody(backlogCount)
          : truncatedMessage,
      notificationDetails: notificationDetails,
      payload: 'meshcore-channel:$channelIndex:$senderPrefixHex',
    );
    await setAppBadgeCount(newBadge);
    AppLogging.notifications(
      'Showed MeshCore channel notification: $senderName in $channelName '
      '(len=${truncatedMessage.length} backlog=$backlogCount)',
    );
  }

  /// Row 11.b: fire a notification when a brand-new MeshCore peer is
  /// heard via 0x8A advertisement. Uses the `meshcore_adverts` Android
  /// channel (registered eagerly in Row 11 phase 1) so users can set a
  /// distinct ringtone in Android Settings.
  ///
  /// [contactName] is the advertised display name; [pubKeyHex] is the
  /// full 64-char hex pubkey; [advTypeLabel] is the localised type
  /// string (chat node / repeater / room / sensor) or null when the
  /// advert was a minimal 0x80 ping without type info.
  ///
  /// Rate limiting is enforced at the call site
  /// (`MeshCoreNotificationRateLimiter`), not here, so this method is
  /// safe to call freely and the gating policy lives in one place.
  /// Look up the user's chosen ringtone for a MeshCore notification
  /// channel and convert it to a cached WAV file. Returns null when
  /// no customisation is set (caller falls through to the system
  /// default channel sound). Android per-notification sound is
  /// ignored on API 26+ when the channel exists, so this only feeds
  /// the iOS DarwinNotificationDetails - matches the pattern used by
  /// the automations engine for per-notification overrides.
  Future<String?> _resolveMeshCoreChannelSound(String channelId) async {
    try {
      final rtttl = await readMeshCoreRingtoneForChannel(channelId);
      if (rtttl == null || rtttl.isEmpty) return null;
      return await NotificationSoundService.instance.prepareSoundFromRtttl(
        rtttl,
      );
    } catch (e) {
      AppLogging.notifications(
        'Failed to resolve MeshCore channel sound '
        'channel=$channelId reason=${e.runtimeType}',
      );
      return null;
    }
  }

  Future<void> showMeshCoreAdvertNotification({
    required String contactName,
    required String pubKeyHex,
    String? advTypeLabel,
  }) async {
    if (!_initialized) {
      AppLogging.notifications(
        'NotificationService not initialized, skipping MeshCore advert',
      );
      return;
    }
    final customSound = await _resolveMeshCoreChannelSound(
      MeshCoreRingtoneChannel.adverts,
    );
    final androidDetails = AndroidNotificationDetails(
      'meshcore_adverts',
      'MeshCore Adverts', // lint-allow: hardcoded-string
      channelDescription: _l10n.meshcoreNotificationChannelAdvertsDescription,
      // Adverts are background-class signals: discovery context, not a
      // direct user-addressed message. `defaultImportance` matches the
      // channel registration in Row 11 phase 1.
      importance: Importance.defaultImportance,
      priority: Priority.defaultPriority,
      icon: '@mipmap/ic_launcher',
      groupKey: 'mesh_adverts',
    );
    final iosDetails = DarwinNotificationDetails(
      presentAlert: true,
      presentBadge: false,
      // Play the sound only when the user has explicitly chosen one
      // for this channel. Default remains silent (matches the prior
      // behaviour for background-class signals).
      presentSound: customSound != null,
      sound: customSound,
    );
    final notificationDetails = NotificationDetails(
      android: androidDetails,
      iOS: iosDetails,
      macOS: iosDetails,
    );
    final shortCode = pubKeyHex.length >= 8
        ? pubKeyHex.substring(0, 8).toUpperCase()
        : pubKeyHex.toUpperCase();
    // Notification id derived from first 4 bytes of pubkey + 4M offset
    // so notifications from the same peer coalesce, and the 4M base
    // keeps clear of the DM (3M+) and channel (2.5M+) ranges.
    final keyBytes = pubKeyHex.length >= 8
        ? int.tryParse(pubKeyHex.substring(0, 8), radix: 16) ?? 0
        : 0;
    final notificationId = (keyBytes & 0x7FFFFFFF) ~/ 16 + 4000000;
    final body = advTypeLabel == null || advTypeLabel.isEmpty
        ? ''
        : _l10n.notificationMeshCoreAdvertBody(advTypeLabel);
    try {
      await _notifications.show(
        id: notificationId,
        title: _l10n.notificationMeshCoreAdvertTitle(contactName, shortCode),
        body: body,
        notificationDetails: notificationDetails,
        payload: 'meshcore-advert:$pubKeyHex',
      );
      AppLogging.notifications(
        'Showed MeshCore advert notification: $contactName ($shortCode)',
      );
    } catch (e) {
      AppLogging.notifications(
        'Error showing MeshCore advert notification: $e',
      );
      rethrow;
    }
  }

  /// Row 11.c: surface a single batch-summary notification that rolls up
  /// every advert suppressed by the per-event rate limiter during the
  /// last cooldown window. Fires on the dedicated `meshcore_batch_summary`
  /// channel (registered in Row 11 phase 1) so users can give it a
  /// distinct ringtone via Android Settings.
  ///
  /// [peerNames] is in arrival order. The body lists up to three names
  /// then truncates with "and N more" when needed so the lock-screen
  /// banner stays scannable.
  Future<void> showMeshCoreAdvertBatchSummaryNotification({
    required int peerCount,
    required List<String> peerNames,
  }) async {
    if (!_initialized) {
      AppLogging.notifications(
        'NotificationService not initialized, '
        'skipping MeshCore advert batch summary',
      );
      return;
    }
    final customSound = await _resolveMeshCoreChannelSound(
      MeshCoreRingtoneChannel.batchSummary,
    );
    final androidDetails = AndroidNotificationDetails(
      'meshcore_batch_summary',
      'MeshCore Activity Summary', // lint-allow: hardcoded-string
      channelDescription:
          _l10n.meshcoreNotificationChannelBatchSummaryDescription,
      importance: Importance.defaultImportance,
      priority: Priority.defaultPriority,
      icon: '@mipmap/ic_launcher',
      groupKey: 'mesh_advert_summary',
    );
    final iosDetails = DarwinNotificationDetails(
      presentAlert: true,
      presentBadge: false,
      presentSound: customSound != null,
      sound: customSound,
    );
    final notificationDetails = NotificationDetails(
      android: androidDetails,
      iOS: iosDetails,
      macOS: iosDetails,
    );
    // Single stable id for the summary channel so subsequent summaries
    // replace the in-tray entry rather than stacking.
    const notificationId = 5000000;
    final title = _l10n.notificationMeshCoreAdvertBatchTitle(peerCount);
    final body = _composeBatchSummaryBody(peerNames);
    try {
      await _notifications.show(
        id: notificationId,
        title: title,
        body: body,
        notificationDetails: notificationDetails,
        payload: 'meshcore-advert-summary:$peerCount',
      );
      AppLogging.notifications(
        'Showed MeshCore advert batch summary: count=$peerCount',
      );
    } catch (e) {
      AppLogging.notifications(
        'Error showing MeshCore advert batch summary: $e',
      );
      rethrow;
    }
  }

  String _composeBatchSummaryBody(List<String> peerNames) {
    if (peerNames.isEmpty) return '';
    if (peerNames.length <= 3) return peerNames.join(', ');
    final head = peerNames.take(3).join(', ');
    final remaining = peerNames.length - 3;
    return _l10n.notificationMeshCoreAdvertBatchBody(head, remaining);
  }

  /// Cancel all notifications
  Future<void> cancelAll() async {
    await _notifications.cancelAll();
  }

  /// Native method channel used to reset the iOS/macOS app icon badge count.
  ///
  /// [flutter_local_notifications]' [cancelAll] removes delivered notifications
  /// from the notification centre but does NOT reset
  /// [UIApplication.applicationIconBadgeNumber] (iOS) or the dock-tile badge
  /// (macOS). Setting the badge to 0 requires an explicit native call, which
  /// is wired up in AppDelegate.swift on both platforms.
  static const _badgeChannel = MethodChannel('socialmesh/badge');

  /// Clear the app icon badge.
  ///
  /// Cancels all delivered local notifications (removing them from the system
  /// tray) and then calls the native [_badgeChannel] to set the badge count
  /// to 0. The native call is necessary because [UIApplication
  /// .applicationIconBadgeNumber] is a separate counter from the notification
  /// centre - [cancelAll] alone does not reset it.
  Future<void> clearBadge() async {
    if (!_initialized) return;
    _badgeCounter.reset();
    await _notifications.cancelAll();
    if (Platform.isIOS || Platform.isMacOS) {
      try {
        await _badgeChannel.invokeMethod<void>('clearBadge');
      } catch (e) {
        AppLogging.notifications('clearBadge channel error: $e');
      }
    }
    AppLogging.notifications('Badge cleared');
  }

  /// Set the app icon badge to [count] (unread-message total).
  ///
  /// Idempotent last-write-wins: called with the authoritative provider
  /// total when the app backgrounds, and with the bumped counter value as
  /// message notifications post while backgrounded. iOS/macOS go through
  /// the native [_badgeChannel]; Android launchers read the per-channel
  /// notification `number` instead, so no channel call is needed there.
  Future<void> setAppBadgeCount(int count) async {
    if (!_initialized) return;
    final clamped = _badgeCounter.set(count);
    if (Platform.isIOS || Platform.isMacOS) {
      try {
        await _badgeChannel.invokeMethod<void>('setBadge', {'count': clamped});
      } catch (e) {
        AppLogging.notifications('setBadge channel error: $e');
      }
    }
    AppLogging.notifications('Badge set to $clamped');
  }

  /// Cancel notification by ID
  Future<void> cancel(int id) async {
    await _notifications.cancel(id: id);
  }

  // ============================================================
  // BATCHED NOTIFICATIONS - For handling notification floods
  // ============================================================

  /// Show a batched summary for multiple messages
  /// Groups by sender for DMs, or by channel for channel messages
  Future<void> showBatchedMessagesNotification({
    required List<PendingMessageNotification> messages,
    bool playSound = true,
    bool vibrate = true,
  }) async {
    if (!_initialized || messages.isEmpty) return;

    // Separate DMs and channel messages
    final dms = messages.where((m) => !m.isChannelMessage).toList();
    final channelMsgs = messages.where((m) => m.isChannelMessage).toList();

    // Show DM summary if any
    if (dms.isNotEmpty) {
      await _showBatchedDMNotification(dms, playSound, vibrate);
    }

    // Show channel message summary if any
    if (channelMsgs.isNotEmpty) {
      await _showBatchedChannelNotification(channelMsgs, playSound, vibrate);
    }
  }

  Future<void> _showBatchedDMNotification(
    List<PendingMessageNotification> dms,
    bool playSound,
    bool vibrate,
  ) async {
    // Group by sender
    final bySender = <int, List<PendingMessageNotification>>{};
    for (final dm in dms) {
      bySender.putIfAbsent(dm.fromNodeNum, () => []).add(dm);
    }

    final senderCount = bySender.length;
    final messageCount = dms.length;

    String title;
    String body;

    if (senderCount == 1) {
      // All from one person
      final sender = dms.first;
      title = '$messageCount messages from ${sender.senderName}';
      body = dms.map((m) => m.message).take(3).join(', ');
      if (messageCount > 3) body += ' …';
    } else {
      // Multiple senders
      title = '$messageCount new messages';
      body =
          'From $senderCount people: ${bySender.values.map((msgs) => msgs.first.senderName).take(3).join(', ')}';
      if (senderCount > 3) body += '…';
    }

    // Unread badge: the batch carries one unread message per entry.
    final newBadge = _badgeCounter.value + messageCount;

    final androidDetails = AndroidNotificationDetails(
      'direct_messages',
      'Direct Messages', // lint-allow: hardcoded-string
      channelDescription: _l10n.notificationChannelDirectMessages,
      importance: Importance.high,
      priority: Priority.high,
      icon: '@mipmap/ic_launcher',
      groupKey: 'mesh_direct_messages',
      playSound: playSound,
      enableVibration: vibrate,
      number: newBadge,
    );

    final iosDetails = DarwinNotificationDetails(
      presentAlert: true,
      presentBadge: true,
      presentSound: playSound,
      // Badge rides in the payload; a post-show channel call may never run
      // while the app is backgrounded.
      badgeNumber: newBadge,
    );

    await _notifications.show(
      id: 3000001, // Fixed ID for batched DM notifications
      title: title,
      body: body,
      notificationDetails: NotificationDetails(
        android: androidDetails,
        iOS: iosDetails,
        macOS: iosDetails,
      ),
      payload: 'batched_dm',
    );
    await setAppBadgeCount(newBadge);

    AppLogging.notifications(
      'Showed batched DM notification: $messageCount messages from $senderCount senders',
    );
  }

  Future<void> _showBatchedChannelNotification(
    List<PendingMessageNotification> channelMsgs,
    bool playSound,
    bool vibrate,
  ) async {
    // Group by channel
    final byChannel = <int, List<PendingMessageNotification>>{};
    for (final msg in channelMsgs) {
      byChannel.putIfAbsent(msg.channelIndex!, () => []).add(msg);
    }

    final channelCount = byChannel.length;
    final messageCount = channelMsgs.length;

    String title;
    String body;

    if (channelCount == 1) {
      // All from one channel
      final first = channelMsgs.first;
      title = '$messageCount messages in ${first.channelName ?? 'Channel'}';
      // Group by sender within channel
      final bySender = <int, List<PendingMessageNotification>>{};
      for (final msg in channelMsgs) {
        bySender.putIfAbsent(msg.fromNodeNum, () => []).add(msg);
      }
      body = 'From ${bySender.length} people';
    } else {
      // Multiple channels
      title = '$messageCount new channel messages';
      final channelNames = byChannel.values
          .map(
            (msgs) =>
                msgs.first.channelName ?? 'Channel ${msgs.first.channelIndex}', // lint-allow: hardcoded-string
          )
          .take(3)
          .join(', ');
      body = 'In $channelCount channels: $channelNames';
      if (channelCount > 3) body += '…';
    }

    // Unread badge: the batch carries one unread message per entry.
    final newBadge = _badgeCounter.value + messageCount;

    final androidDetails = AndroidNotificationDetails(
      'channel_messages',
      'Channel Messages', // lint-allow: hardcoded-string
      channelDescription: _l10n.notificationChannelMessages,
      importance: Importance.high,
      priority: Priority.high,
      icon: '@mipmap/ic_launcher',
      groupKey: 'mesh_channel_messages',
      playSound: playSound,
      enableVibration: vibrate,
      number: newBadge,
    );

    final iosDetails = DarwinNotificationDetails(
      presentAlert: true,
      presentBadge: true,
      presentSound: playSound,
      // Badge rides in the payload; a post-show channel call may never run
      // while the app is backgrounded.
      badgeNumber: newBadge,
    );

    await _notifications.show(
      id: 3000002, // Fixed ID for batched channel notifications
      title: title,
      body: body,
      notificationDetails: NotificationDetails(
        android: androidDetails,
        iOS: iosDetails,
        macOS: iosDetails,
      ),
      payload: 'batched_channel',
    );
    await setAppBadgeCount(newBadge);

    AppLogging.notifications(
      'Showed batched channel notification: $messageCount messages in $channelCount channels',
    );
  }

  /// Show a batched summary for multiple new nodes
  Future<void> showBatchedNodesNotification({
    required List<PendingNodeNotification> nodes,
    bool playSound = true,
    bool vibrate = true,
  }) async {
    if (!_initialized || nodes.isEmpty) return;

    final nodeCount = nodes.length;

    String title;
    String body;

    if (nodeCount == 1) {
      // Single node - show regular notification
      await showNewNodeNotification(
        nodes.first.node,
        playSound: playSound,
        vibrate: vibrate,
      );
      return;
    }

    // Multiple nodes - show summary
    title = _l10n.notificationBatchedNodesTitle(nodeCount);
    final nodeNames = nodes.take(3).map((n) => n.node.displayName).join(', ');
    body = nodeNames + (nodeCount > 3 ? '…' : '');

    final androidDetails = AndroidNotificationDetails(
      'new_nodes',
      'New Nodes', // lint-allow: hardcoded-string
      channelDescription: _l10n.notificationChannelNodeDiscovery,
      importance: Importance.high,
      priority: Priority.high,
      icon: '@mipmap/ic_launcher',
      groupKey: 'mesh_nodes',
      playSound: playSound,
      enableVibration: vibrate,
    );

    final iosDetails = DarwinNotificationDetails(
      presentAlert: true,
      presentBadge: true,
      presentSound: playSound,
    );

    try {
      await _notifications.show(
        id: 3000003, // Fixed ID for batched node notifications
        title: title,
        body: body,
        notificationDetails: NotificationDetails(
          android: androidDetails,
          iOS: iosDetails,
          macOS: iosDetails,
        ),
        payload: 'batched_nodes',
      );

      AppLogging.notifications(
        'Showed batched node notification: $nodeCount nodes',
      );
    } catch (e) {
      AppLogging.notifications('Failed to show batched node notification: $e');
    }
  }

  /// Fixed notification ID for admin bug report notifications
  static const int _bugReportNotificationId = 3000004;

  /// Show notification for a new bug report (admin only)
  Future<void> showNewBugReportNotification({
    required String reportId,
    required String description,
    String? email,
    bool playSound = true,
    bool vibrate = true,
  }) async {
    if (!_initialized) {
      AppLogging.notifications(
        'NotificationService not initialized, skipping bug report notification',
      );
      return;
    }

    final androidDetails = AndroidNotificationDetails(
      'admin_bug_reports',
      'Bug Reports', // lint-allow: hardcoded-string
      channelDescription: 'Notifications for new user bug reports (admin only)', // lint-allow: hardcoded-string
      importance: Importance.high,
      priority: Priority.high,
      icon: '@mipmap/ic_launcher',
      groupKey: 'admin_bug_reports',
      playSound: playSound,
      enableVibration: vibrate,
      color: const Color(0xFFE91E63),
    );

    final iosDetails = DarwinNotificationDetails(
      presentAlert: true,
      presentBadge: true,
      presentSound: playSound,
    );

    final notificationDetails = NotificationDetails(
      android: androidDetails,
      iOS: iosDetails,
      macOS: iosDetails,
    );

    // Truncate description for notification body
    final truncated = safeSubstring(description, 120);

    final subtitle = email != null && email.isNotEmpty
        ? 'From: $email' // lint-allow: hardcoded-string
        : 'Anonymous report';

    await _notifications.show(
      id: _bugReportNotificationId,
      title: '🐛 New Bug Report', // lint-allow: hardcoded-string
      body: '$subtitle\n$truncated', // lint-allow: hardcoded-string
      notificationDetails: notificationDetails,
      payload: 'bug_report|$reportId',
    );

    AppLogging.notifications(
      'Showed bug report notification for report: $reportId',
    );
  }

  // ============================================================
  // SIP (SocialMesh Interchange Protocol) NOTIFICATIONS
  // ============================================================

  /// Show notification for an incoming SIP ephemeral DM message.
  ///
  /// The notification names the sender only. [message] is never shown:
  /// Handshake message content stays inside the app.
  Future<void> showSipDmNotification({
    required String peerName,
    required String message,
    required int sessionTag,
    bool playSound = true,
    bool vibrate = true,
  }) async {
    if (!_initialized) return;
    if (isHandshakeNotificationMuted(sessionTag: sessionTag)) {
      AppLogging.notifications('Handshake message notification muted');
      return;
    }

    final androidDetails = AndroidNotificationDetails(
      'sip_messages',
      _l10n.notificationChannelHandshakeMessages,
      channelDescription: _l10n.notificationChannelSipMessages,
      importance: Importance.high,
      priority: Priority.high,
      icon: '@mipmap/ic_launcher',
      groupKey: 'sip_dm_messages',
      playSound: playSound,
      enableVibration: vibrate,
      color: AccentColors.green,
    );

    final iosDetails = DarwinNotificationDetails(
      presentAlert: true,
      presentBadge: true,
      presentSound: playSound,
      threadIdentifier: 'sip_dm_messages',
    );

    final notificationDetails = NotificationDetails(
      android: androidDetails,
      iOS: iosDetails,
      macOS: iosDetails,
    );

    // Use session tag modulo to keep ID within 32-bit signed int range.
    // Offset by 4000000 to avoid collision with other notification IDs.
    final notificationId = (sessionTag.abs() % 1000000) + 4000000;

    await _notifications.show(
      id: notificationId,
      title: _l10n.notificationSipDmTitle(peerName),
      body: _l10n.notificationHandshakeMessageBody,
      notificationDetails: notificationDetails,
      payload: 'sip_dm:$sessionTag',
    );

    AppLogging.notifications('Showed SIP DM notification from: $peerName');
  }

  /// Show notification when a SIP handshake completes and a DM session
  /// is established.
  Future<void> showSipHandshakeCompleteNotification({
    required String peerName,
    required int peerNodeId,
    bool playSound = true,
    bool vibrate = true,
  }) async {
    if (!_initialized) return;
    if (isHandshakeNotificationMuted(peerNodeId: peerNodeId)) return;

    final androidDetails = AndroidNotificationDetails(
      'sip_handshakes',
      _l10n.notificationChannelHandshakeRequests,
      channelDescription: _l10n.notificationChannelSipHandshake,
      importance: Importance.defaultImportance,
      priority: Priority.defaultPriority,
      icon: '@mipmap/ic_launcher',
      groupKey: 'sip_handshakes',
      playSound: playSound,
      enableVibration: vibrate,
      color: AccentColors.green,
    );

    final iosDetails = DarwinNotificationDetails(
      presentAlert: true,
      presentBadge: true,
      presentSound: playSound,
      sound: playSound ? 'sip_handshake_accepted.caf' : null,
      threadIdentifier: 'sip_handshakes',
    );

    final notificationDetails = NotificationDetails(
      android: androidDetails,
      iOS: iosDetails,
      macOS: iosDetails,
    );

    final notificationId = (peerNodeId.abs() % 1000000) + 5000000;

    await _notifications.show(
      id: notificationId,
      title: _l10n.notificationSipHandshakeTitle,
      body: _l10n.notificationSipHandshakeBody(peerName),
      notificationDetails: notificationDetails,
      payload: 'sip_handshake:$peerNodeId',
    );

    AppLogging.notifications(
      'Showed SIP handshake notification for: $peerName',
    );
  }

  /// Show notification when an incoming SIP handshake request (HS_HELLO)
  /// is received from a remote peer.
  Future<void> showSipHandshakeRequestNotification({
    required String peerName,
    required int peerNodeId,
    bool playSound = true,
    bool vibrate = true,
  }) async {
    if (!_initialized) return;
    if (isHandshakeNotificationMuted(peerNodeId: peerNodeId)) return;

    final androidDetails = AndroidNotificationDetails(
      'sip_handshakes',
      _l10n.notificationChannelHandshakeRequests,
      channelDescription: _l10n.notificationChannelSipHandshake,
      importance: Importance.high,
      priority: Priority.high,
      icon: '@mipmap/ic_launcher',
      groupKey: 'sip_handshakes',
      playSound: playSound,
      enableVibration: vibrate,
      color: AccentColors.green,
    );

    final iosDetails = DarwinNotificationDetails(
      presentAlert: true,
      presentBadge: true,
      presentSound: playSound,
      sound: playSound ? 'sip_handshake_request.caf' : null,
      threadIdentifier: 'sip_handshakes',
    );

    final notificationDetails = NotificationDetails(
      android: androidDetails,
      iOS: iosDetails,
      macOS: iosDetails,
    );

    final notificationId = (peerNodeId.abs() % 1000000) + 6000000;

    await _notifications.show(
      id: notificationId,
      title: _l10n.notificationSipHandshakeRequestTitle,
      body: _l10n.notificationSipHandshakeRequestBody(peerName),
      notificationDetails: notificationDetails,
      payload: 'sip_handshake_request:$peerNodeId',
    );

    AppLogging.notifications(
      'Showed SIP handshake request notification from: $peerName',
    );
  }

  /// Show a calm, generic notification for a trusted inbound Help Request.
  ///
  /// Privacy: the copy is intentionally generic -- it carries NO peer name,
  /// message body, or coordinates. Callers MUST only invoke this for events
  /// that have already passed the Handshake-trust gate and been stored (see the
  /// Incident Mode inbound wiring). The notification id is stable per incident
  /// so the OS de-dupes re-shows. Tap opens the app; deep-linking to the
  /// specific incident is a documented follow-up.
  /// Tap payload for a Help Request notification. Carries ONLY the routing
  /// type and the incident id (safe metadata) -- never a peer name, message
  /// body, or coordinates. Format: `incident_help_request:<incidentId>`.
  static String incidentHelpPayload(int incidentId) =>
      'incident_help_request:$incidentId';

  Future<void> showIncidentHelpRequestNotification({
    required int incidentId,
  }) async {
    if (!_initialized) return;

    final androidDetails = AndroidNotificationDetails(
      'incident_help',
      'Help Requests', // lint-allow: hardcoded-string
      channelDescription: _l10n.notificationChannelIncidentHelp,
      importance: Importance.high,
      priority: Priority.high,
      icon: '@mipmap/ic_launcher',
      groupKey: 'incident_help',
      color: AccentColors.red,
    );

    final iosDetails = const DarwinNotificationDetails(
      presentAlert: true,
      presentBadge: true,
      presentSound: true,
      threadIdentifier: 'incident_help',
    );

    final notificationDetails = NotificationDetails(
      android: androidDetails,
      iOS: iosDetails,
      macOS: iosDetails,
    );

    await _notifications.show(
      id: (incidentId.abs() % 1000000) + 7000000,
      title: _l10n.notificationIncidentHelpRequestTitle,
      body: _l10n.notificationIncidentHelpRequestBody,
      notificationDetails: notificationDetails,
      payload: incidentHelpPayload(incidentId),
    );

    AppLogging.incidents(
      'Showed help request notification for incident '
      '$incidentId', // lint-allow: hardcoded-string
    );
  }

  /// Show notification when a peer declines our SIP handshake request.
  Future<void> showSipHandshakeDeclinedNotification({
    required String peerName,
    required int peerNodeId,
  }) async {
    if (!_initialized) return;
    if (isHandshakeNotificationMuted(peerNodeId: peerNodeId)) return;
    if (_shouldSuppressForDedupe('sip_handshake_declined', peerNodeId)) {
      return;
    }

    final androidDetails = AndroidNotificationDetails(
      'sip_handshakes',
      _l10n.notificationChannelHandshakeRequests,
      channelDescription: _l10n.notificationChannelSipHandshake,
      importance: Importance.defaultImportance,
      priority: Priority.defaultPriority,
      icon: '@mipmap/ic_launcher',
      groupKey: 'sip_handshakes',
      playSound: true,
      enableVibration: false,
      color: AccentColors.red,
    );

    final iosDetails = const DarwinNotificationDetails(
      presentAlert: true,
      presentBadge: false,
      presentSound: true,
      sound: 'sip_handshake_declined.caf',
      threadIdentifier: 'sip_handshakes',
    );

    final notificationDetails = NotificationDetails(
      android: androidDetails,
      iOS: iosDetails,
      macOS: iosDetails,
    );

    final notificationId = (peerNodeId.abs() % 1000000) + 7000000;

    await _notifications.show(
      id: notificationId,
      title: _l10n.notificationSipHandshakeDeclinedTitle,
      body: _l10n.notificationSipHandshakeDeclinedBody(peerName),
      notificationDetails: notificationDetails,
      payload: 'sip_handshake_declined:$peerNodeId',
    );

    AppLogging.notifications(
      'Showed SIP handshake declined notification from: $peerName',
    );
  }

  // Show notification when a new SIP peer is discovered nearby.
  // Fires on the `sip_discovery` channel. Intended to run in the
  // background so the user knows to open the Handshake screen and connect.
  Future<void> showSipPeerFoundNotification({required int peerNodeId}) async {
    if (!_initialized) return;
    if (_shouldSuppressForDedupe('sip_peer_found', peerNodeId)) return;

    // Pick the right copy based on which feature subsystems the
    // operator has enabled in .env. SIP_ENABLED is implicitly true
    // whenever HANDSHAKE_ENABLED or MESH_CANVAS_ENABLED is on
    // (see AppFeatureFlags.isSipEnabled), so this notification can
    // fire for a MeshCanvas-only build where the old "open Handshake"
    // wording would be misleading. With neither feature enabled we
    // also have no surface to direct the user to, so suppress.
    final body = selectPeerFoundBody(
      handshakeEnabled: AppFeatureFlags.isHandshakeEnabled,
      meshCanvasEnabled: AppFeatureFlags.isMeshCanvasEnabled,
      l10n: _l10n,
    );
    if (body == null) return;

    final androidDetails = AndroidNotificationDetails(
      'sip_discovery',
      'Peer Discovery', // lint-allow: hardcoded-string
      channelDescription: _l10n.notificationChannelSipDiscovery,
      importance: Importance.high,
      priority: Priority.high,
      icon: '@mipmap/ic_launcher',
      groupKey: 'sip_discovery',
      playSound: false,
      enableVibration: false,
      color: AccentColors.teal,
    );

    final iosDetails = DarwinNotificationDetails(
      presentAlert: true,
      presentBadge: true,
      presentSound: false,
      threadIdentifier: 'sip_discovery',
    );

    final notificationDetails = NotificationDetails(
      android: androidDetails,
      iOS: iosDetails,
      macOS: iosDetails,
    );

    final notificationId = (peerNodeId.abs() % 1000000) + 8000000;

    await _notifications.show(
      id: notificationId,
      title: _l10n.notificationSipPeerFoundTitle,
      body: body,
      notificationDetails: notificationDetails,
      payload: 'sip_peer_found:$peerNodeId',
    );

    AppLogging.notifications(
      'Showed SIP peer found notification for: $peerNodeId',
    );
  }

  /// Local notification fired when an inbound SIP Play move from the
  /// opponent transitions the local side into the active player.
  /// Suppresses retransmits via the standard 30 s per-(event, peer)
  /// dedupe window so multi-path mesh duplicates of the same move
  /// don't fire two notifications.
  ///
  /// `gameTypeCode` is the wire byte from
  /// [SipPlayConstants]/SipPlayGameType. Unknown codes (forward-compat
  /// reserved values) render the unknown-game body so we still tell
  /// the user they have a turn pending. Tapping the notification
  /// brings the app forward; deep-linking into the specific game's
  /// instance is a follow-up if/when payload routing supports it.
  Future<void> showSipPlayTurnNotification({
    required int peerNodeId,
    required int gameTypeCode,
  }) async {
    if (!_initialized) return;
    if (isHandshakeNotificationMuted(peerNodeId: peerNodeId)) return;
    if (_shouldSuppressForDedupe('sip_play_turn', peerNodeId)) return;

    final game = SipPlayGameType.fromCode(gameTypeCode);
    final body = switch (game) {
      SipPlayGameType.ticTacToe => _l10n.notificationSipPlayTurnBody(
        _l10n.sipPlayGameNameTicTacToe,
      ),
      SipPlayGameType.connectFour => _l10n.notificationSipPlayTurnBody(
        _l10n.sipPlayGameNameConnectFour,
      ),
      null => _l10n.notificationSipPlayTurnBodyUnknownGame,
    };

    final androidDetails = AndroidNotificationDetails(
      'sip_play_turn',
      'Game Turns', // lint-allow: hardcoded-string
      channelDescription: _l10n.notificationChannelSipPlay,
      importance: Importance.high,
      priority: Priority.high,
      icon: '@mipmap/ic_launcher',
      groupKey: 'sip_play_turn',
      // Quiet by default - same posture as peer-found / handshake-
      // request notifications. Users opt into game-turn pings via
      // system Settings; the SFX is the in-app cue.
      playSound: false,
      enableVibration: false,
      color: AccentColors.purple,
    );

    final iosDetails = DarwinNotificationDetails(
      presentAlert: true,
      presentBadge: true,
      presentSound: false,
      threadIdentifier: 'sip_play_turn',
    );

    final notificationDetails = NotificationDetails(
      android: androidDetails,
      iOS: iosDetails,
      macOS: iosDetails,
    );

    // Notification id namespace: 8_000_000..8_999_999 is SIP peer
    // found; use 7_000_000..7_999_999 for SIP Play turns to keep
    // them distinct (so a peer-found and turn-notification for the
    // same node don't replace each other).
    final notificationId = (peerNodeId.abs() % 1000000) + 7000000;

    await _notifications.show(
      id: notificationId,
      title: _l10n.notificationSipPlayTurnTitle,
      body: body,
      notificationDetails: notificationDetails,
      payload: 'sip_play_turn:$peerNodeId:$gameTypeCode',
    );

    AppLogging.notifications(
      'Showed SIP Play turn notification for: peer=0x'
      '${peerNodeId.toRadixString(16)} gameType=0x'
      '${gameTypeCode.toRadixString(16)}',
    );
  }
}
