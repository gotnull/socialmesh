// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)
import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:pointycastle/export.dart' as pc;

// Builds a MeshCore group text packet the way the firmware sends one
// (`Utils::encryptThenMAC`, `src/Packet.h`): header, optional transport
// codes, path_len, path, channel hash, 2-byte MAC, AES-128-ECB ciphertext of
// `[timestamp u32 LE][flags][text]` zero-padded to the block size.
Uint8List meshCoreGroupTextPacket({
  required Uint8List psk,
  required int timestampS,
  required String text,
  List<int> path = const [],
  int hashSize = 1,
  int routeType = 0x01,
  int flags = 0,
  int? macOverride,
}) {
  final plain = BytesBuilder()
    ..add(
      Uint8List(4)..buffer.asByteData().setUint32(0, timestampS, Endian.little),
    )
    ..addByte(flags)
    ..add(utf8.encode(text));
  final padded = Uint8List(((plain.length + 15) ~/ 16) * 16)
    ..setRange(0, plain.length, plain.toBytes());
  final key = Uint8List(16)..setRange(0, psk.length.clamp(0, 16), psk);
  final aes = pc.AESEngine()..init(true, pc.KeyParameter(key));
  final cipher = Uint8List(padded.length);
  for (var o = 0; o < padded.length; o += 16) {
    aes.processBlock(padded, o, cipher, o);
  }
  final secret = Uint8List(32)..setRange(0, psk.length.clamp(0, 32), psk);
  final mac = crypto.Hmac(crypto.sha256, secret).convert(cipher).bytes;
  final hops = path.length ~/ hashSize;
  return Uint8List.fromList([
    (0x05 << 2) | routeType,
    if (routeType == 0x00 || routeType == 0x03) ...[1, 2, 3, 4],
    ((hashSize - 1) << 6) | hops,
    ...path,
    crypto.sha256.convert(psk).bytes.first,
    macOverride ?? mac[0],
    mac[1],
    ...cipher,
  ]);
}

/// The payload of a `PUSH_CODE_LOG_RX_DATA` frame carrying [packet].
Uint8List meshCoreLogRxPayload(Uint8List packet) =>
    Uint8List.fromList([40, 0xA0, ...packet]);
