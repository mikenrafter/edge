import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import '../store/core/store_state.dart';
import 'main_upgrade.dart';

bool _preflightsSwept = false;

/// Older builds staged full copies here. Cache access and deletion can fail
/// independently of the store. Attempt cleanup once in this isolate.
Future<void> sweepStorePreflights() async {
  if (_preflightsSwept) return;
  _preflightsSwept = true;
  try {
    await for (final entry in Directory.systemTemp.list(followLinks: false)) {
      if (entry is Directory &&
          p.basename(entry.path).startsWith('store-preflight-')) {
        try {
          await entry.delete(recursive: true);
        } catch (_) {
          // Still try the remaining directories.
        }
      }
    }
  } catch (_) {
    // The cache may be inaccessible even when the store is available.
  }
}

// Android and FFI can return extended SQLite result codes.
int _primaryCode(DatabaseException error) =>
    (error.getResultCode() ?? 0) & 0xff;

bool _corrupt(DatabaseException error) =>
    const {11, 26}.contains(_primaryCode(error));

bool isTransientStoreError(Object error) {
  if (error is FileSystemException) return true;
  if (error is DatabaseException) {
    // sqflite_android 2.4.2+3 drops the CANTOPEN code. Recheck the
    // message prefix and the exception wrapper on a sqflite upgrade.
    if (error.toString().startsWith('DatabaseException(open_failed ') ||
        error.getResultCode() == 776 ||
        const {5, 6, 10, 13, 14}.contains(_primaryCode(error))) {
      return true;
    }
  }
  return _transientOpenError.hasMatch('$error'.toLowerCase());
}

final _transientOpenError = RegExp(
  r'database is locked|database table is locked|sqlite_busy|sqlite_locked'
  r'|disk is full|sqlite_full|disk i/o error|sqlite_ioerr'
  r'|unable to open database file|sqlite_cantopen|open_failed',
);

/// Caller holds main's commit gate if a writer is open. SQLite reads the
/// committed WAL and may rebuild its index. Transient failures escape for
/// retry, and SQLite corruption (11/26) escapes for the caller's recovery.
/// Ordinary judgment leaves main/WAL unchanged. Only 776 permits rollback to
/// the last committed data; platform writer-open metadata may also change.
Future<StoreState?> inspectStoreFile(String path, {
  Future<void> Function(Database)? inspectAdmitted,
}) async {
  if (!await File(path).exists()) return null;
  for (var attempt = 0; ; attempt++) {
    try {
      final db = await openDatabase(path, readOnly: true, singleInstance: false);
      try {
        // Android's SQLiteSession promotes a leading BEGIN to BEGIN EXCLUSIVE.
        // An empty statement lets SQLite handle all three commands directly on
        // this private connection, keeping the snapshot deferred.
        await db.execute(';BEGIN');
        try {
          final state = await judgeDatabase(db);
          if (state == null) await inspectAdmitted?.call(db);
          await db.execute(';COMMIT');
          return state;
        } catch (_) {
          try {
            await db.execute(';ROLLBACK');
          } on DatabaseException {
            // SQLite may already have rolled back. Preserve the original error.
          }
          rethrow;
        }
      } finally {
        await db.close();
      }
    } on DatabaseException catch (error, stack) {
      if (error.getResultCode() == 776) {
        if (attempt != 0) rethrow;
        // Only SQLITE_READONLY_ROLLBACK: Android's writer open may delete a
        // corrupt file, so other READONLY errors and 11/26 never enter here.
        try {
          final recovery = await openDatabase(path, singleInstance: false);
          try {
            await recovery.rawQuery('PRAGMA user_version');
          } finally {
            await recovery.close();
          }
        } catch (failure) {
          if (failure is DatabaseException && _corrupt(failure)) rethrow;
          // A failed rollback alone cannot justify quarantine.
          Error.throwWithStackTrace(error, stack);
        }
        continue;
      }
      if (_corrupt(error) || isTransientStoreError(error)) rethrow;
      // A changed metadata layout alone is no reason to quarantine the file.
      return const StoreUnknown();
    }
  }
}
