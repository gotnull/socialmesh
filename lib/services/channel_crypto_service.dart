// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)
import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cryptography/cryptography.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/logging.dart';
import '../models/mesh_models.dart';
import '../providers/auth_providers.dart';

/// Opens channels shared through `shared_channels/{channelId}`: reads the
/// channel metadata and this user's key blob at `keys/{uid}`, and decrypts
/// the PSK on the device. Sharing a channel from the app uses
/// self-contained links instead and writes nothing here.
class ChannelCryptoService {
  ChannelCryptoService(this._ref);

  final Ref _ref;

  /// Decrypt a PSK from a user's key blob document.
  ///
  /// [keyData] is the Firestore document data from
  /// `shared_channels/{channelId}/keys/{uid}`.
  Future<List<int>?> decryptPskForUser({
    required Map<String, dynamic> keyData,
    required String channelId,
    required String ownerUid,
    required String currentUid,
  }) async {
    try {
      final encryptedB64 = keyData['encryptedPsk'] as String?;
      if (encryptedB64 == null) return null;

      final concatenation = base64Decode(encryptedB64);

      final derivedKey = await _deriveKey(
        channelId: channelId,
        ownerUid: ownerUid,
        targetUid: currentUid,
      );

      final algorithm = AesGcm.with256bits();
      final secretKey = SecretKey(derivedKey);

      // AES-GCM concatenation: nonce (12) + ciphertext + mac (16)
      final secretBox = SecretBox.fromConcatenation(
        concatenation,
        nonceLength: 12,
        macLength: 16,
      );

      final decrypted = await algorithm.decrypt(
        secretBox,
        secretKey: secretKey,
      );

      return decrypted;
    } catch (e) {
      AppLogging.channels('[ChannelCrypto] Decryption failed: $e');
      return null;
    }
  }

  /// Fetch and decrypt the PSK for the current user from a shared channel.
  Future<ChannelConfig?> fetchSecureChannel(String channelId) async {
    final user = _ref.read(currentUserProvider);
    if (user == null) return null;

    final firestore = FirebaseFirestore.instance;

    try {
      // Fetch channel metadata
      final channelDoc = await firestore
          .collection('shared_channels')
          .doc(channelId)
          .get();
      if (!channelDoc.exists) {
        AppLogging.channels('[ChannelCrypto] Channel $channelId not found');
        return null;
      }

      final channelData = channelDoc.data()!;
      final ownerUid = channelData['createdBy'] as String?;
      if (ownerUid == null) return null;

      // Fetch user's encrypted key blob
      final keyDoc = await firestore
          .collection('shared_channels')
          .doc(channelId)
          .collection('keys')
          .doc(user.uid)
          .get();

      if (!keyDoc.exists) {
        AppLogging.channels(
          '[ChannelCrypto] No key blob for user ${user.uid} '
          'in channel $channelId',
        );
        return null;
      }

      final keyData = keyDoc.data()!;

      // Decrypt PSK
      final psk = await decryptPskForUser(
        keyData: keyData,
        channelId: channelId,
        ownerUid: ownerUid,
        currentUid: user.uid,
      );

      if (psk == null) return null;

      return ChannelConfig(
        index: channelData['index'] as int? ?? 0,
        name: channelData['name'] as String? ?? '',
        psk: psk,
        uplink: channelData['uplink'] as bool? ?? false,
        downlink: channelData['downlink'] as bool? ?? false,
        role: channelData['role'] as String? ?? 'SECONDARY',
        // Always 0 - positionPrecision is a per-device preference and must
        // not propagate from the sharer to the recipient.
        positionPrecision: 0,
      );
    } catch (e) {
      AppLogging.channels('[ChannelCrypto] Error fetching channel: $e');
      return null;
    }
  }

  /// Derive a per-user encryption key using HKDF.
  Future<List<int>> _deriveKey({
    required String channelId,
    required String ownerUid,
    required String targetUid,
  }) async {
    final hkdf = Hkdf(hmac: Hmac.sha256(), outputLength: 32);

    // Input keying material of the v1 key blob format.
    final ikm = utf8.encode('$ownerUid:$targetUid:$channelId');

    final derivedKey = await hkdf.deriveKey(
      secretKey: SecretKey(ikm),
      info: utf8.encode('socialmesh-channel-psk-v1'),
    );

    return derivedKey.extractBytes();
  }
}

/// Provider for the channel crypto service.
final channelCryptoServiceProvider = Provider<ChannelCryptoService>((ref) {
  return ChannelCryptoService(ref);
});
