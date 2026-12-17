// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/logging.dart';
import '../../../models/meshcore_contact.dart';
import '../../../providers/app_providers.dart';
import '../../../providers/meshcore_providers.dart';
import '../../../services/meshcore/protocol/meshcore_messages.dart';

/// Access to a room server in the current radio session.
enum MeshCoreRoomAccess { joining, readWrite, readOnly }

/// Room logins of the connected radio, keyed by the room's public key hex.
///
/// The room server, not the radio, holds the login, and it keeps only admins
/// across its own reboots. Whether a room still lists this radio cannot be
/// read back, so the map starts empty for every radio session and a room
/// with no entry is unknown rather than refused.
class MeshCoreRoomAccessNotifier
    extends Notifier<Map<String, MeshCoreRoomAccess>> {
  @override
  Map<String, MeshCoreRoomAccess> build() {
    ref.watch(meshCoreSessionProvider);
    return const {};
  }

  void _set(String roomKey, MeshCoreRoomAccess? access) {
    final next = Map<String, MeshCoreRoomAccess>.of(state);
    if (access == null) {
      next.remove(roomKey);
    } else {
      next[roomKey] = access;
    }
    state = next;
  }

  /// Logs in to [room] with [password]. [remember] true stores the password
  /// for later sessions, false forgets any stored one, null leaves storage
  /// as it is. Returns null when no radio is connected.
  Future<MeshCoreLoginResult?> login(
    MeshCoreContact room,
    String password, {
    required bool? remember,
  }) async {
    final session = ref.read(meshCoreSessionProvider);
    if (session == null) return null;
    final storage = ref.read(secureStorageProvider);
    final roomKey = room.publicKeyHex;
    final previous = state[roomKey];
    _set(roomKey, MeshCoreRoomAccess.joining);

    final result = await session.sendLogin(
      pubKey: room.publicKey,
      password: password,
    );
    // A reconnect while the login was in flight has already reset the map.
    if (!ref.mounted || ref.read(meshCoreSessionProvider) != session) {
      return result;
    }
    if (!result.delivered) {
      _set(roomKey, previous);
      return result;
    }
    _set(
      roomKey,
      result.canPost
          ? MeshCoreRoomAccess.readWrite
          : MeshCoreRoomAccess.readOnly,
    );

    if (remember != null) {
      final saved = remember
          ? await storage.storeMeshCoreRoomPassword(roomKey, password)
          : await storage.deleteMeshCoreRoomPassword(roomKey);
      if (!saved) {
        AppLogging.meshcore(
          'event=room.password.persist_failed remember=$remember',
          error: true,
        );
      }
    }
    return result;
  }

  /// Logs in with the remembered password when [room] has not been joined
  /// in this radio session. Sends nothing when no password is remembered.
  Future<void> joinWithRememberedPassword(MeshCoreContact room) async {
    final roomKey = room.publicKeyHex;
    if (state.containsKey(roomKey)) return;
    if (ref.read(meshCoreSessionProvider) == null) return;
    final saved = await ref
        .read(secureStorageProvider)
        .getMeshCoreRoomPassword(roomKey);
    if (saved == null || !ref.mounted || state.containsKey(roomKey)) return;
    await login(room, saved, remember: null);
  }
}

final meshCoreRoomAccessProvider =
    NotifierProvider<
      MeshCoreRoomAccessNotifier,
      Map<String, MeshCoreRoomAccess>
    >(MeshCoreRoomAccessNotifier.new);
