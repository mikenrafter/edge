import 'package:sqflite/sqflite.dart' show Database;

Future<void> configureDatabase(
  Database db, {
  required int walSizeLimitBytes,
  required int busyTimeoutMs,
  required void Function(String) log,
}) async {
  // WRITE PERFORMANCE. The default rollback journal (journal_mode=delete)
  // with synchronous=FULL fsyncs the whole DB on every commit — brutal for
  // the high-volume sync-ingest and the raw re-decode migration on a large
  // ledger. WAL + synchronous=NORMAL is the standard mobile config: writers
  // append to a -wal file and don't block readers, with one fsync per
  // checkpoint instead of per commit. journal_mode is persistent per-file;
  // synchronous/cache_size are per-connection so we set them every open.
  // Durability trade-off under NORMAL: a crash/power-loss can lose only the
  // last uncheckpointed transactions, never corrupt the DB — fine here since
  // raw is re-syncable from the band and derived is recomputable.
  //
  // CRITICAL: a perf PRAGMA must NEVER prevent the DB from opening (a throw
  // here fails openDatabase → the app is stuck on the loading screen). And
  // `PRAGMA journal_mode=WAL` RETURNS A ROW ("wal"), so on the iOS sqflite
  // Darwin backend it MUST be issued via rawQuery — `execute()` on a
  // value-returning pragma throws DatabaseException("not an error") and
  // bricks the open (confirmed on device). So: rawQuery + try/catch.
  try {
    await db.rawQuery('PRAGMA journal_mode=WAL');
  } catch (_) {
    /* keep the default journal — this is a perf tweak, not a requirement */
  }
  // DISK. A checkpoint copies the -wal into the database and the next
  // write starts over at its head, but the FILE keeps its high-water
  // mark. One big transaction (a VACUUM writes every page through it, a
  // backlog drain) left a -wal as large as the database for good. With
  // a limit the file is truncated back each time it restarts, on this
  // connection and on an existing install's oversized -wal alike.
  // Per-connection, and it returns a row: rawQuery, never fatal.
  try {
    await db.rawQuery('PRAGMA journal_size_limit=$walSizeLimitBytes');
  } catch (_) {
    /* non-fatal */
  }
  // CONCURRENCY. WAL lets readers run alongside one writer, but there is
  // still only ONE writer: the foreground connection and the background
  // sync isolate each open their own handle to this file (both through
  // here), so when one holds the write lock the other's write contends for
  // it. busy_timeout defaults to 0, so the loser fails INSTANTLY with
  // SQLITE_BUSY ("database is locked") instead of waiting — the exact crash
  // a user hit importing a backup while a sync was mid-drain (#1048). A
  // timeout makes the blocked writer retry for up to this long first, which
  // is enough to ride out a sync's batched commits. Per-connection, and it
  // returns a row (the value): rawQuery, never fatal — same rules as above.
  // ponytail: ceiling — a SINGLE transaction that holds the write lock
  // longer than this still loses; the upgrade path if that ever bites is a
  // real import/sync mutex, not a bigger number.
  try {
    await db.rawQuery('PRAGMA busy_timeout=$busyTimeoutMs');
  } catch (e) {
    // Non-fatal, but say so: without it a contended write fails at once.
    log('[db] busy_timeout not applied: $e');
  }
  try {
    await db.execute('PRAGMA synchronous=NORMAL');
    // ~40 MB page cache (negative = KiB) so hot b-tree pages stay resident
    // on a 150 MB+ DB instead of being re-read from disk each query.
    await db.execute('PRAGMA cache_size=-40000');
  } catch (_) {
    /* non-fatal */
  }
}

typedef SchemaCreator = Future<void> Function(Database);

Future<void> createSchema(Database db, List<SchemaCreator> steps) async {
  for (final step in steps) {
    await step(db);
  }
}
