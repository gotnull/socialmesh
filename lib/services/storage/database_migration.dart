// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)
import 'dart:convert';
import 'dart:io';

import 'package:sqflite_sqlcipher/sqflite.dart';

import '../../core/logging.dart';

/// The 16-byte magic header that prefixes every unencrypted SQLite file: the
/// ASCII text "SQLite format 3" followed by a single NUL byte. A
/// SQLCipher-encrypted file has an encrypted header, so the absence of this
/// magic means the file is already encrypted (or does not exist / is empty).
final List<int> _sqliteMagic = [...utf8.encode('SQLite format 3'), 0];

/// Returns true when [path] is an existing, unencrypted SQLite database - i.e.
/// it still needs to be migrated to an encrypted file.
Future<bool> isPlaintextSqlite(String path) async {
  final file = File(path);
  if (!await file.exists()) return false;
  final raf = await file.open();
  try {
    final header = await raf.read(_sqliteMagic.length);
    if (header.length < _sqliteMagic.length) return false;
    for (var i = 0; i < _sqliteMagic.length; i++) {
      if (header[i] != _sqliteMagic[i]) return false;
    }
    return true;
  } finally {
    await raf.close();
  }
}

/// Recovers from a migration whose final file swap was interrupted by a crash
/// or kill. Must be called BEFORE [isPlaintextSqlite]/[migratePlaintextToEncrypted]
/// so a half-completed swap is resolved without losing data:
///
/// - temp present + original missing → the swap was interrupted after the
///   plaintext file was deleted; the temp holds the complete encrypted copy, so
///   promote it into place.
/// - temp present + original present → the temp is an incomplete export from a
///   migration that never swapped; the original is intact, so discard the temp.
Future<void> recoverInterruptedMigration(String path) async {
  final tmpPath = '$path.enc.tmp';
  if (!await File(tmpPath).exists()) return;

  if (!await File(path).exists()) {
    await _deleteIfExists('$path-wal');
    await _deleteIfExists('$path-shm');
    await File(tmpPath).rename(path);
    AppLogging.storage(
      'DB migration: recovered interrupted swap for ${_basename(path)}',
    );
  } else {
    await _deleteIfExists(tmpPath);
    await _deleteIfExists('$tmpPath-wal');
    await _deleteIfExists('$tmpPath-shm');
  }
}

String _basename(String path) => path.split('/').last;

/// Escapes a value for inline use inside a single-quoted SQL string literal by
/// doubling embedded single quotes. Used only for the ATTACH ... KEY statement,
/// where the SQLCipher passphrase and the app-controlled temp path are inlined.
String _sqlQuote(String value) => "'${value.replaceAll("'", "''")}'";

/// Migrates the plaintext SQLite database at [path] to a SQLCipher-encrypted
/// database in place, keyed with [key], preserving all rows.
///
/// Uses SQLCipher's canonical `sqlcipher_export()` path: open the plaintext
/// source (no passphrase → SQLCipher behaves as plain SQLite), ATTACH a new
/// keyed database, export, then atomically swap the encrypted file over the
/// original.
///
/// Throws on failure WITHOUT touching the original plaintext file, so the
/// caller can fall back to an unencrypted open this session and retry the
/// migration on the next launch - user data is never lost.
Future<void> migratePlaintextToEncrypted({
  required String path,
  required String key,
  required String debugName,
}) async {
  final tmpPath = '$path.enc.tmp';

  // Remove any stale temp file from a previously interrupted migration.
  await _deleteIfExists(tmpPath);
  await _deleteIfExists('$tmpPath-wal');
  await _deleteIfExists('$tmpPath-shm');

  // Open the source WITHOUT a passphrase. With no PRAGMA key issued, SQLCipher
  // reads the existing plaintext database normally and checkpoints any WAL.
  final source = await openDatabase(path);
  try {
    // sqlcipher_export() copies schema + data but NOT the schema-version header.
    // Carry user_version across explicitly, otherwise the encrypted database
    // opens at version 0 and the app re-runs onCreate over already-migrated
    // tables ("table ... already exists").
    final userVersion =
        Sqflite.firstIntValue(await source.rawQuery('PRAGMA user_version')) ??
        0;

    await source.execute(
      'ATTACH DATABASE ${_sqlQuote(tmpPath)} AS encrypted KEY ${_sqlQuote(key)}',
    );
    await source.rawQuery("SELECT sqlcipher_export('encrypted')");
    await source.execute('PRAGMA encrypted.user_version = $userVersion');
    await source.execute('DETACH DATABASE encrypted');
  } finally {
    await source.close();
  }

  // Swap: drop the plaintext original (and its WAL sidecars), promote the
  // encrypted temp file into its place.
  await _deleteIfExists('$path-wal');
  await _deleteIfExists('$path-shm');
  await File(path).delete();
  await File(tmpPath).rename(path);

  AppLogging.storage('DB migration: encrypted $debugName in place');
}

