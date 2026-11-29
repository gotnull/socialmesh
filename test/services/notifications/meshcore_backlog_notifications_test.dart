// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

import 'package:flutter_test/flutter_test.dart';
import 'package:socialmesh/services/notifications/meshcore_backlog_notifications.dart';

MeshCoreBacklogMessage _channel(int index, String text) =>
    MeshCoreBacklogMessage.channel(
      channelIndex: index,
      conversationName: 'Channel $index',
      senderName: 'Alice',
      text: text,
    );

void main() {
  test('counts per conversation, keeping the latest message', () {
    final backlog = MeshCoreBacklogNotifications()
      ..add(_channel(0, 'one'))
      ..add(
        const MeshCoreBacklogMessage.room(
          pubKeyHex: 'bb01',
          conversationName: 'Hilltop Room',
          text: 'post',
        ),
      )
      ..add(_channel(0, 'two'))
      ..add(_channel(1, 'other'))
      ..add(_channel(0, 'three'));

    final groups = backlog.close();
    expect(groups.map((g) => g.latest.conversationName), [
      'Channel 0',
      'Hilltop Room',
      'Channel 1',
    ]);
    expect(groups.map((g) => g.count), [3, 1, 1]);
    expect(groups.first.latest.text, 'three');
    expect(groups[1].latest.pubKeyHex, 'bb01');
    expect(groups[1].latest.senderName, 'Hilltop Room');
  });

  test('a room and a channel never share a count', () {
    final backlog = MeshCoreBacklogNotifications()
      ..add(_channel(1, 'a'))
      ..add(
        const MeshCoreBacklogMessage.room(
          pubKeyHex: '1',
          conversationName: 'Room',
          text: 'b',
        ),
      );
    expect(backlog.close(), hasLength(2));
  });

  test('after closing, messages are left to notify on their own', () {
    final backlog = MeshCoreBacklogNotifications()..add(_channel(0, 'a'));
    expect(backlog.close(), hasLength(1));
    expect(backlog.add(_channel(0, 'late')), isFalse);
    expect(backlog.close(), hasLength(1));
  });
}
