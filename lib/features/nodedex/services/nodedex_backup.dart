// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

// Password-protected NodeDex export file. The key comes from the password
// through Argon2id and the payload is sealed with ChaCha20-Poly1305; every
// header field that decides how the file is read is authenticated. Format,
// parameters and their sources: docs/research/nodedex-export-encryption.

import 'dart:convert';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

import '../models/node_group.dart';
import '../models/nodedex_entry.dart';

/// Everything a NodeDex export carries: entries, groups and which nodes
/// belong to which group.
class NodeDexBackup {
  const NodeDexBackup({
    required this.entries,
    this.groups = const [],
    this.membership = const {},
  });

  final List<NodeDexEntry> entries;
  final List<NodeGroup> groups;
  final Map<int, Set<String>> membership;
}

/// What kind of file the user picked.
enum NodeDexBackupKind {
  /// A password-protected export.
  encrypted,

  /// An unencrypted export written by NodeDex before February 2026.
  unencrypted,

  /// Not a NodeDex export.
  unknown,
}

enum NodeDexBackupError {
  /// The password is wrong or the file was changed or damaged.
  wrongPasswordOrDamaged,

  /// A NodeDex export written by a newer version, or with settings this
  /// version does not accept.
  unsupported,

  /// Not a NodeDex export.
  notNodeDex,
}

class NodeDexBackupException implements Exception {
  const NodeDexBackupException(this.error);

  final NodeDexBackupError error;

  @override
  String toString() => 'NodeDexBackupException(${error.name})';
}

abstract final class NodeDexBackupCodec {
  static const String format = 'socialmesh-nodedex-backup';
  static const int version = 1;
  static const int minPasswordLength = 8;

  static const String _kdfName = 'argon2id';
  static const String _cipherName = 'chacha20-poly1305';

  // OWASP baseline for Argon2id: 19 MiB, 2 passes, 1 lane.
  static const int _memoryKiB = 19456;
  static const int _iterations = 2;
  static const int _parallelism = 1;

  // Upper bounds for parameters read from a file, so a crafted file cannot
  // exhaust the phone.
  static const int _maxMemoryKiB = 262144;
  static const int _maxIterations = 10;
  static const int _maxParallelism = 4;

  static const int _saltLength = 16;
  static const int _nonceLength = 12;
  static const int _macLength = 16;

  /// Encrypt [backup] with [password]. The key derivation runs off the UI
  /// isolate.
  static Future<Uint8List> encrypt(
    NodeDexBackup backup,
    String password, {
    Random? random,
  }) {
    final plaintext = utf8.encode(jsonEncode(_payloadToJson(backup)));
    final rnd = random ?? Random.secure();
    final salt = _randomBytes(rnd, _saltLength);
    final nonce = _randomBytes(rnd, _nonceLength);
    return Isolate.run(() => _seal(plaintext, password, salt, nonce));
  }

  /// What kind of file [bytes] holds, without needing a password.
  static NodeDexBackupKind inspect(List<int> bytes) {
    final Object? decoded;
    try {
      decoded = jsonDecode(utf8.decode(bytes));
    } on FormatException {
      return NodeDexBackupKind.unknown;
    }
    if (decoded is List) return NodeDexBackupKind.unencrypted;
    if (decoded is Map && decoded['format'] == format) {
      return NodeDexBackupKind.encrypted;
    }
    return NodeDexBackupKind.unknown;
  }

  /// Decrypt an encrypted export. Throws [NodeDexBackupException].
  static Future<NodeDexBackup> decrypt(List<int> bytes, String password) async {
    final _Header header;
    try {
      header = _Header.parse(utf8.decode(bytes));
    } on NodeDexBackupException {
      rethrow;
    } on Object {
      throw const NodeDexBackupException(NodeDexBackupError.notNodeDex);
    }
    final plaintext = await Isolate.run(() => _open(header, password));
    if (plaintext == null) {
      throw const NodeDexBackupException(
        NodeDexBackupError.wrongPasswordOrDamaged,
      );
    }
    return _payloadFromBytes(plaintext);
  }

  /// Read an unencrypted export written before February 2026.
  static NodeDexBackup readUnencrypted(List<int> bytes) {
    try {
      return NodeDexBackup(
        entries: NodeDexEntry.decodeList(utf8.decode(bytes)),
      );
    } on Object {
      throw const NodeDexBackupException(NodeDexBackupError.notNodeDex);
    }
  }

  // ---------------------------------------------------------------------------

  static Future<Uint8List> _seal(
    List<int> plaintext,
    String password,
    List<int> salt,
    List<int> nonce,
  ) async {
    final header = _Header(
      memoryKiB: _memoryKiB,
      iterations: _iterations,
      parallelism: _parallelism,
      salt: salt,
      nonce: nonce,
      data: const [],
    );
    final box = await Chacha20.poly1305Aead().encrypt(
      plaintext,
      secretKey: await header.deriveKey(password),
      nonce: nonce,
      aad: header.associatedData,
    );
    final sealed = header.withData([...box.cipherText, ...box.mac.bytes]);
    return Uint8List.fromList(utf8.encode(jsonEncode(sealed.toJson())));
  }

