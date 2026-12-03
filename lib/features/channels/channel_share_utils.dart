// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

import 'dart:convert';

import 'package:flutter/material.dart';

import '../../core/l10n/l10n_extension.dart';
import '../../core/widgets/qr_share_sheet.dart';
import '../../generated/meshtastic/channel.pb.dart' as channel_pb;
import '../../generated/meshtastic/channel.pbenum.dart' as channel_pbenum;
import '../../models/mesh_models.dart';

/// A self-contained channel link: the channel settings (name, PSK, index,
/// role) protobuf-encoded and base64url-encoded into the URL itself, so it
/// works offline and nothing is stored anywhere but the link.
String channelShareUrl(ChannelConfig channel) {
  final channelSettings = channel_pb.ChannelSettings()..name = channel.name;

  if (channel.psk.isNotEmpty) {
    channelSettings.psk = channel.psk;
  }

  final proto = channel_pb.Channel()
    ..index = channel.index
    ..settings = channelSettings
    ..role = channel.index == 0
        ? channel_pbenum.Channel_Role.PRIMARY
        : channel_pbenum.Channel_Role.SECONDARY;

  final bytes = proto.writeToBuffer();
  final encoded = base64Encode(bytes).replaceAll('+', '-').replaceAll('/', '_');
  return 'socialmesh://channel/$encoded'; // lint-allow: hardcoded-string
}

/// Shows the channel QR code with a share action. The QR code and the
/// shared link both carry the channel in [channelShareUrl].
Future<void> showChannelShareSheet(
  BuildContext context,
  ChannelConfig channel, {
  String? displayTitle,
}) {
  final channelName =
      displayTitle ??
      (channel.name.isEmpty
          ? context.l10n.channelShareDefaultName(channel.index)
          : channel.name);
  final url = channelShareUrl(channel);

  return QrShareSheet.show(
    context: context,
    title: context.l10n.channelShareTitle,
    subtitle: channelName,
    qrData: url,
    infoText: context.l10n.channelShareQrInfo,
    shareUrl: url,
    shareSubject: context.l10n.channelShareSubject(channelName),
    shareMessage: context.l10n.channelShareMessage,
  );
}
