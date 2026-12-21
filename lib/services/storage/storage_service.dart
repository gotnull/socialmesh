// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)
import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';

import '../../core/logging.dart';
import '../../core/radio_scope.dart';
import '../../core/secure_storage_options.dart';
import '../../models/mesh_models.dart';
import '../../models/canned_response.dart';
import '../../models/tapback.dart';
import '../../utils/text_sanitizer.dart';
import '../../utils/location_privacy.dart';
import 'database_key_service.dart';
import 'encrypted_database.dart';
import 'message_database.dart';

/// Secure storage service for sensitive data
class SecureStorageService {
  final FlutterSecureStorage _storage;

  SecureStorageService()
    : _storage = const FlutterSecureStorage(
        aOptions: kSecureStorageAndroidOptions,
      );

  /// Store channel key
  Future<void> storeChannelKey(String name, List<int> key) async {
    try {
      final keyString = base64Encode(key);
      await _storage.write(key: 'channel_$name', value: keyString);
      AppLogging.debug('Stored channel key: $name');
    } catch (e) {
      AppLogging.storage('Error storing channel key: $e');
      rethrow;
    }
  }

  /// Retrieve channel key
  Future<List<int>?> getChannelKey(String name) async {
    try {
      final keyString = await _storage.read(key: 'channel_$name');
      if (keyString == null) return null;

      return base64Decode(keyString);
    } catch (e) {
      AppLogging.storage('Error retrieving channel key: $e');
      return null;
    }
  }

  /// Delete channel key
  Future<void> deleteChannelKey(String name) async {
    try {
      await _storage.delete(key: 'channel_$name');
      AppLogging.debug('Deleted channel key: $name');
    } catch (e) {
      AppLogging.storage('Error deleting channel key: $e');
    }
  }

  /// Get all channel keys
  Future<Map<String, List<int>>> getAllChannelKeys() async {
    try {
      final all = await _storage.readAll();
      final keys = <String, List<int>>{};

      for (final entry in all.entries) {
        if (entry.key.startsWith('channel_')) {
          final name = entry.key.substring(8); // Remove 'channel_' prefix
          keys[name] = base64Decode(entry.value);
        }
      }

      return keys;
    } catch (e) {
      AppLogging.storage('Error getting all channel keys: $e');
      return {};
    }
  }

  static String _meshCoreRoomPasswordKey(String roomPubKeyHex) =>
      'meshcore_room_pw_$roomPubKeyHex';

  /// The password remembered for a MeshCore room server, or null. An
  /// empty string is a remembered open room.
  Future<String?> getMeshCoreRoomPassword(String roomPubKeyHex) async {
    try {
      return await _storage.read(key: _meshCoreRoomPasswordKey(roomPubKeyHex));
    } catch (e) {
      AppLogging.storage('Error reading room password: $e');
      return null;
    }
  }

  /// Returns false when the keychain write failed.
  Future<bool> storeMeshCoreRoomPassword(
    String roomPubKeyHex,
    String password,
  ) async {
    try {
      await _storage.write(
        key: _meshCoreRoomPasswordKey(roomPubKeyHex),
        value: password,
      );
      return true;
    } catch (e) {
      AppLogging.storage('Error storing room password: $e');
      return false;
    }
  }

  /// Returns false when the keychain delete failed.
  Future<bool> deleteMeshCoreRoomPassword(String roomPubKeyHex) async {
    try {
      await _storage.delete(key: _meshCoreRoomPasswordKey(roomPubKeyHex));
      return true;
    } catch (e) {
      AppLogging.storage('Error deleting room password: $e');
      return false;
    }
  }

  /// Clear all data, except the database key: the encrypted databases
  /// survive this clear and must still open on the next launch.
  Future<void> clearAll() async {
    try {
      await DatabaseKeyService.instance.preserveKeyAcross(_storage.deleteAll);
      AppLogging.storage('Cleared all secure storage');
    } catch (e) {
      AppLogging.storage('Error clearing storage: $e');
    }
  }
}

/// Preference key for storing offline map tiles on the removable SD card.
/// Public because OfflineTileCache resolves it at boot, before providers
/// (and therefore SettingsService) are available.
const String offlineMapStorageOnSdCardKey = 'offline_map_storage_on_sd_card';

/// Settings storage service
class SettingsService {
  SharedPreferences? _prefs;

  SettingsService();

  /// Initialize the service
  Future<void> init() async {
    _prefs = await SharedPreferences.getInstance();
    await _migrateNotificationSettingsV2();
    await _migrateChannelsViewMode();
  }

  /// One-time migration: snapshot the legacy shared Messages view-mode key
  /// into the Channels-specific key. Contacts and Channels persist their
  /// view density independently; seeding must happen exactly once so a
  /// later Contacts toggle does not leak into Channels through the
  /// fallback read.
  Future<void> _migrateChannelsViewMode() async {
    if (_preferences.getInt('channels_view_mode_index') != null) return;
    await _preferences.setInt(
      'channels_view_mode_index',
      messagesViewModeIndex,
    );
  }

  /// One-time migration: consolidate background-specific notification toggles
  /// into the global toggles. Prior to this migration, the Background
  /// Connection screen had separate `bg_notify_messages` and
  /// `bg_notify_channels` keys that acted as extra gates on background
  /// notifications. These have been removed; the global keys now control
  /// both foreground and background notification delivery.
  ///
  /// If a user had explicitly disabled a background toggle while the global
  /// toggle was still on, we disable the global toggle to preserve intent.
  Future<void> _migrateNotificationSettingsV2() async {
    const migrationKey = 'notification_settings_v2_migrated';
    if (_prefs!.getBool(migrationKey) == true) return;

    // bg_notify_messages (background DM toggle) → dm_notifications_enabled
    final bgDm = _prefs!.getBool('bg_notify_messages');
    if (bgDm == false) {
      final globalDm = _prefs!.getBool('dm_notifications_enabled') ?? true;
      if (globalDm) {
        await _prefs!.setBool('dm_notifications_enabled', false);
      }
    }

    // bg_notify_channels (background channel toggle) → channel_notifications_enabled
    final bgChannel = _prefs!.getBool('bg_notify_channels');
    if (bgChannel == false) {
      final globalChannel =
          _prefs!.getBool('channel_notifications_enabled') ?? true;
      if (globalChannel) {
        await _prefs!.setBool('channel_notifications_enabled', false);
      }
    }

    await _prefs!.setBool(migrationKey, true);
  }

  SharedPreferences get _preferences {
    if (_prefs == null) {
      throw Exception('SettingsService not initialized');
    }
    return _prefs!;
  }

  /// Public access to SharedPreferences for providers that need direct access
  SharedPreferences get prefs => _preferences;

  /// Reload preferences from disk to avoid stale reads.
  Future<void> reload() async {
    await _preferences.reload();
  }

  // Last connected device
  Future<void> setLastDevice(
    String deviceId,
    String deviceType, {
    String? deviceName,
    String? protocol,
  }) async {
    await _preferences.setString('last_device_id', deviceId);
    await _preferences.setString('last_device_type', deviceType);
    if (deviceName != null) {
      await _preferences.setString('last_device_name', deviceName);
    }
    if (protocol != null) {
      await _preferences.setString('last_device_protocol', protocol);
    }
  }

  /// Remove all saved device identifiers so we forget the pairing.
  Future<void> clearLastDevice() async {
    await _preferences.remove('last_device_id');
    await _preferences.remove('last_device_type');
    await _preferences.remove('last_device_name');
    await _preferences.remove('last_device_protocol');
  }

  String? get lastDeviceId => _preferences.getString('last_device_id');
  String? get lastDeviceType => _preferences.getString('last_device_type');
  String? get lastDeviceName => _preferences.getString('last_device_name');

  /// Returns 'meshtastic', 'meshcore', or null (defaults to meshtastic for legacy)
  String? get lastDeviceProtocol =>
      _preferences.getString('last_device_protocol');

  // Last connected myNodeNum - used to detect device changes and clear stale data
  Future<void> setLastMyNodeNum(int? nodeNum) async {
    if (nodeNum != null) {
      await _preferences.setInt('last_my_node_num', nodeNum);
    } else {
      await _preferences.remove('last_my_node_num');
    }
  }

  int? get lastMyNodeNum => _preferences.getInt('last_my_node_num');

  // Set by Clear app data: settings saved to the account are not written
  // back into this phone until the user asks to restore them.
  bool get cloudSettingsRestorePaused =>
      _preferences.getBool('cloud_settings_restore_paused') ?? false;

  Future<void> setCloudSettingsRestorePaused(bool paused) async {
    await _preferences.setBool('cloud_settings_restore_paused', paused);
  }

  // Auto-reconnect
  static const String _autoReconnectKey = 'auto_reconnect';

  Future<void> setAutoReconnect(bool enabled) async {
    await _preferences.setBool(_autoReconnectKey, enabled);
  }

  bool get autoReconnect => _preferences.getBool(_autoReconnectKey) ?? true;

