// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)
import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/logging.dart';
import '../models/mesh_models.dart';
import '../providers/auth_providers.dart';

/// Result of redeeming a channel invite.
class ChannelRedeemResult {
  const ChannelRedeemResult({
    required this.channelId,
    required this.channel,
    required this.alreadyMember,
  });

  final String channelId;
  final ChannelConfig channel;
  final bool alreadyMember;
}

/// Redeems channel invite links that were already sent.
///
/// All operations go through Cloud Functions - the client never
/// reads or writes `channel_invites` documents directly.
class ChannelInviteService {
  ChannelInviteService(this._ref);

  final Ref _ref;

  /// Redeem an invite link.
  ///
  /// [inviteId] is the path segment from the URL.
  /// [inviteSecret] is extracted from the URL fragment (#t=...).
  ///
  /// On success, the server adds the user as a member and creates
  /// their encrypted key blob. Returns channel metadata.
  Future<ChannelRedeemResult> redeemInvite({
    required String inviteId,
    required String inviteSecret,
  }) async {
    final user = _ref.read(currentUserProvider);
    if (user == null) throw StateError('Not authenticated');

    final callable = FirebaseFunctions.instance.httpsCallable(
      'redeemChannelInvite',
    );

    final result = await callable.call<dynamic>({
      'inviteId': inviteId,
      'inviteSecret': inviteSecret,
    });

    final data = Map<String, dynamic>.from(result.data as Map);
    final channelMap = Map<String, dynamic>.from(data['channel'] as Map);
    final channelId = data['channelId'] as String;

    AppLogging.channels(
      '[ChannelInvite] Redeemed invite $inviteId -> channel $channelId',
    );

    return ChannelRedeemResult(
      channelId: channelId,
      channel: ChannelConfig(
        index: channelMap['index'] as int? ?? 0,
        name: channelMap['name'] as String? ?? '',
        psk: const [], // PSK is fetched separately via ChannelCryptoService
        uplink: channelMap['uplink'] as bool? ?? false,
        downlink: channelMap['downlink'] as bool? ?? false,
        role: channelMap['role'] as String? ?? 'SECONDARY',
        // Always 0 - positionPrecision is a per-device preference and must
        // not propagate from the sharer to the recipient.
        positionPrecision: 0,
      ),
      alreadyMember: data['alreadyMember'] as bool? ?? false,
    );
  }
}

/// Provider for the channel invite service.
final channelInviteServiceProvider = Provider<ChannelInviteService>((ref) {
  return ChannelInviteService(ref);
});
