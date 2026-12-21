// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

// A channel message read from a received raw packet, for the path it took.
//
// The companion radio pushes every packet it receives as
// `PUSH_CODE_LOG_RX_DATA 0x88`: `[snr x4 int8][rssi int8][raw packet]`
// (`examples/companion_radio/MyMesh.cpp` `logRxRaw`). The raw packet is the
// header byte (route type bits 0-1, payload type bits 2-5), four transport
// code bytes for the two transport route types, `path_len` (low 6 bits the
// hop count, top 2 bits the hash width minus 1), the path, then the payload
// (`src/Packet.h`). A group text payload is the channel hash (first byte of
// SHA-256 of the channel key), a 2-byte MAC (HMAC-SHA256 over the ciphertext
// with the key zero-padded to 32 bytes) and AES-128-ECB ciphertext of
// `[timestamp u32 LE][flags][text]` (`Utils::MACThenDecrypt`). The channel
// message response the radio queues later carries the hop count but not the
// path, so the path is read here.

import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:pointycastle/export.dart' as pc;

import '../../../models/meshcore_channel.dart';

/// A plain-text channel message decoded from a received flood packet.
class MeshCoreRxGroupText {
  const MeshCoreRxGroupText({
    required this.channelIndex,
    required this.timestampS,
    required this.text,
    required this.pathBytes,
    required this.pathHashSize,
  });

  final int channelIndex;

  /// Sender timestamp, Unix seconds.
  final int timestampS;

  /// The text as sent, sender name prefix included.
  final String text;

  /// The repeater hashes the packet passed, in order, [pathHashSize] bytes
  /// each.
  final Uint8List pathBytes;
  final int pathHashSize;

  static const int _payloadTypeGroupText = 0x05;
  static const int _routeTransportFlood = 0x00;
  static const int _routeFlood = 0x01;
  static const int _logRxPrefixBytes = 2;
  static const int _macBytes = 2;
  static const int _blockBytes = 16;

  /// Decodes the payload of a `PUSH_CODE_LOG_RX_DATA` frame. Null unless it
  /// is a flood-routed plain-text group message for one of [channels] whose
  /// MAC verifies.
  static MeshCoreRxGroupText? fromLogRxPayload(
    Uint8List payload,
    Iterable<MeshCoreChannel> channels,
  ) {
    if (payload.length <= _logRxPrefixBytes) return null;
    return fromRawPacket(payload.sublist(_logRxPrefixBytes), channels);
  }

  static MeshCoreRxGroupText? fromRawPacket(
    Uint8List packet,
    Iterable<MeshCoreChannel> channels,
  ) {
    if (packet.isEmpty) return null;
    final header = packet[0];
    if ((header >> 2) & 0x0F != _payloadTypeGroupText) return null;
    final routeType = header & 0x03;
    if (routeType != _routeFlood && routeType != _routeTransportFlood) {
      return null;
    }
    var i = 1;
    if (routeType == _routeTransportFlood) i += 4;
    if (i >= packet.length) return null;
    final pathLen = packet[i++];
    final hashSize = (pathLen >> 6) + 1;
    final pathBytesLen = (pathLen & 0x3F) * hashSize;
    if (i + pathBytesLen + 1 + _macBytes + _blockBytes > packet.length) {
      return null;
    }
    final pathBytes = Uint8List.fromList(packet.sublist(i, i + pathBytesLen));
    i += pathBytesLen;

    final channelHash = packet[i++];
    final mac = packet.sublist(i, i + _macBytes);
    final cipherText = packet.sublist(i + _macBytes);
    if (cipherText.length % _blockBytes != 0) return null;

    for (final channel in channels) {
      final psk = channel.psk;
      if (psk.isEmpty) continue;
      if (crypto.sha256.convert(psk).bytes.first != channelHash) continue;
      final plain = _macThenDecrypt(psk, mac, cipherText);
      if (plain == null || plain.length < 5) continue;
      // Flags carry the text type in their top six bits; only plain text.
      if (plain[4] >> 2 != 0) return null;
      var end = 5;
      while (end < plain.length && plain[end] != 0) {
        end++;
      }
      final String text;
      try {
        text = utf8.decode(plain.sublist(5, end));
      } on FormatException {
        return null;
      }
      return MeshCoreRxGroupText(
        channelIndex: channel.index,
        timestampS: ByteData.sublistView(
          plain,
          0,
          4,
        ).getUint32(0, Endian.little),
        text: text,
        pathBytes: pathBytes,
        pathHashSize: hashSize,
      );
    }
    return null;
  }

  static Uint8List? _macThenDecrypt(
    Uint8List psk,
    Uint8List mac,
    Uint8List cipherText,
  ) {
    final secret = Uint8List(32)..setRange(0, psk.length.clamp(0, 32), psk);
    final digest = crypto.Hmac(crypto.sha256, secret).convert(cipherText).bytes;
    if (digest[0] != mac[0] || digest[1] != mac[1]) return null;
    final key = Uint8List(_blockBytes)
      ..setRange(0, psk.length.clamp(0, _blockBytes), psk);
    final cipher = pc.AESEngine()..init(false, pc.KeyParameter(key));
    final out = Uint8List(cipherText.length);
    for (var o = 0; o < cipherText.length; o += _blockBytes) {
      cipher.processBlock(cipherText, o, out, o);
    }
    return out;
  }
}