  /// The stored auto-reconnect setting, for code below the provider layer
  /// (the BLE transport) that has no [SettingsService] instance.
  static Future<bool> isAutoReconnectEnabled() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_autoReconnectKey) ?? true;
  }

  // SIP auto-scan
  Future<void> setSipAutoScanEnabled(bool enabled) async {
    await _preferences.setBool('sip_auto_scan_enabled', enabled);
  }

  bool get sipAutoScanEnabled =>
      _preferences.getBool('sip_auto_scan_enabled') ?? false;

  // Handshake (SIP hub) first-visit onboarding. Shown once the first time the
  // user opens the hub; independent of the Meshtastic device onboarding flag.
  Future<void> setHandshakeOnboardingSeen(bool seen) async {
    await _preferences.setBool('handshake_onboarding_seen', seen);
  }

  bool get handshakeOnboardingSeen =>
      _preferences.getBool('handshake_onboarding_seen') ?? false;

  // Mesh privacy: discoverable (allow peers to discover via SIP)
  Future<void> setMeshDiscoverable(bool enabled) async {
    await _preferences.setBool('mesh_discoverable', enabled);
  }

  bool get meshDiscoverable =>
      _preferences.getBool('mesh_discoverable') ?? true;

  // Mesh privacy: profile sharing (let peers request profile and services)
  Future<void> setMeshProfileSharing(bool enabled) async {
    await _preferences.setBool('mesh_profile_sharing', enabled);
  }

  bool get meshProfileSharing =>
      _preferences.getBool('mesh_profile_sharing') ?? true;

  // Mesh privacy: DM available (accept handshakes and direct messages)
  Future<void> setMeshDmAvailable(bool enabled) async {
    await _preferences.setBool('mesh_dm_available', enabled);
  }

  bool get meshDmAvailable => _preferences.getBool('mesh_dm_available') ?? true;

  // Theme
  Future<void> setDarkMode(bool enabled) async {
    await _preferences.setBool('dark_mode', enabled);
  }

  bool get darkMode => _preferences.getBool('dark_mode') ?? false;

  // Theme Mode (0 = system, 1 = light, 2 = dark)
  Future<void> setThemeMode(int modeIndex) async {
    await _preferences.setInt('theme_mode', modeIndex);
  }

  int get themeMode => _preferences.getInt('theme_mode') ?? 2; // Default dark

  // Apple Watch companion: the channel index pre-selected on the Watch
  // quick-send screen. The Watch may still let the user pick a different
  // channel for an individual send; this is just the default. Defaults to
  // 0 (the primary channel) for any user who has not visited the Watch
  // settings screen.
  Future<void> setWatchDefaultChannelIndex(int index) async {
    await _preferences.setInt('watch_default_channel_index', index);
  }

  int get watchDefaultChannelIndex =>
      _preferences.getInt('watch_default_channel_index') ?? 0;

  // Preferred Locale (null = system default)
  Future<void> setPreferredLocale(String? localeCode) async {
    if (localeCode != null) {
      await _preferences.setString('preferred_locale', localeCode);
    } else {
      await _preferences.remove('preferred_locale');
    }
  }

  String? get preferredLocale => _preferences.getString('preferred_locale');

  // Accent Color
  Future<void> setAccentColor(int colorValue) async {
    await _preferences.setInt('accent_color', colorValue);
  }

  int get accentColor =>
      _preferences.getInt('accent_color') ?? 0xFFE91E8C; // Default magenta

  // QR Code Style (0 = dots, 1 = smooth, 2 = squares)
  Future<void> setQrStyleIndex(int styleIndex) async {
    await _preferences.setInt('qr_style_index', styleIndex);
  }

  int get qrStyleIndex =>
      _preferences.getInt('qr_style_index') ?? 0; // Default dots

  // QR Code Uses Accent Color (premium feature)
  Future<void> setQrUsesAccentColor(bool enabled) async {
    await _preferences.setBool('qr_uses_accent_color', enabled);
  }

  bool get qrUsesAccentColor =>
      _preferences.getBool('qr_uses_accent_color') ??
      false; // Default black/white

  // Notifications - Master toggle
  Future<void> setNotificationsEnabled(bool enabled) async {
    await _preferences.setBool('notifications_enabled', enabled);
  }

  bool get notificationsEnabled =>
      _preferences.getBool('notifications_enabled') ?? true;

  // Shake to report bug
  Future<void> setShakeToReportEnabled(bool enabled) async {
    await _preferences.setBool('shake_to_report_enabled', enabled);
  }

  bool get shakeToReportEnabled =>
      _preferences.getBool('shake_to_report_enabled') ?? true;

  // Bug report draft. Persisted so the in-progress description survives
  // accidental sheet dismissal (drag-down, scroll-to-min, app backgrounding).
  // Cleared after a successful submission.
  String? get bugReportDraft => _preferences.getString('bug_report_draft');

  Future<void> setBugReportDraft(String? value) async {
    if (value == null || value.isEmpty) {
      await _preferences.remove('bug_report_draft');
    } else {
      await _preferences.setString('bug_report_draft', value);
    }
  }

  // Bug report reply draft, keyed per report id. Persisted so an in-progress
  // reply in My Bug Reports survives list refreshes, scroll/recycling,
  // navigation away, and app backgrounding. Cleared after a successful reply.
  String _replyDraftKey(String reportId) => 'bug_report_reply_draft_$reportId';

  String? bugReportReplyDraft(String reportId) =>
      _preferences.getString(_replyDraftKey(reportId));

  Future<void> setBugReportReplyDraft(String reportId, String? value) async {
    final key = _replyDraftKey(reportId);
    if (value == null || value.isEmpty) {
      await _preferences.remove(key);
    } else {
      await _preferences.setString(key, value);
    }
  }

  // Notification: New Nodes
  Future<void> setNewNodeNotificationsEnabled(bool enabled) async {
    await _preferences.setBool('new_node_notifications_enabled', enabled);
  }

  bool get newNodeNotificationsEnabled =>
      _preferences.getBool('new_node_notifications_enabled') ?? true;

  // Notification: Waypoints (shared mesh waypoints received from other
  // nodes). Separate from the master toggle so schedule-rebroadcast-heavy
  // meshes can silence waypoint alerts without losing message notifications.
  Future<void> setWaypointNotificationsEnabled(bool enabled) async {
    await _preferences.setBool('waypoint_notifications_enabled', enabled);
  }

  bool get waypointNotificationsEnabled =>
      _preferences.getBool('waypoint_notifications_enabled') ?? true;

  // Notification: Automation alerts (pushNotification actions fired by the
  // automations engine, e.g. node-silent "hasn't been heard from" alerts).
  // Synced automations can arrive from another device, so the user needs a
  // notification-level switch independent of the automation's own enabled
  // flag.
  Future<void> setAutomationAlertNotificationsEnabled(bool enabled) async {
    await _preferences.setBool(
      'automation_alert_notifications_enabled',
      enabled,
    );
  }

  bool get automationAlertNotificationsEnabled =>
      _preferences.getBool('automation_alert_notifications_enabled') ?? true;

  // Display: hide the new-nodes nav badge.
  // Decoupled from `newNodeNotificationsEnabled` on purpose - large-mesh
  // users (1000+ nodes) want to silence the constantly-incrementing
  // badge in the bottom nav without losing the underlying notification
  // pipeline or new-node tracking. Default false (badge visible) so
  // small-mesh users see no behaviour change.
  Future<void> setHideNewNodesBadge(bool hidden) async {
    await _preferences.setBool('hide_new_nodes_badge', hidden);
  }

  bool get hideNewNodesBadge =>
      _preferences.getBool('hide_new_nodes_badge') ?? false;

  // Clear Stale Nodes: nodes not heard for this many days are cleared
  // from the app after each connect. Zero means off.
  Future<void> setPurgeStaleNodeDays(int days) async {
    await _preferences.setInt('purge_stale_node_days', days);
  }

  int get purgeStaleNodeDays =>
      _preferences.getInt('purge_stale_node_days') ?? 0;

  // Messages: remembered sub-tab index.
  // Persists which sub-tab (0 = Contacts, 1 = Channels) was last
  // selected on MessagesContainerScreen. Large-mesh users typically
  // live in Channels; restoring their last position avoids forcing
  // them to swipe back every cold start. Default 0 keeps the existing
  // contact-first behaviour for fresh installs.
  Future<void> setMessagesDefaultSubtab(int index) async {
    await _preferences.setInt('messages_default_subtab', index);
  }

  int get messagesDefaultSubtab =>
      _preferences.getInt('messages_default_subtab') ?? 0;

  // Channels list: remembered filter chip.
  // Stores the enum value by name (not index) so reordering or adding
  // filters never silently remaps a persisted choice; unknown names fall
  // back to the all-channels view at the read site. Null = never chosen.
  Future<void> setChannelsListFilter(String name) async {
    await _preferences.setString('channels_list_filter', name);
  }

  String? get channelsListFilter =>
      _preferences.getString('channels_list_filter');

  // Contacts list: remembered filter chip. Same shape and rationale as
  // the channels filter above.
  Future<void> setContactsListFilter(String name) async {
    await _preferences.setString('contacts_list_filter', name);
  }

  String? get contactsListFilter =>
      _preferences.getString('contacts_list_filter');

  // Bottom-nav: cold-start landing tab.
  // Index into MainShell's hardcoded nav order
  // (0=Messages, 1=Map, 2=Nodes, 3=Dashboard). Default 2 (Nodes)
  // matches the historical app behaviour so fresh installs and
  // upgraders see no change. The user can re-pick from Settings if
  // they prefer Dashboard-first or Messages-first.
  Future<void> setDefaultLandingTab(int index) async {
    await _preferences.setInt('default_landing_tab', index);
  }

  int get defaultLandingTab => _preferences.getInt('default_landing_tab') ?? 2;

  // Mesh map: cluster markers toggle.
  // When true, the mesh map wraps node markers in a
  // MarkerClusterLayerWidget so dense regions collapse to a count
  // badge rather than 200+ overlapping circles. Opt-in (default
  // false) because the visual feel is materially different and the
  // tap behaviour shifts (a cluster zooms in or surfaces a list
  // instead of opening the node info card).
  Future<void> setMapClusterMarkers(bool enabled) async {
    await _preferences.setBool('map_cluster_markers', enabled);
  }

  bool get mapClusterMarkers =>
      _preferences.getBool('map_cluster_markers') ?? false;

  // Drawer customization: hidden item IDs.
  // List<String> of `DrawerMenuItem.id` values the user has hidden via
  // the drawer long-press edit mode. Stored as a JSON array string so
  // it survives SharedPreferences serialization cleanly. Empty default
  // → full discovery for new installs.
  Future<void> setDrawerHiddenItems(List<String> ids) async {
    await _preferences.setString('drawer_hidden_items', jsonEncode(ids));
  }

  List<String> get drawerHiddenItems {
    final raw = _preferences.getString('drawer_hidden_items');
    if (raw == null || raw.isEmpty) return const <String>[];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        return decoded.whereType<String>().toList(growable: false);
      }
    } catch (_) {
      // Corrupt entry - fall back to defaults silently rather than
      // crash the drawer on bootstrap.
    }
    return const <String>[];
  }

  // Drawer customization: user-chosen item order.
  // List<String> of `DrawerMenuItem.id` values in the user's preferred
  // order. Items not in the list (newly added in a release, or
  // intentionally id-less) fall back to their default position via the
  // ordering algorithm in main_shell. `null` → use full default order.
  Future<void> setDrawerItemOrder(List<String>? ids) async {
    if (ids == null) {
      await _preferences.remove('drawer_item_order');
    } else {
      await _preferences.setString('drawer_item_order', jsonEncode(ids));
    }
  }

  List<String>? get drawerItemOrder {
    final raw = _preferences.getString('drawer_item_order');
    if (raw == null || raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        return decoded.whereType<String>().toList(growable: false);
      }
    } catch (_) {
      // Corrupt entry - pretend it was unset rather than crash.
    }
    return null;
  }

  // Bottom-tab customization: user-chosen order of bottom-nav tabs.
  //
  // List<String> of bottom-tab ids (`messages`, `map`, `nodes`,
  // `dashboard`) in the user's preferred order, persisted via JSON.
  // `null` means use the default order. Items missing from a stored
  // order (e.g. a new tab added in a future release) fall back to
  // their default position via the renderer's reconciliation step.
  Future<void> setBottomTabOrder(List<String>? ids) async {
    if (ids == null) {
      await _preferences.remove('bottom_tab_order');
    } else {
      await _preferences.setString('bottom_tab_order', jsonEncode(ids));
    }
  }

  List<String>? get bottomTabOrder {
    final raw = _preferences.getString('bottom_tab_order');
    if (raw == null || raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        return decoded.whereType<String>().toList(growable: false);
      }
    } catch (_) {
      // Corrupt entry - fall back to default ordering rather than
      // crash. Matches drawerItemOrder's fallback semantics.
    }
    return null;
  }

  // Notification: Direct Messages
  Future<void> setDirectMessageNotificationsEnabled(bool enabled) async {
    await _preferences.setBool('dm_notifications_enabled', enabled);
  }

  bool get directMessageNotificationsEnabled =>
      _preferences.getBool('dm_notifications_enabled') ?? true;

  // Notification: Channel Messages
  Future<void> setChannelMessageNotificationsEnabled(bool enabled) async {
    await _preferences.setBool('channel_notifications_enabled', enabled);
  }

  bool get channelMessageNotificationsEnabled =>
      _preferences.getBool('channel_notifications_enabled') ?? true;

  // Notification: Mesh Beacon announcements. Beacons land in the channel
  // inbox and repeat on a schedule, so they get a toggle of their own under
  // the channel toggle.
  Future<void> setMeshBeaconNotificationsEnabled(bool enabled) async {
    await _preferences.setBool('mesh_beacon_notifications_enabled', enabled);
  }

  bool get meshBeaconNotificationsEnabled =>
      _preferences.getBool('mesh_beacon_notifications_enabled') ?? true;

  /// Notification: SIP Play "your turn" pings.
  ///
  /// Field-test request - when an inbound SIP Play move from the
  /// opponent transitions the local side into the active player, fire
  /// a local notification so a backgrounded user gets a visible cue.
  /// Default true; the user can opt out from the Notifications section
  /// of Settings. Hard-gated upstream by [AppFeatureFlags.isSipEnabled]
  /// so the toggle is hidden entirely on builds where SIP is off.
  Future<void> setSipPlayTurnNotificationsEnabled(bool enabled) async {
    await _preferences.setBool('sip_play_turn_notifications_enabled', enabled);
  }

  bool get sipPlayTurnNotificationsEnabled =>
      _preferences.getBool('sip_play_turn_notifications_enabled') ?? true;

  // Notification: Sound
  Future<void> setNotificationSoundEnabled(bool enabled) async {
    await _preferences.setBool('notification_sound_enabled', enabled);
  }

  bool get notificationSoundEnabled =>
      _preferences.getBool('notification_sound_enabled') ?? true;

  // Debug: Mesh-only mode for signals (no cloud features)
  Future<void> setMeshOnlyDebugMode(bool enabled) async {
    await _preferences.setBool('mesh_only_debug_mode', enabled);
  }

  bool get meshOnlyDebugMode =>
      _preferences.getBool('mesh_only_debug_mode') ?? false;

  // Debug: Premium upsell mode (explore features before purchase)
  Future<void> setPremiumUpsellEnabled(bool enabled) async {
    await _preferences.setBool('premium_upsell_enabled', enabled);
  }

  bool get premiumUpsellEnabled =>
      _preferences.getBool('premium_upsell_enabled') ?? false;

  // Debug: Admin mode (full debug features visible)
  // This is unlocked via secret 7-tap gesture + PIN, stored in SharedPreferences
  Future<void> setAdminModeEnabled(bool enabled) async {
    await _preferences.setBool('admin_mode_enabled', enabled);
  }

  bool get adminModeEnabled =>
      _preferences.getBool('admin_mode_enabled') ?? false;

  // Debug: Show all BLE devices in scanner (dev mode only)
  // When enabled, scanner shows ALL BLE devices regardless of protocol detection
  Future<void> setShowAllBleDevices(bool enabled) async {
    await _preferences.setBool('show_all_ble_devices', enabled);
  }

  bool get showAllBleDevices =>
      _preferences.getBool('show_all_ble_devices') ?? false;

  // Privacy: Signal location approximation radius (meters)
  Future<void> setSignalLocationRadiusMeters(int meters) async {
    final normalized = LocationPrivacy.normalizeRadiusMeters(meters);
    await _preferences.setInt('signal_location_radius_meters', normalized);
  }

  int get signalLocationRadiusMeters =>
      _preferences.getInt('signal_location_radius_meters') ??
      kDefaultSignalLocationRadiusMeters;

  // Maximum number of images allowed per signal (1-4)
  Future<void> setMaxSignalImages(int count) async {
    final normalized = count.clamp(1, 4);
    await _preferences.setInt('max_signal_images', normalized);
  }

  int get maxSignalImages => _preferences.getInt('max_signal_images') ?? 4;

  // Notification: Vibration
  Future<void> setNotificationVibrationEnabled(bool enabled) async {
    await _preferences.setBool('notification_vibration_enabled', enabled);
  }

  bool get notificationVibrationEnabled =>
      _preferences.getBool('notification_vibration_enabled') ?? true;

  // Haptic Feedback Settings
  Future<void> setHapticFeedbackEnabled(bool enabled) async {
    await _preferences.setBool('haptic_feedback_enabled', enabled);
  }

  bool get hapticFeedbackEnabled =>
      _preferences.getBool('haptic_feedback_enabled') ?? true;

  // Haptic Feedback Intensity: 0 = light, 1 = medium, 2 = heavy
  Future<void> setHapticIntensity(int intensity) async {
    await _preferences.setInt('haptic_intensity', intensity.clamp(0, 2));
  }

  int get hapticIntensity => _preferences.getInt('haptic_intensity') ?? 1;

  // Animations Enabled
  Future<void> setAnimationsEnabled(bool enabled) async {
    await _preferences.setBool('animations_enabled', enabled);
  }

  bool get animationsEnabled =>
      _preferences.getBool('animations_enabled') ?? true;

  // Mesh Health auto-monitoring (defaults to false so first install is paused)
  Future<void> setMeshHealthUserEnabled(bool enabled) async {
    await _preferences.setBool('mesh_health_user_enabled', enabled);
  }

  bool get meshHealthUserEnabled =>
      _preferences.getBool('mesh_health_user_enabled') ?? false;

  // Map tile style (index in MapTileStyle enum)
  Future<void> setMapTileStyleIndex(int index) async {
    await _preferences.setInt('map_tile_style_index', index);
  }

  int get mapTileStyleIndex => _preferences.getInt('map_tile_style_index') ?? 0;

  // Offline map base style - persisted separately from the main map so the
  // device-free offline map keeps its own (terrain-by-default) preference.
  // Null when never set, so callers can apply their own default.
  Future<void> setOfflineMapTileStyleIndex(int index) async {
    await _preferences.setInt('offline_map_tile_style_index', index);
  }

  int? get offlineMapTileStyleIndex =>
      _preferences.getInt('offline_map_tile_style_index');

  // Offline map tile storage on the removable SD card (Android only).
  // OfflineTileCache reads the key directly at boot - before providers
  // exist - so the key is a shared public constant.
  Future<void> setOfflineMapStorageOnSdCard(bool enabled) async {
    await _preferences.setBool(offlineMapStorageOnSdCardKey, enabled);
  }

  bool get offlineMapStorageOnSdCard =>
      _preferences.getBool(offlineMapStorageOnSdCardKey) ?? false;

  // Map layer toggles
  Future<void> setMapShowRangeCircles(bool enabled) async {
    await _preferences.setBool('map_show_range_circles', enabled);
  }

  bool get mapShowRangeCircles =>
      _preferences.getBool('map_show_range_circles') ?? false;

  // Inter-node distance pills (pink badges at the midpoint of each
  // neighbor line showing km to that node). Defaults to true: the
  // labels were the original behaviour before the toggle existed.
  Future<void> setMapShowDistanceLabels(bool enabled) async {
    await _preferences.setBool('map_show_distance_labels', enabled);
  }

  bool get mapShowDistanceLabels =>
      _preferences.getBool('map_show_distance_labels') ?? true;

  // Shared mesh waypoints (WAYPOINT_APP) marker layer. Defaults to true:
  // the layer was always visible before the toggle existed.
  Future<void> setMapShowMeshWaypoints(bool enabled) async {
    await _preferences.setBool('map_show_mesh_waypoints', enabled);
  }

  bool get mapShowMeshWaypoints =>
      _preferences.getBool('map_show_mesh_waypoints') ?? true;

  // Local "dropped pin" waypoints marker layer. Defaults to true:
  // the layer was always visible before the toggle existed.
  Future<void> setMapShowWaypoints(bool enabled) async {
    await _preferences.setBool('map_show_waypoints', enabled);
  }

  bool get mapShowWaypoints =>
      _preferences.getBool('map_show_waypoints') ?? true;

  // Opacity applied to peer node markers on the map. Defaults to 1.0 (fully
  // opaque, the pre-setting behaviour). Clamped to a 0.2 floor so a fully
  // transparent marker can never become invisible yet still swallow taps.
  Future<void> setMapNodeOverlayOpacity(double opacity) async {
    await _preferences.setDouble(
      'map_node_overlay_opacity',
      opacity.clamp(0.2, 1.0),
    );
  }

  double get mapNodeOverlayOpacity =>
      _preferences.getDouble('map_node_overlay_opacity') ?? 1.0;

  // Compass interaction mode on the main map ('northLocked' / 'freeRotate' /
  // 'followHeading'). Stored by enum name so reordering enum values never
  // remaps a saved choice; unknown names fall back to north-locked at read
  // time.
  Future<void> setMapCompassModeName(String name) async {
    await _preferences.setString('map_compass_mode', name);
  }

  String? get mapCompassModeName => _preferences.getString('map_compass_mode');

  // Reference labels overlay above satellite imagery (boundaries + place
  // names from Esri). Defaults to true: directly answers user feedback that
  // village / town / city names should be visible in satellite mode.
  Future<void> setSatelliteLabelsEnabled(bool enabled) async {
    await _preferences.setBool('map_satellite_labels_enabled', enabled);
  }

  bool get satelliteLabelsEnabled =>
      _preferences.getBool('map_satellite_labels_enabled') ?? true;

  Future<void> setMapShowConnectionLines(bool enabled) async {
    await _preferences.setBool('map_show_connection_lines', enabled);
  }

  bool get mapShowConnectionLines =>
      _preferences.getBool('map_show_connection_lines') ?? false;

  Future<void> setMapShowPositionHistory(bool enabled) async {
    await _preferences.setBool('map_show_position_history', enabled);
  }

  bool get mapShowPositionHistory =>
      _preferences.getBool('map_show_position_history') ?? false;

  Future<void> setMapConnectionMaxDistance(double km) async {
    await _preferences.setDouble('map_connection_max_distance', km);
  }

  double get mapConnectionMaxDistance =>
      _preferences.getDouble('map_connection_max_distance') ?? 10.0;

  // Node list view mode (0 = cards, 1 = compact)
  Future<void> setNodeViewModeIndex(int index) async {
    await _preferences.setInt('node_view_mode_index', index);
  }

  int get nodeViewModeIndex => _preferences.getInt('node_view_mode_index') ?? 0;

  // Messages surface view modes (0 = cards, 1 = compact). Contacts and
  // Channels persist independently; the legacy shared key
  // messages_view_mode_index keeps existing users' Contacts preference and
  // seeds the Channels value on first read.
  Future<void> setMessagesViewModeIndex(int index) async {
    await _preferences.setInt('messages_view_mode_index', index);
  }

  int get messagesViewModeIndex =>
      _preferences.getInt('messages_view_mode_index') ?? 0;

  Future<void> setChannelsViewModeIndex(int index) async {
    await _preferences.setInt('channels_view_mode_index', index);
  }

  // Fallback covers the window before _migrateChannelsViewMode has run
  // (or test containers that skip init); after init the key always exists.
  int get channelsViewModeIndex =>
      _preferences.getInt('channels_view_mode_index') ?? messagesViewModeIndex;

  // App-side display order for the Channels list, stored as radio slot
  // indices. Slots missing from the list (newly added channels) follow
  // the ordered ones in slot order. The radio's own slot assignment is
  // never touched - this is purely how the app presents the list.
  Future<void> setChannelsDisplayOrder(List<int> order) async {
    await _preferences.setStringList(
      'channels_display_order',
      order.map((index) => index.toString()).toList(),
    );
  }

  List<int> get channelsDisplayOrder =>
      (_preferences.getStringList('channels_display_order') ?? const [])
          .map(int.tryParse)
          .whereType<int>()
          .toList();

  // Node list section headers visibility (grouped classification headings).
  Future<void> setNodeSectionHeadersEnabled(bool enabled) async {
    await _preferences.setBool('node_section_headers_enabled', enabled);
  }

  bool get nodeSectionHeadersEnabled =>
      _preferences.getBool('node_section_headers_enabled') ?? true;

  // Last-known LoRa config of remote-admin nodes, keyed by node number.
  // Stored as the base64-encoded serialized Config_LoRaConfig protobuf so
  // unknown firmware fields round-trip intact. Lets the radio config screen
  // repopulate (and read-modify-write) even when a TX-disabled remote node
  // can no longer transmit its config back over the mesh.
  Future<void> setRemoteLoraConfig(int nodeNum, List<int> bytes) async {
    await _preferences.setString(
      'remote_lora_config_$nodeNum',
      base64Encode(bytes),
    );
  }

  List<int>? getRemoteLoraConfig(int nodeNum) {
    final encoded = _preferences.getString('remote_lora_config_$nodeNum');
    if (encoded == null) return null;
    try {
      return base64Decode(encoded);
    } catch (e) {
      AppLogging.storage('Failed to decode cached remote LoRa config: $e');
      return null;
    }
  }

  // Message tech info bar (inline radio metadata below messages)
  Future<void> setMessageTechInfoEnabled(bool enabled) async {
    await _preferences.setBool('message_tech_info_enabled', enabled);
  }

  bool get messageTechInfoEnabled =>
      _preferences.getBool('message_tech_info_enabled') ?? false;

  // 3D Animations Enabled
  Future<void> setAnimations3DEnabled(bool enabled) async {
    await _preferences.setBool('animations_3d_enabled', enabled);
  }

  bool get animations3DEnabled =>
      _preferences.getBool('animations_3d_enabled') ?? true;

  // Message history limit (messages kept per Meshtastic conversation)
  static const String _messageHistoryLimitKey = 'message_history_limit';

  /// The limits offered in Settings, smallest first. The smallest is the
  /// limit the message database applies when nothing is saved.
  static const List<int> messageHistoryLimitOptions = [
    MessageDatabase.maxMessagesPerConversation,
    1000,
    2000,
    5000,
  ];

  Future<void> setMessageHistoryLimit(int limit) async {
    await _preferences.setInt(_messageHistoryLimitKey, limit);
  }

  int get messageHistoryLimit => readMessageHistoryLimit(_preferences);

  /// Resolves the saved limit. Values below the database default (50 to 200,
  /// saved while the setting was not yet applied) resolve to the default, so
  /// applying the setting never trims history the database already kept.
  static int readMessageHistoryLimit(SharedPreferences prefs) {
    final stored = prefs.getInt(_messageHistoryLimitKey);
    if (stored == null || stored < MessageDatabase.maxMessagesPerConversation) {
      return MessageDatabase.maxMessagesPerConversation;
    }
    return stored;
  }

  // Clear all settings
  Future<void> clearAll() async {
    await _preferences.clear();
    AppLogging.storage('Cleared all settings');
  }

  // Onboarding completion
  Future<void> setOnboardingComplete(bool complete) async {
    await _preferences.setBool('onboarding_complete', complete);
  }

  bool get onboardingComplete =>
      _preferences.getBool('onboarding_complete') ?? false;

  // Region configuration (tracks if region has ever been set)
  Future<void> setRegionConfigured(bool configured) async {
    await _preferences.setBool('region_configured', configured);
  }

  bool get regionConfigured =>
      _preferences.getBool('region_configured') ?? false;

  // Terms and Privacy acceptance
  Future<void> setTermsAccepted({
    required String termsVersion,
    required String privacyVersion,
    required String platform,
    String? buildNumber,
  }) async {
    await _preferences.setString('accepted_terms_version', termsVersion);
    await _preferences.setString('accepted_privacy_version', privacyVersion);
    await _preferences.setString(
      'terms_accepted_at',
      DateTime.now().toIso8601String(),
    );
    await _preferences.setString('terms_accepted_platform', platform);
    if (buildNumber != null) {
      await _preferences.setString('terms_accepted_build', buildNumber);
    }
  }

  String? get acceptedTermsVersion =>
      _preferences.getString('accepted_terms_version');

  String? get acceptedPrivacyVersion =>
      _preferences.getString('accepted_privacy_version');

  String? get termsAcceptedAt => _preferences.getString('terms_accepted_at');

  String? get termsAcceptedPlatform =>
      _preferences.getString('terms_accepted_platform');

  String? get termsAcceptedBuild =>
      _preferences.getString('terms_accepted_build');

  // Age eligibility confirmation (18+)
  Future<void> setAgeEligibilityConfirmed({
    required int policyVersion,
    required String ageGroupName,
    String ageSource = 'selfAttestation',
  }) async {
    await _preferences.setBool('age_eligibility_confirmed', true);
    await _preferences.setString(
      'age_eligibility_confirmed_at',
      DateTime.now().toUtc().toIso8601String(),
    );
    await _preferences.setInt('age_eligibility_policy_version', policyVersion);
    await _preferences.setString('age_eligibility_age_group', ageGroupName);
    await _preferences.setString('age_eligibility_age_source', ageSource);
  }

  /// Clear age-eligibility confirmation so the gate re-appears.
  Future<void> clearAgeEligibility() async {
    await _preferences.setBool('age_eligibility_confirmed', false);
    await _preferences.setInt('age_eligibility_policy_version', 0);
    await _preferences.setString('age_eligibility_age_group', 'unknown');
    await _preferences.setString('age_eligibility_age_source', 'unknown');
  }

  bool get ageEligibilityConfirmed =>
      _preferences.getBool('age_eligibility_confirmed') ?? false;

  String? get ageEligibilityConfirmedAt =>
      _preferences.getString('age_eligibility_confirmed_at');

  int get ageEligibilityPolicyVersion =>
      _preferences.getInt('age_eligibility_policy_version') ?? 0;

  String? get ageEligibilityAgeGroupName =>
      _preferences.getString('age_eligibility_age_group');

  String? get ageEligibilityAgeSourceName =>
      _preferences.getString('age_eligibility_age_source');

  // Canned responses
  Future<void> setCannedResponses(List<CannedResponse> responses) async {
    final jsonList = responses.map((r) => r.toJson()).toList();
    await _preferences.setString('canned_responses', jsonEncode(jsonList));
  }

  List<CannedResponse> get cannedResponses {
    final jsonString = _preferences.getString('canned_responses');
    if (jsonString == null) {
      return DefaultCannedResponses.all;
    }
    try {
      final jsonList = jsonDecode(jsonString) as List;
      final responses = jsonList
          .map((j) => CannedResponse.fromJson(j))
          .toList();
      responses.sort((a, b) => a.sortOrder.compareTo(b.sortOrder));
      // Persisted rows freeze their text in the locale active at save
      // time; stock built-in labels are re-resolved to the current
      // locale on every read so they keep following the language
      // setting. User-authored text is never rewritten.
      return DefaultCannedResponses.localized(responses);
    } catch (e) {
      AppLogging.storage('Error parsing canned responses: $e');
      return DefaultCannedResponses.all;
    }
  }

  Future<void> addCannedResponse(CannedResponse response) async {
    final responses = cannedResponses;
    final newResponse = response.copyWith(sortOrder: responses.length);
    responses.add(newResponse);
    await setCannedResponses(responses);
  }

  Future<void> updateCannedResponse(CannedResponse response) async {
    final responses = cannedResponses;
    final index = responses.indexWhere((r) => r.id == response.id);
    if (index >= 0) {
      responses[index] = response;
      await setCannedResponses(responses);
    }
  }

  Future<void> deleteCannedResponse(String id) async {
    final responses = cannedResponses;
    responses.removeWhere((r) => r.id == id);
    // Reorder
    for (int i = 0; i < responses.length; i++) {
      responses[i] = responses[i].copyWith(sortOrder: i);
    }
    await setCannedResponses(responses);
  }

  Future<void> reorderCannedResponses(int oldIndex, int newIndex) async {
    final responses = cannedResponses;
    if (oldIndex < newIndex) {
      newIndex -= 1;
    }
    final item = responses.removeAt(oldIndex);
    responses.insert(newIndex, item);
    // Update sort orders
    for (int i = 0; i < responses.length; i++) {
      responses[i] = responses[i].copyWith(sortOrder: i);
    }
    await setCannedResponses(responses);
  }

  Future<void> resetCannedResponsesToDefaults() async {
    await _preferences.remove('canned_responses');
  }

  // Tapback configuration
  Future<void> setTapbackConfigs(List<TapbackConfig> configs) async {
    final jsonList = configs.map((c) => c.toJson()).toList();
    await _preferences.setString('tapback_configs', jsonEncode(jsonList));
  }

  List<TapbackConfig> get tapbackConfigs {
    final jsonString = _preferences.getString('tapback_configs');
    if (jsonString == null) {
      return DefaultTapbacks.all;
    }
    try {
      final jsonList = jsonDecode(jsonString) as List;
      final configs = jsonList.map((j) => TapbackConfig.fromJson(j)).toList();
      configs.sort((a, b) => a.sortOrder.compareTo(b.sortOrder));
      return configs;
    } catch (e) {
      AppLogging.storage('Error parsing tapback configs: $e');
      return DefaultTapbacks.all;
    }
  }

  /// Get only enabled tapbacks
  List<TapbackConfig> get enabledTapbacks =>
      tapbackConfigs.where((c) => c.enabled).toList();

  Future<void> updateTapbackConfig(TapbackConfig config) async {
    final configs = tapbackConfigs;
    final index = configs.indexWhere((c) => c.id == config.id);
    if (index >= 0) {
      configs[index] = config;
      await setTapbackConfigs(configs);
    }
  }

  Future<void> reorderTapbacks(int oldIndex, int newIndex) async {
    final configs = tapbackConfigs;
    if (oldIndex < newIndex) {
      newIndex -= 1;
    }
    final item = configs.removeAt(oldIndex);
    configs.insert(newIndex, item);
    // Update sort orders
    for (int i = 0; i < configs.length; i++) {
      configs[i] = configs[i].copyWith(sortOrder: i);
    }
    await setTapbackConfigs(configs);
  }

  Future<void> resetTapbacksToDefaults() async {
    await _preferences.remove('tapback_configs');
  }

  // Ringtone settings
  Future<void> setSelectedRingtone({
    required String rtttl,
    required String name,
    String? description,
    String? source,
  }) async {
    await _preferences.setString('ringtone_rtttl', rtttl);
    await _preferences.setString('ringtone_name', name);
    if (description != null) {
      await _preferences.setString('ringtone_description', description);
    } else {
      await _preferences.remove('ringtone_description');
    }
    if (source != null) {
      await _preferences.setString('ringtone_source', source);
    } else {
      await _preferences.remove('ringtone_source');
    }
  }

  String? get selectedRingtoneRtttl => _preferences.getString('ringtone_rtttl');
  String? get selectedRingtoneName => _preferences.getString('ringtone_name');
  String? get selectedRingtoneDescription =>
      _preferences.getString('ringtone_description');
  String? get selectedRingtoneSource =>
      _preferences.getString('ringtone_source');

  Future<void> clearSelectedRingtone() async {
    await _preferences.remove('ringtone_rtttl');
    await _preferences.remove('ringtone_name');
    await _preferences.remove('ringtone_description');
    await _preferences.remove('ringtone_source');
  }

  // Splash Mesh Node Configuration
  Future<void> setSplashMeshConfig({
    required double size,
    required String animationType,
    required double glowIntensity,
    required double lineThickness,
    required double nodeSize,
    required bool useAccelerometer,
    required double accelerometerSensitivity,
    required double accelerometerFriction,
    String physicsMode = 'momentum',
    bool enableTouch = true,
    bool enablePullToStretch = false,
    double touchIntensity = 0.5,
    double stretchIntensity = 0.3,
  }) async {
    await _preferences.setDouble('splash_mesh_size', size);
    await _preferences.setString('splash_mesh_animation_type', animationType);
    await _preferences.setDouble('splash_mesh_glow_intensity', glowIntensity);
    await _preferences.setDouble('splash_mesh_line_thickness', lineThickness);
    await _preferences.setDouble('splash_mesh_node_size', nodeSize);
    // Color is now controlled by accent color in Theme settings
    await _preferences.setBool(
      'splash_mesh_use_accelerometer',
      useAccelerometer,
    );
    await _preferences.setDouble(
      'splash_mesh_accel_sensitivity',
      accelerometerSensitivity,
    );
    await _preferences.setDouble(
      'splash_mesh_accel_friction',
      accelerometerFriction,
    );
    await _preferences.setString('splash_mesh_physics_mode', physicsMode);
    await _preferences.setBool('splash_mesh_enable_touch', enableTouch);
    await _preferences.setBool(
      'splash_mesh_enable_pull_to_stretch',
      enablePullToStretch,
    );
    await _preferences.setDouble('splash_mesh_touch_intensity', touchIntensity);
    await _preferences.setDouble(
      'splash_mesh_stretch_intensity',
      stretchIntensity,
    );
  }

  double get splashMeshSize =>
      _preferences.getDouble('splash_mesh_size') ?? 600;
  String get splashMeshAnimationType =>
      _preferences.getString('splash_mesh_animation_type') ?? 'tumble';
  double get splashMeshGlowIntensity =>
      _preferences.getDouble('splash_mesh_glow_intensity') ?? 0.5;
  double get splashMeshLineThickness =>
      _preferences.getDouble('splash_mesh_line_thickness') ?? 0.5;
  double get splashMeshNodeSize =>
      _preferences.getDouble('splash_mesh_node_size') ?? 0.8;
  int get splashMeshColorPreset =>
      _preferences.getInt('splash_mesh_color_preset') ?? 0;
  bool get splashMeshUseAccelerometer =>
      _preferences.getBool('splash_mesh_use_accelerometer') ?? true;
  double get splashMeshAccelSensitivity =>
      _preferences.getDouble('splash_mesh_accel_sensitivity') ?? 0.5;
  double get splashMeshAccelFriction =>
      _preferences.getDouble('splash_mesh_accel_friction') ?? 0.97;
  String get splashMeshPhysicsMode =>
      _preferences.getString('splash_mesh_physics_mode') ?? 'momentum';
  bool get splashMeshEnableTouch =>
      _preferences.getBool('splash_mesh_enable_touch') ?? true;
  bool get splashMeshEnablePullToStretch =>
      _preferences.getBool('splash_mesh_enable_pull_to_stretch') ?? false;
  double get splashMeshTouchIntensity =>
      _preferences.getDouble('splash_mesh_touch_intensity') ?? 0.5;
  double get splashMeshStretchIntensity =>
      _preferences.getDouble('splash_mesh_stretch_intensity') ?? 0.3;

  Future<void> resetSplashMeshConfig() async {
    await _preferences.remove('splash_mesh_size');
    await _preferences.remove('splash_mesh_animation_type');
    await _preferences.remove('splash_mesh_glow_intensity');
    await _preferences.remove('splash_mesh_line_thickness');
    await _preferences.remove('splash_mesh_node_size');
    await _preferences.remove('splash_mesh_color_preset');
    await _preferences.remove('splash_mesh_use_accelerometer');
    await _preferences.remove('splash_mesh_accel_sensitivity');
    await _preferences.remove('splash_mesh_accel_friction');
    await _preferences.remove('splash_mesh_physics_mode');
    await _preferences.remove('splash_mesh_enable_touch');
    await _preferences.remove('splash_mesh_enable_pull_to_stretch');
    await _preferences.remove('splash_mesh_touch_intensity');
    await _preferences.remove('splash_mesh_stretch_intensity');
  }

  // File Transfer Settings
  Future<void> setFileTransferEnabled(bool enabled) async {
    await _preferences.setBool('file_transfer_enabled', enabled);
  }

  bool get fileTransferEnabled =>
      _preferences.getBool('file_transfer_enabled') ?? true;

  Future<void> setFileTransferAutoAccept(bool enabled) async {
    await _preferences.setBool('file_transfer_auto_accept', enabled);
  }

  bool get fileTransferAutoAccept =>
      _preferences.getBool('file_transfer_auto_accept') ?? true;

  Future<void> setStlSigningEnabled(bool enabled) async {
    await _preferences.setBool('stl_signing_enabled', enabled);
  }

  bool get stlSigningEnabled =>
      _preferences.getBool('stl_signing_enabled') ?? false;

  // Phone GPS Location Sharing
  // Whether to send the phone's GPS position to the mesh on a periodic timer.
  // Follows the standard Meshtastic companion app default (opt-in, false).
  // When false, the 30-second position timer is a no-op - no POSITION_APP
  // packets are emitted from the phone to the mesh.
  Future<void> setProvidePhoneLocation(bool enabled) async {
    await _preferences.setBool('provide_phone_location', enabled);
  }

  bool get providePhoneLocation =>
      _preferences.getBool('provide_phone_location') ?? false;

  // Seconds between phone GPS feeds to the connected radio, used when the
  // phone-to-radio feed is enabled. One of
  // LocationService.feedIntervalOptionsSeconds.
  Future<void> setProvidePhoneLocationIntervalSeconds(int seconds) async {
    await _preferences.setInt('provide_phone_location_interval_s', seconds);
  }

  int get providePhoneLocationIntervalSeconds =>
      _preferences.getInt('provide_phone_location_interval_s') ?? 30;
}