  static Future<List<int>?> _open(_Header header, String password) async {
    final cipherText = header.data.sublist(0, header.data.length - _macLength);
    final mac = Mac(header.data.sublist(header.data.length - _macLength));
    try {
      return await Chacha20.poly1305Aead().decrypt(
        SecretBox(cipherText, nonce: header.nonce, mac: mac),
        secretKey: await header.deriveKey(password),
        aad: header.associatedData,
      );
    } on SecretBoxAuthenticationError {
      return null;
    }
  }

  static Map<String, Object> _payloadToJson(NodeDexBackup backup) => {
    'entries': [for (final e in backup.entries) e.toJson()],
    'groups': [
      for (final g in backup.groups)
        {
          'id': g.id,
          'name': g.name,
          'colorValue': g.colorValue,
          'iconKey': g.iconKey,
          'sortOrder': g.sortOrder,
          'createdAtMs': g.createdAtMs,
          'updatedAtMs': g.updatedAtMs,
        },
    ],
    'membership': {
      for (final m in backup.membership.entries) '${m.key}': m.value.toList(),
    },
  };

  static NodeDexBackup _payloadFromBytes(List<int> bytes) {
    try {
      final json = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
      return NodeDexBackup(
        entries: [
          for (final e in json['entries'] as List<dynamic>)
            NodeDexEntry.fromJson(e as Map<String, dynamic>),
        ],
        groups: [
          for (final g in (json['groups'] as List<dynamic>? ?? const []))
            NodeGroup(
              id: (g as Map<String, dynamic>)['id'] as String,
              name: g['name'] as String,
              colorValue: g['colorValue'] as int,
              iconKey: g['iconKey'] as String,
              sortOrder: g['sortOrder'] as int? ?? 0,
              createdAtMs: g['createdAtMs'] as int,
              updatedAtMs: g['updatedAtMs'] as int,
            ),
        ],
        membership: {
          for (final m
              in (json['membership'] as Map<String, dynamic>? ?? const {})
                  .entries)
            int.parse(m.key): {
              for (final id in m.value as List<dynamic>) id as String,
            },
        },
      );
    } on Object {
      throw const NodeDexBackupException(NodeDexBackupError.notNodeDex);
    }
  }

  static List<int> _randomBytes(Random random, int length) =>
      List<int>.generate(length, (_) => random.nextInt(256));
}

class _Header {
  const _Header({
    required this.memoryKiB,
    required this.iterations,
    required this.parallelism,
    required this.salt,
    required this.nonce,
    required this.data,
  });

  factory _Header.parse(String text) {
    final json = jsonDecode(text) as Map<String, dynamic>;
    if (json['format'] != NodeDexBackupCodec.format) {
      throw const NodeDexBackupException(NodeDexBackupError.notNodeDex);
    }
    final kdf = json['kdf'] as Map<String, dynamic>;
    final header = _Header(
      memoryKiB: kdf['memoryKiB'] as int,
      iterations: kdf['iterations'] as int,
      parallelism: kdf['parallelism'] as int,
      salt: base64Decode(kdf['salt'] as String),
      nonce: base64Decode(json['nonce'] as String),
      data: base64Decode(json['data'] as String),
    );
    final supported =
        json['version'] == NodeDexBackupCodec.version &&
        kdf['name'] == NodeDexBackupCodec._kdfName &&
        json['cipher'] == NodeDexBackupCodec._cipherName &&
        header.memoryKiB >= 8 * header.parallelism &&
        header.memoryKiB <= NodeDexBackupCodec._maxMemoryKiB &&
        header.iterations >= 1 &&
        header.iterations <= NodeDexBackupCodec._maxIterations &&
        header.parallelism >= 1 &&
        header.parallelism <= NodeDexBackupCodec._maxParallelism &&
        header.salt.length >= NodeDexBackupCodec._saltLength &&
        header.nonce.length == NodeDexBackupCodec._nonceLength &&
        header.data.length >= NodeDexBackupCodec._macLength;
    if (!supported) {
      throw const NodeDexBackupException(NodeDexBackupError.unsupported);
    }
    return header;
  }

  final int memoryKiB;
  final int iterations;
  final int parallelism;
  final List<int> salt;
  final List<int> nonce;
  final List<int> data;

  _Header withData(List<int> value) => _Header(
    memoryKiB: memoryKiB,
    iterations: iterations,
    parallelism: parallelism,
    salt: salt,
    nonce: nonce,
    data: value,
  );

  // Binds everything that decides how the file is read.
  List<int> get associatedData => utf8.encode(
    '${NodeDexBackupCodec.format}/${NodeDexBackupCodec.version}/'
    '${NodeDexBackupCodec._kdfName}/$memoryKiB/$iterations/$parallelism/'
    '${NodeDexBackupCodec._cipherName}/${base64Encode(salt)}/'
    '${base64Encode(nonce)}',
  );

  Future<SecretKey> deriveKey(String password) => Argon2id(
    parallelism: parallelism,
    memory: memoryKiB,
    iterations: iterations,
    hashLength: 32,
  ).deriveKey(secretKey: SecretKey(utf8.encode(password)), nonce: salt);

  Map<String, Object> toJson() => {
    'format': NodeDexBackupCodec.format,
    'version': NodeDexBackupCodec.version,
    'kdf': {
      'name': NodeDexBackupCodec._kdfName,
      'memoryKiB': memoryKiB,
      'iterations': iterations,
      'parallelism': parallelism,
      'salt': base64Encode(salt),
    },
    'cipher': NodeDexBackupCodec._cipherName,
    'nonce': base64Encode(nonce),
    'data': base64Encode(data),
  };
}
