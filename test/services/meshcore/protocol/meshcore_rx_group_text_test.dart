// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:socialmesh/models/meshcore_channel.dart';
import 'package:socialmesh/services/meshcore/protocol/meshcore_rx_group_text.dart';

import '../../../support/meshcore_group_text_packet.dart';

// The MeshCore public channel key.
final _publicPsk = Uint8List.fromList([
  0x8b, 0x33, 0x87, 0xe9, 0xc5, 0xcd, 0xea, 0x6a, //
  0xc9, 0xe5, 0xed, 0xba, 0xa1, 0x15, 0xcd, 0x72,
]);
final _otherPsk = Uint8List.fromList(List.generate(16, (i) => i + 1));

final _channels = [
  MeshCoreChannel(index: 0, name: 'Public', psk: _publicPsk),
  MeshCoreChannel(index: 3, name: '#test', psk: _otherPsk),
];

void main() {
  test('reads channel, timestamp, text and path of a flood packet', () {
    final rx = MeshCoreRxGroupText.fromLogRxPayload(
      meshCoreLogRxPayload(
        meshCoreGroupTextPacket(
          psk: _otherPsk,
          timestampS: 1797578000,
          text: 'BGruenauBot: Pong!',
          path: [0x9d, 0xe2, 0x93],
        ),
      ),
      _channels,
    )!;
    expect(rx.channelIndex, 3);
    expect(rx.timestampS, 1797578000);
    expect(rx.text, 'BGruenauBot: Pong!');
    expect(rx.pathBytes, [0x9d, 0xe2, 0x93]);
    expect(rx.pathHashSize, 1);
  });

  test('reads 2-byte repeater hashes and transport flood packets', () {
    final rx = MeshCoreRxGroupText.fromRawPacket(
      meshCoreGroupTextPacket(
        psk: _publicPsk,
        timestampS: 1,
        text: 'a: b',
        path: [0x9d, 0x01, 0xe2, 0x02],
        hashSize: 2,
        routeType: 0x00,
      ),
      _channels,
    )!;
    expect(rx.channelIndex, 0);
    expect(rx.pathBytes, [0x9d, 0x01, 0xe2, 0x02]);
    expect(rx.pathHashSize, 2);
  });

  test('a packet heard direct from the sender has an empty path', () {
    final rx = MeshCoreRxGroupText.fromRawPacket(
      meshCoreGroupTextPacket(psk: _publicPsk, timestampS: 1, text: 'a: b'),
      _channels,
    )!;
    expect(rx.pathBytes, isEmpty);
  });

  test('null for an unknown channel, a bad MAC, direct routing, '
      'another payload type or a non-plain text type', () {
    MeshCoreRxGroupText? decode(Uint8List packet) =>
        MeshCoreRxGroupText.fromRawPacket(packet, _channels);

    expect(
      decode(
        meshCoreGroupTextPacket(
          psk: Uint8List.fromList(List.filled(16, 0x55)),
          timestampS: 1,
          text: 'a: b',
        ),
      ),
      isNull,
    );
    final good = meshCoreGroupTextPacket(
      psk: _publicPsk,
      timestampS: 1,
      text: 'a: b',
    );
    expect(
      decode(
        meshCoreGroupTextPacket(
          psk: _publicPsk,
          timestampS: 1,
          text: 'a: b',
          macOverride: good[3] ^ 0xFF,
        ),
      ),
      isNull,
    );
    expect(
      decode(
        meshCoreGroupTextPacket(
          psk: _publicPsk,
          timestampS: 1,
          text: 'a: b',
          routeType: 0x02,
        ),
      ),
      isNull,
    );
    expect(
      decode(Uint8List.fromList([0x04 << 2 | 0x01, ...good.sublist(1)])),
      isNull,
    );
    expect(
      decode(
        meshCoreGroupTextPacket(
          psk: _publicPsk,
          timestampS: 1,
          text: 'a: b',
          flags: 1 << 2,
        ),
      ),
      isNull,
    );
  });

  test('null for truncated input', () {
    expect(
      MeshCoreRxGroupText.fromLogRxPayload(Uint8List(2), _channels),
      isNull,
    );
    final good = meshCoreGroupTextPacket(
      psk: _publicPsk,
      timestampS: 1,
      text: 'a: b',
    );
    expect(
      MeshCoreRxGroupText.fromRawPacket(good.sublist(0, 10), _channels),
      isNull,
    );
  });
}