/// Device favorites storage service - persists favorite node numbers
/// independently of node data so favorites survive device reconnects/clears
class DeviceFavoritesService {
  SharedPreferences? _prefs;

  /// Radio-scoped: favourite and ignored sets are node numbers, which only
  /// identify a peer within the mesh they were seen on.
  static String get _favoritesKey =>
      RadioScope.instance.prefsKey('device_favorites');
  static String get _ignoredKey =>
      RadioScope.instance.prefsKey('device_ignored');
  static String get _unfavoriteTombstonesKey =>
      RadioScope.instance.prefsKey('device_unfavorite_tombstones');

  DeviceFavoritesService();

  Future<void> init() async {
    _prefs = await SharedPreferences.getInstance();
  }

  SharedPreferences get _preferences {
    if (_prefs == null) {
      throw Exception('DeviceFavoritesService not initialized');
    }
    return _prefs!;
  }

  /// Get all favorite node numbers
  Set<int> get favorites {
    final list =
        RadioScope.instance.readScoped(
          'device_favorites',
          _preferences.getStringList,
        ) ??
        [];
    return list.map((s) => int.parse(s)).toSet();
  }

  /// Check if a node is favorite
  bool isFavorite(int nodeNum) => favorites.contains(nodeNum);

  /// Add a node to favorites
  Future<void> addFavorite(int nodeNum) async {
    final set = favorites;
    set.add(nodeNum);
    await _preferences.setStringList(
      _favoritesKey,
      set.map((n) => n.toString()).toList(),
    );
    AppLogging.debug('Added node $nodeNum to favorites');
  }