/// SQLite primary result codes for a file that is damaged (`SQLITE_CORRUPT`)
/// or is not a database at all (`SQLITE_NOTADB`).
const int _sqliteCorrupt = 11;
const int _sqliteNotADatabase = 26;

/// Whether [error] reports the database file itself as unusable: damaged, or
/// not a database. Anything else, such as a file the platform withholds until
/// the phone is first unlocked, a lock, a full disk or an upgrade step that
/// throws, can pass or is a fault in the code, and the file stays readable by
/// a later open.
bool isUnusableDatabaseFileError(Object error) {
  if (error is! DatabaseException) return false;
  final code = error.getResultCode();
  if (code == null) return false;
  // Android and the FFI factory report extended codes; the low byte is the
  // primary code on every platform.
  final primary = code & 0xFF;
  return primary == _sqliteCorrupt || primary == _sqliteNotADatabase;
}

/// Recovers a database whose open at [path] failed with [error].
///
/// Only a file SQLite reports as damaged or not a database is replaced, by
/// [openAfterSettingAsideUnreadable], which keeps the original aside. Any
/// other failure is rethrown with the file left exactly as it was, because a
/// later launch can open it: replacing it then would hide the user's data
/// behind an empty store.
Future<Database> reopenAfterSettingAsideIfUnusable({
  required String path,
  required Future<Database> Function() open,
  required Object error,
  required StackTrace stackTrace,
  required void Function() onSetAside,
}) async {
  if (!isUnusableDatabaseFileError(error)) {
    Error.throwWithStackTrace(error, stackTrace);
  }
  return openAfterSettingAsideUnreadable(
    path: path,
    open: open,
    error: error,
    stackTrace: stackTrace,
    onSetAside: onSetAside,
  );
}

/// Recovers from a database at [path] that cannot be read, after [open] has
/// already failed once with [error]: an encrypted file the current key
/// cannot open, or a file SQLite reports as damaged.
///
/// No later launch can read such a file either, and until it moves every
/// session would run without persistence. [open] is retried once after
/// [retryDelay] to rule out a passing lock. If that fails too, the file and
/// its journal and WAL sidecars are renamed to `<name>.unreadable-<millis>`
/// (kept, not deleted) and [open] creates a fresh database in their place. If
/// the fresh open fails as well, the fault is not the file: the new files are
/// removed, the originals are put back, and [error] is rethrown. [onSetAside]
/// runs only when a fresh database replaced the original.
///
/// Call only for a file that exists and is non-empty; for an encrypted store,
/// one that is not plaintext. A file the platform withholds fails that check
/// before reaching here.
Future<Database> openAfterSettingAsideUnreadable({
  required String path,
  required Future<Database> Function() open,
  required Object error,
  required StackTrace stackTrace,
  required void Function() onSetAside,
  Duration retryDelay = const Duration(milliseconds: 500),
}) async {
  await Future<void>.delayed(retryDelay);
  try {
    return await open();
  } catch (retryError) {
    AppLogging.storage(
      'DB recovery: retry failed for ${_basename(path)} ($retryError)',
    );
  }

  final asidePath = '$path.unreadable-${DateTime.now().millisecondsSinceEpoch}';
  const sidecars = ['', '-journal', '-wal', '-shm'];
  final moved = <String>[];
  for (final suffix in sidecars) {
    final file = File('$path$suffix');
    if (await file.exists()) {
      await file.rename('$asidePath$suffix');
      moved.add(suffix);
    }
  }

  try {
    final db = await open();
    AppLogging.session(
      'DB recovery: ${_basename(path)} could not be read; set aside as '
      '${_basename(asidePath)} and started empty',
    );
    onSetAside();
    return db;
  } catch (freshError) {
    AppLogging.storage(
      'DB recovery: fresh open failed for ${_basename(path)} ($freshError), '
      'restoring the original',
    );
    for (final suffix in sidecars) {
      await _deleteIfExists('$path$suffix');
    }
    for (final suffix in moved) {
      await File('$asidePath$suffix').rename('$path$suffix');
    }
    Error.throwWithStackTrace(error, stackTrace);
  }
}

Future<void> _deleteIfExists(String path) async {
  final file = File(path);
  if (await file.exists()) {
    await file.delete();
  }
}
