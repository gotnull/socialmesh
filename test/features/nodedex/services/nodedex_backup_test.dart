// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:socialmesh/features/nodedex/models/node_group.dart';
import 'package:socialmesh/features/nodedex/models/nodedex_entry.dart';
import 'package:socialmesh/features/nodedex/services/nodedex_backup.dart';

void main() {
  final entry = NodeDexEntry(
    nodeNum: 42,
    firstSeen: DateTime(2026, 1, 1),
    lastSeen: DateTime(2026, 12, 1),
    userNote: 'roof repeater',
    localNickname: 'Roof',
    encounters: [
      EncounterRecord(
        timestamp: DateTime(2026, 12, 1),
        latitude: -33.86,
        longitude: 151.2,
      ),
    ],
  );
  const group = NodeGroup(
    id: 'g1',
    name: 'Repeaters',
    colorValue: 0xFF00FF00,
    iconKey: 'star',
    sortOrder: 2,
    createdAtMs: 1,
    updatedAtMs: 2,
  );
  final backup = NodeDexBackup(
    entries: [entry],
    groups: const [group],
    membership: const {
      42: {'g1'},
    },
  );

  test('an export opens with its password and keeps everything', () async {
    final bytes = await NodeDexBackupCodec.encrypt(backup, 'correct horse');

    expect(NodeDexBackupCodec.inspect(bytes), NodeDexBackupKind.encrypted);
    expect(utf8.decode(bytes), isNot(contains('roof repeater')));

    final opened = await NodeDexBackupCodec.decrypt(bytes, 'correct horse');
    expect(opened.entries.single.userNote, 'roof repeater');
    expect(opened.entries.single.localNickname, 'Roof');
    expect(opened.entries.single.encounters.single.latitude, -33.86);
    expect(opened.groups.single, group);
    expect(opened.membership, {
      42: {'g1'},
    });
  });

  test('a wrong password opens nothing', () async {
    final bytes = await NodeDexBackupCodec.encrypt(backup, 'correct horse');

    await expectLater(
      NodeDexBackupCodec.decrypt(bytes, 'wrong horse'),
      throwsA(
        isA<NodeDexBackupException>().having(
          (e) => e.error,
          'error',
          NodeDexBackupError.wrongPasswordOrDamaged,
        ),
      ),
    );
  });

  test('a changed header fails authentication', () async {
    final bytes = await NodeDexBackupCodec.encrypt(backup, 'correct horse');
    final json = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
    (json['kdf'] as Map<String, dynamic>)['iterations'] = 3;

    await expectLater(
      NodeDexBackupCodec.decrypt(
        utf8.encode(jsonEncode(json)),
        'correct horse',
      ),
      throwsA(
        isA<NodeDexBackupException>().having(
          (e) => e.error,
          'error',
          NodeDexBackupError.wrongPasswordOrDamaged,
        ),
      ),
    );
  });

  test('parameters outside the accepted range are refused', () async {
    final bytes = await NodeDexBackupCodec.encrypt(backup, 'correct horse');
    final json = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
    (json['kdf'] as Map<String, dynamic>)['memoryKiB'] = 1 << 30;

    await expectLater(
      NodeDexBackupCodec.decrypt(
        utf8.encode(jsonEncode(json)),
        'correct horse',
      ),
      throwsA(
        isA<NodeDexBackupException>().having(
          (e) => e.error,
          'error',
          NodeDexBackupError.unsupported,
        ),
      ),
    );
  });

  test('reads an unencrypted export from earlier versions', () {
    final bytes = utf8.encode(NodeDexEntry.encodeList([entry]));

    expect(NodeDexBackupCodec.inspect(bytes), NodeDexBackupKind.unencrypted);
    final read = NodeDexBackupCodec.readUnencrypted(bytes);
    expect(read.entries.single.userNote, 'roof repeater');
    expect(read.groups, isEmpty);
  });

  test('anything else is not a NodeDex export', () {
    expect(
      NodeDexBackupCodec.inspect(utf8.encode('{"hello": 1}')),
      NodeDexBackupKind.unknown,
    );
    expect(
      NodeDexBackupCodec.inspect(utf8.encode('not json')),
      NodeDexBackupKind.unknown,
    );
  });
}