  /// Remove a node from favorites
  Future<void> removeFavorite(int nodeNum) async {
    final set = favorites;
    set.remove(nodeNum);
    await _preferences.setStringList(
      _favoritesKey,
      set.map((n) => n.toString()).toList(),
    );
    AppLogging.debug('Removed node $nodeNum from favorites');
  }

  /// Replace the entire favorites set in one write (used for device-sync on connect).
  Future<void> replaceAllFavorites(Set<int> newFavorites) async {
    await _preferences.setStringList(
      _favoritesKey,
      newFavorites.map((n) => n.toString()).toList(),
    );
  }

  /// Node numbers the user explicitly unfavorited that no connected device
  /// has confirmed (via a NodeDB replay reporting is_favorite=false) yet.
  /// While a node is tombstoned, a device-reported favourite must not
  /// resurrect the local favourite state.
  Set<int> get unfavoriteTombstones {
    final list =
        RadioScope.instance.readScoped(
          'device_unfavorite_tombstones',
          _preferences.getStringList,
        ) ??
        [];
    return list.map((s) => int.parse(s)).toSet();
  }

  /// Check if a node has a pending unfavorite tombstone
  bool isTombstoned(int nodeNum) => unfavoriteTombstones.contains(nodeNum);

  /// Record an explicit user unfavorite awaiting device confirmation
  Future<void> addUnfavoriteTombstone(int nodeNum) async {
    final set = unfavoriteTombstones;
    set.add(nodeNum);
    await _preferences.setStringList(
      _unfavoriteTombstonesKey,
      set.map((n) => n.toString()).toList(),
    );
    AppLogging.debug('Added unfavorite tombstone for node $nodeNum');
  }

  /// Clear a tombstone (device confirmed the unfavorite, or user re-favorited)
  Future<void> clearUnfavoriteTombstone(int nodeNum) async {
    final set = unfavoriteTombstones;
    if (!set.remove(nodeNum)) return;
    await _preferences.setStringList(
      _unfavoriteTombstonesKey,
      set.map((n) => n.toString()).toList(),
    );
    AppLogging.debug('Cleared unfavorite tombstone for node $nodeNum');
  }

  /// Get all ignored node numbers
  Set<int> get ignored {
    final list =
        RadioScope.instance.readScoped(
          'device_ignored',
          _preferences.getStringList,
        ) ??
        [];
    return list.map((s) => int.parse(s)).toSet();
  }

  /// Check if a node is ignored
  bool isIgnored(int nodeNum) => ignored.contains(nodeNum);

  /// Add a node to ignored list
  Future<void> addIgnored(int nodeNum) async {
    final set = ignored;
    set.add(nodeNum);
    await _preferences.setStringList(
      _ignoredKey,
      set.map((n) => n.toString()).toList(),
    );
    AppLogging.debug('Added node $nodeNum to ignored');
  }

  /// Remove a node from ignored list
  Future<void> removeIgnored(int nodeNum) async {
    final set = ignored;
    set.remove(nodeNum);
    await _preferences.setStringList(
      _ignoredKey,
      set.map((n) => n.toString()).toList(),
    );
    AppLogging.debug('Removed node $nodeNum from ignored');
  }

  /// Clear all favorites (used when switching devices)
  Future<void> clearAll() async {
    await _preferences.remove(_favoritesKey);
    await _preferences.remove(_ignoredKey);
    await _preferences.remove(_unfavoriteTombstonesKey);
    AppLogging.storage('Cleared all device favorites and ignored');
  }
}

/// Node storage service - persists nodes and positions locally
class NodeStorageService {
  /// Radio-scoped: the node cache describes one mesh as seen through one
  /// radio. Sharing it across radios unions two meshes into one list.
  static const String _dbName = 'nodes.db';
  static const int _dbVersion = 1;

  // Older builds kept every node of a radio as one JSON string under this
  // preference key, rewritten whole on every save. Read only to migrate.
  static const String _legacyBase = 'nodes';

  // Writes stay under SQLite's bound-variable limit.
  static const int _chunk = 500;

  static _NodeBackend Function()? _testBackend;
  _NodeBackend? _backend;

  NodeStorageService();

  /// Every store opened after this keeps nodes in memory, per radio scope.
  /// Widget tests run under fake async, where a real database never
  /// answers.
  @visibleForTesting
  static void debugUseInMemory() {
    _MemoryNodeBackend.reset();
    _testBackend = _MemoryNodeBackend.new;
  }

  /// Every store opened after this uses a database at the path [path]
  /// returns, opened with [factory] (the ffi factory in tests).
  @visibleForTesting
  static void debugUseDatabase(
    DatabaseFactory factory,
    Future<String> Function() path,
  ) {
    _testBackend = () => _SqliteNodeBackend.pending(
      path().then(
        (p) => factory.openDatabase(
          p,
          options: OpenDatabaseOptions(
            version: _dbVersion,
            onCreate: _SqliteNodeBackend.createTable,
            singleInstance: false,
          ),
        ),
      ),
    );
  }

  /// Opens the current radio scope's node database, moving across any
  /// nodes an older build left in preferences.
  Future<void> init() async {
    final make = _testBackend;
    final backend =
        make?.call() ??
        _SqliteNodeBackend(
          await openEncryptedDatabase(
            await RadioScope.instance.databasePath(_dbName),
            version: _dbVersion,
            onCreate: _SqliteNodeBackend.createTable,
          ),
        );
    _backend = backend;
    await _migrateFromPreferences(backend);
  }

  /// Closes the database; the provider calls this when the scope changes.
  Future<void> close() async {
    final backend = _backend;
    _backend = null;
    await backend?.close();
  }

  /// False once [close] has run, until the next [init].
  bool get isOpen => _backend != null;

  _NodeBackend get _store {
    final backend = _backend;
    if (backend == null) {
      throw StateError('NodeStorageService not initialized');
    }
    return backend;
  }

  // Copies the legacy JSON list into the database, keeping any node the
  // database already has (a migration cut short is finished, never
  // duplicated), then removes the key. An unreadable value stays for the
  // next attempt.
  Future<void> _migrateFromPreferences(_NodeBackend backend) async {
    final prefs = await SharedPreferences.getInstance();
    final scope = RadioScope.instance;
    final raw = scope.readScoped(_legacyBase, prefs.getString);
    if (raw == null) return;
    final List<MeshNode> nodes;
    try {
      nodes = [
        for (final j in jsonDecode(raw) as List)
          _nodeFromJson(j as Map<String, dynamic>),
      ];
    } catch (e) {
      AppLogging.storage('event=nodes.migrate.unreadable reason=$e');
      return;
    }
    await backend.insertMissing({
      for (final n in nodes) n.nodeNum: jsonEncode(_nodeToJson(n)),
    });
    await prefs.remove(scope.prefsKey(_legacyBase));
    if (scope.currentKey == kLegacyRadioScopeKey) {
      await prefs.remove(_legacyBase);
    }
    AppLogging.storage('event=nodes.migrated count=${nodes.length}');
  }

  /// Save a node to local storage
  Future<void> saveNode(MeshNode node) => saveNodes([node]);

  /// Saves [nodesToSave], keeping a stored position or first-heard time
  /// when the incoming node lacks one. Only these nodes are written.
  Future<void> saveNodes(List<MeshNode> nodesToSave) async {
    if (nodesToSave.isEmpty) return;
    try {
      final store = _store;
      final existing = await store.read({
        for (final n in nodesToSave) n.nodeNum,
      });
      final rows = <int, String>{};
      for (var node in nodesToSave) {
        final storedBody = existing[node.nodeNum];
        final stored = storedBody == null
            ? null
            : _nodeFromJson(jsonDecode(storedBody) as Map<String, dynamic>);
        if (stored != null) {
          if (!node.hasPosition && stored.hasPosition) {
            node = node.copyWith(
              latitude: stored.latitude,
              longitude: stored.longitude,
              altitude: stored.altitude,
            );
          }
          if (stored.firstHeard != null && node.firstHeard == null) {
            node = node.copyWith(firstHeard: stored.firstHeard);
          }
        } else if (node.firstHeard == null) {
          node = node.copyWith(firstHeard: DateTime.now());
        }
        rows[node.nodeNum] = jsonEncode(_nodeToJson(node));
      }
      await store.write(rows);
      AppLogging.debug('Saved ${nodesToSave.length} nodes to storage');
    } catch (e) {
      AppLogging.storage('Error saving nodes: $e');
    }
  }

  /// Load all nodes from local storage
  Future<List<MeshNode>> loadNodes() async {
    try {
      return [
        for (final body in await _store.readAll())
          _nodeFromJson(jsonDecode(body) as Map<String, dynamic>),
      ];
    } catch (e) {
      AppLogging.storage('Error loading nodes: $e');
      return [];
    }
  }

  /// Get a specific node from storage
  Future<MeshNode?> getNode(int nodeNum) async {
    try {
      final body = (await _store.read({nodeNum}))[nodeNum];
      return body == null
          ? null
          : _nodeFromJson(jsonDecode(body) as Map<String, dynamic>);
    } catch (e) {
      AppLogging.storage('Error getting node: $e');
      return null;
    }
  }

  /// Clear all nodes
  Future<void> clearNodes() async {
    try {
      await _store.clear();
      AppLogging.storage('Cleared all nodes');
    } catch (e) {
      AppLogging.storage('Error clearing nodes: $e');
    }
  }

  /// Delete [nodeNums] from storage.
  Future<void> deleteNodes(Set<int> nodeNums) async {
    if (nodeNums.isEmpty) return;
    try {
      await _store.delete(nodeNums);
      AppLogging.storage('Deleted ${nodeNums.length} node(s) from storage');
    } catch (e) {
      AppLogging.storage('Error deleting ${nodeNums.length} node(s): $e');
    }
  }

  Map<String, dynamic> _nodeToJson(MeshNode node) {
    return {
      'nodeNum': node.nodeNum,
      'longName': node.longName,
      'shortName': node.shortName,
      'userId': node.userId,
      'hardwareModel': node.hardwareModel,
      'latitude': node.latitude,
      'longitude': node.longitude,
      'altitude': node.altitude,
      'batteryLevel': node.batteryLevel,
      'snr': node.snr,
      'rssi': node.rssi,
      'firmwareVersion': node.firmwareVersion,
      'lastHeard': node.lastHeard?.millisecondsSinceEpoch,
      'firstHeard': node.firstHeard?.millisecondsSinceEpoch,
      'avatarColor': node.avatarColor,
      'role': node.role,
      'isFavorite': node.isFavorite,
      'isIgnored': node.isIgnored,
      'isMuted': node.isMuted,
      'distance': node.distance,
      'hasPublicKey': node.hasPublicKey,
      // Key bytes persist so PKI key-mismatch detection has a trusted
      // baseline across restarts, not just within one session's NodeDB.
      'publicKey': node.publicKey != null && node.publicKey!.isNotEmpty
          ? base64Encode(node.publicKey!)
          : null,
      'keyMismatch': node.keyMismatch,
      'hopCount': node.hopCount,
      'viaMqtt': node.viaMqtt,
      // Device Metrics
      'voltage': node.voltage,
      'channelUtilization': node.channelUtilization,
      'airUtilTx': node.airUtilTx,
      'uptimeSeconds': node.uptimeSeconds,
      // Environment Metrics
      'temperature': node.temperature,
      'humidity': node.humidity,
      'barometricPressure': node.barometricPressure,
      'gasResistance': node.gasResistance,
      'iaq': node.iaq,
      'lux': node.lux,
      'whiteLux': node.whiteLux,
      'irLux': node.irLux,
      'uvLux': node.uvLux,
      'windDirection': node.windDirection,
      'windSpeed': node.windSpeed,
      'windGust': node.windGust,
      'windLull': node.windLull,
      'weight': node.weight,
      'radiation': node.radiation,
      'rainfall1h': node.rainfall1h,
      'rainfall24h': node.rainfall24h,
      'soilMoisture': node.soilMoisture,
      'soilTemperature': node.soilTemperature,
      'envDistance': node.envDistance,
      'envCurrent': node.envCurrent,
      'envVoltage': node.envVoltage,
      // Power Metrics
      'ch1Voltage': node.ch1Voltage,
      'ch1Current': node.ch1Current,
      'ch2Voltage': node.ch2Voltage,
      'ch2Current': node.ch2Current,
      'ch3Voltage': node.ch3Voltage,
      'ch3Current': node.ch3Current,
      // Air Quality Metrics
      'pm10Standard': node.pm10Standard,
      'pm25Standard': node.pm25Standard,
      'pm100Standard': node.pm100Standard,
      'pm10Environmental': node.pm10Environmental,
      'pm25Environmental': node.pm25Environmental,
      'pm100Environmental': node.pm100Environmental,
      'particles03um': node.particles03um,
      'particles05um': node.particles05um,
      'particles10um': node.particles10um,
      'particles25um': node.particles25um,
      'particles50um': node.particles50um,
      'particles100um': node.particles100um,
      'co2': node.co2,
      // Local Stats
      'numPacketsTx': node.numPacketsTx,
      'numPacketsRx': node.numPacketsRx,
      'numPacketsRxBad': node.numPacketsRxBad,
      'numOnlineNodes': node.numOnlineNodes,
      'numTotalNodes': node.numTotalNodes,
      'numTxDropped': node.numTxDropped,
      'noiseFloor': node.noiseFloor,
      // Node Status
      'nodeStatus': node.nodeStatus,
      // Traffic Management Stats
      'tmPacketsInspected': node.tmPacketsInspected,
      'tmPositionDedupDrops': node.tmPositionDedupDrops,
      'tmNodeinfoCacheHits': node.tmNodeinfoCacheHits,
      'tmRateLimitDrops': node.tmRateLimitDrops,
      'tmUnknownPacketDrops': node.tmUnknownPacketDrops,
      'tmHopExhaustedPackets': node.tmHopExhaustedPackets,
      'tmRouterHopsPreserved': node.tmRouterHopsPreserved,
      // GPS/Position Extended Fields
      'satsInView': node.satsInView,
      'gpsAccuracy': node.gpsAccuracy,
      'groundSpeed': node.groundSpeed,
      'groundTrack': node.groundTrack,
      'precisionBits': node.precisionBits,
      'positionTimestamp': node.positionTimestamp?.millisecondsSinceEpoch,
      // Connectivity
      'hasWifi': node.hasWifi,
      'hasBluetooth': node.hasBluetooth,
      'hasXeddsa': node.hasXeddsa,
    };
  }

  MeshNode _nodeFromJson(Map<String, dynamic> json) {
    // Sanitize string fields to prevent UTF-16 crashes when rendering text
    final rawLongName = json['longName'] as String?;
    final rawShortName = json['shortName'] as String?;

    return MeshNode(
      nodeNum: json['nodeNum'] as int,
      longName: rawLongName != null ? sanitizeExternalText(rawLongName) : null,
      shortName: rawShortName != null
          ? sanitizeExternalText(rawShortName)
          : null,
      userId: json['userId'] as String?,
      hardwareModel: json['hardwareModel'] as String?,
      latitude: (json['latitude'] as num?)?.toDouble(),
      longitude: (json['longitude'] as num?)?.toDouble(),
      altitude: json['altitude'] as int?,
      batteryLevel: json['batteryLevel'] as int?,
      snr: json['snr'] as int?,
      rssi: json['rssi'] as int?,
      firmwareVersion: json['firmwareVersion'] != null
          ? sanitizeExternalText(json['firmwareVersion'] as String)
          : null,
      lastHeard: json['lastHeard'] != null
          ? DateTime.fromMillisecondsSinceEpoch(json['lastHeard'] as int)
          : null,
      firstHeard: json['firstHeard'] != null
          ? DateTime.fromMillisecondsSinceEpoch(json['firstHeard'] as int)
          : null,
      // Drop any persisted colour: it is derived deterministically from the
      // node number via nodeColorFromId, and legacy builds stored a small
      // fixed palette here that collided across nodes. Null lets the colour
      // resolve from the node id. avatarColor is reserved for an explicit
      // user override, of which there is no persisted source today.
      avatarColor: null,
      role: json['role'] as String?,
      isFavorite: json['isFavorite'] as bool? ?? false,
      isIgnored: json['isIgnored'] as bool? ?? false,
      isMuted: json['isMuted'] as bool? ?? false,
      distance: (json['distance'] as num?)?.toDouble(),
      hasPublicKey: json['hasPublicKey'] as bool? ?? false,
      publicKey: json['publicKey'] != null
          ? List<int>.unmodifiable(base64Decode(json['publicKey'] as String))
          : null,
      keyMismatch: json['keyMismatch'] as bool? ?? false,
      hopCount: json['hopCount'] as int?,
      viaMqtt: json['viaMqtt'] as bool? ?? false,
      // Device Metrics
      voltage: (json['voltage'] as num?)?.toDouble(),
      channelUtilization: (json['channelUtilization'] as num?)?.toDouble(),
      airUtilTx: (json['airUtilTx'] as num?)?.toDouble(),
      uptimeSeconds: json['uptimeSeconds'] as int?,
      // Environment Metrics
      temperature: (json['temperature'] as num?)?.toDouble(),
      humidity: (json['humidity'] as num?)?.toDouble(),
      barometricPressure: (json['barometricPressure'] as num?)?.toDouble(),
      gasResistance: (json['gasResistance'] as num?)?.toDouble(),
      iaq: json['iaq'] as int?,
      lux: (json['lux'] as num?)?.toDouble(),
      whiteLux: (json['whiteLux'] as num?)?.toDouble(),
      irLux: (json['irLux'] as num?)?.toDouble(),
      uvLux: (json['uvLux'] as num?)?.toDouble(),
      windDirection: json['windDirection'] as int?,
      windSpeed: (json['windSpeed'] as num?)?.toDouble(),
      windGust: (json['windGust'] as num?)?.toDouble(),
      windLull: (json['windLull'] as num?)?.toDouble(),
      weight: (json['weight'] as num?)?.toDouble(),
      radiation: (json['radiation'] as num?)?.toDouble(),
      rainfall1h: (json['rainfall1h'] as num?)?.toDouble(),
      rainfall24h: (json['rainfall24h'] as num?)?.toDouble(),
      soilMoisture: json['soilMoisture'] as int?,
      soilTemperature: (json['soilTemperature'] as num?)?.toDouble(),
      envDistance: (json['envDistance'] as num?)?.toDouble(),
      envCurrent: (json['envCurrent'] as num?)?.toDouble(),
      envVoltage: (json['envVoltage'] as num?)?.toDouble(),
      // Power Metrics
      ch1Voltage: (json['ch1Voltage'] as num?)?.toDouble(),
      ch1Current: (json['ch1Current'] as num?)?.toDouble(),
      ch2Voltage: (json['ch2Voltage'] as num?)?.toDouble(),
      ch2Current: (json['ch2Current'] as num?)?.toDouble(),
      ch3Voltage: (json['ch3Voltage'] as num?)?.toDouble(),
      ch3Current: (json['ch3Current'] as num?)?.toDouble(),
      // Air Quality Metrics
      pm10Standard: json['pm10Standard'] as int?,
      pm25Standard: json['pm25Standard'] as int?,
      pm100Standard: json['pm100Standard'] as int?,
      pm10Environmental: json['pm10Environmental'] as int?,
      pm25Environmental: json['pm25Environmental'] as int?,
      pm100Environmental: json['pm100Environmental'] as int?,
      particles03um: json['particles03um'] as int?,
      particles05um: json['particles05um'] as int?,
      particles10um: json['particles10um'] as int?,
      particles25um: json['particles25um'] as int?,
      particles50um: json['particles50um'] as int?,
      particles100um: json['particles100um'] as int?,
      co2: json['co2'] as int?,
      // Local Stats
      numPacketsTx: json['numPacketsTx'] as int?,
      numPacketsRx: json['numPacketsRx'] as int?,
      numPacketsRxBad: json['numPacketsRxBad'] as int?,
      numOnlineNodes: json['numOnlineNodes'] as int?,
      numTotalNodes: json['numTotalNodes'] as int?,
      numTxDropped: json['numTxDropped'] as int?,
      noiseFloor: json['noiseFloor'] as int?,
      // Node Status
      nodeStatus: json['nodeStatus'] != null
          ? sanitizeExternalText(json['nodeStatus'] as String)
          : null,
      // Traffic Management Stats
      tmPacketsInspected: json['tmPacketsInspected'] as int?,
      tmPositionDedupDrops: json['tmPositionDedupDrops'] as int?,
      tmNodeinfoCacheHits: json['tmNodeinfoCacheHits'] as int?,
      tmRateLimitDrops: json['tmRateLimitDrops'] as int?,
      tmUnknownPacketDrops: json['tmUnknownPacketDrops'] as int?,
      tmHopExhaustedPackets: json['tmHopExhaustedPackets'] as int?,
      tmRouterHopsPreserved: json['tmRouterHopsPreserved'] as int?,
      // GPS/Position Extended Fields
      satsInView: json['satsInView'] as int?,
      gpsAccuracy: (json['gpsAccuracy'] as num?)?.toDouble(),
      groundSpeed: (json['groundSpeed'] as num?)?.toDouble(),
      groundTrack: (json['groundTrack'] as num?)?.toDouble(),
      precisionBits: json['precisionBits'] as int?,
      positionTimestamp: json['positionTimestamp'] != null
          ? DateTime.fromMillisecondsSinceEpoch(
              json['positionTimestamp'] as int,
            )
          : null,
      // Connectivity
      hasWifi: json['hasWifi'] as bool? ?? false,
      hasBluetooth: json['hasBluetooth'] as bool? ?? false,
      hasXeddsa: json['hasXeddsa'] as bool? ?? false,
    );
  }
}

/// Where [NodeStorageService] keeps its rows: one JSON body per node.
abstract class _NodeBackend {
  Future<Map<int, String>> read(Set<int> nodeNums);
  Future<List<String>> readAll();
  Future<void> write(Map<int, String> rows);
  Future<void> insertMissing(Map<int, String> rows);
  Future<void> delete(Set<int> nodeNums);
  Future<void> clear();
  Future<void> close();
}

class _SqliteNodeBackend implements _NodeBackend {
  _SqliteNodeBackend(Database db) : _db = Future.value(db);
  _SqliteNodeBackend.pending(this._db);

  final Future<Database> _db;

  static Future<void> createTable(Database db, int version) => db.execute(
    'CREATE TABLE nodes (node_num INTEGER PRIMARY KEY, body TEXT NOT NULL)',
  );

  static Iterable<List<int>> _chunks(Iterable<int> nums) sync* {
    final all = nums.toList();
    for (var i = 0; i < all.length; i += NodeStorageService._chunk) {
      yield all.sublist(i, min(i + NodeStorageService._chunk, all.length));
    }
  }

  @override
  Future<Map<int, String>> read(Set<int> nodeNums) async {
    final db = await _db;
    final out = <int, String>{};
    for (final chunk in _chunks(nodeNums)) {
      final rows = await db.query(
        'nodes',
        where: 'node_num IN (${List.filled(chunk.length, '?').join(',')})',
        whereArgs: chunk,
      );
      for (final r in rows) {
        out[r['node_num']! as int] = r['body']! as String;
      }
    }
    return out;
  }

  @override
  Future<List<String>> readAll() async {
    final rows = await (await _db).query('nodes', columns: ['body']);
    return [for (final r in rows) r['body']! as String];
  }

  Future<void> _put(Map<int, String> rows, ConflictAlgorithm onConflict) async {
    if (rows.isEmpty) return;
    await (await _db).transaction((txn) async {
      final batch = txn.batch();
      rows.forEach((nodeNum, body) {
        batch.insert('nodes', {
          'node_num': nodeNum,
          'body': body,
        }, conflictAlgorithm: onConflict);
      });
      await batch.commit(noResult: true);
    });
  }

  @override
  Future<void> write(Map<int, String> rows) =>
      _put(rows, ConflictAlgorithm.replace);

  @override
  Future<void> insertMissing(Map<int, String> rows) =>
      _put(rows, ConflictAlgorithm.ignore);

  @override
  Future<void> delete(Set<int> nodeNums) async {
    final db = await _db;
    await db.transaction((txn) async {
      for (final chunk in _chunks(nodeNums)) {
        await txn.delete(
          'nodes',
          where: 'node_num IN (${List.filled(chunk.length, '?').join(',')})',
          whereArgs: chunk,
        );
      }
    });
  }

  @override
  Future<void> clear() async => (await _db).delete('nodes');

  @override
  Future<void> close() async => (await _db).close();
}

// Rows per radio scope, so scope isolation behaves as it does on disk.
class _MemoryNodeBackend implements _NodeBackend {
  _MemoryNodeBackend() : _scope = RadioScope.instance.currentKey;

  static final Map<String, Map<int, String>> _byScope = {};
  static void reset() => _byScope.clear();

  final String _scope;
  Map<int, String> get _rows => _byScope.putIfAbsent(_scope, () => {});

  @override
  Future<Map<int, String>> read(Set<int> nodeNums) async => {
    for (final n in nodeNums)
      if (_rows[n] case final body?) n: body,
  };

  @override
  Future<List<String>> readAll() async => _rows.values.toList();

  @override
  Future<void> write(Map<int, String> rows) async => _rows.addAll(rows);

  @override
  Future<void> insertMissing(Map<int, String> rows) async {
    rows.forEach((n, body) => _rows.putIfAbsent(n, () => body));
  }

  @override
  Future<void> delete(Set<int> nodeNums) async =>
      _rows.removeWhere((n, _) => nodeNums.contains(n));

  @override
  Future<void> clear() async => _rows.clear();

  // Rows outlive a close, as a database file outlives its handle.
  @override
  Future<void> close() => Future.value();
}
