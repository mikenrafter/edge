part of 'db.dart';

// Handle-scoped raw and sync schema helpers. LocalDb retains transaction entry.

Future<void> _ldbCreateSyncCursor(DatabaseExecutor db) async {
  await db.execute('''
      CREATE TABLE IF NOT EXISTS sync_cursor (
        name TEXT PRIMARY KEY,
        value TEXT,
        updated_at INTEGER NOT NULL
      )
    ''');
}

Future<void> _ldbCreateSyncState(DatabaseExecutor db) async {
  await db.execute('''
      CREATE TABLE IF NOT EXISTS sync_ledger (
        chunk_id TEXT PRIMARY KEY,
        kind TEXT NOT NULL,
        status TEXT NOT NULL,
        created_at INTEGER NOT NULL,
        updated_at INTEGER NOT NULL,
        acked_at INTEGER,
        last_error TEXT,
        meta_json TEXT NOT NULL DEFAULT '{}'
      )
    ''');
  await db.execute('''
      CREATE TABLE IF NOT EXISTS sync_quarantine (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        kind TEXT NOT NULL,
        payload_json TEXT NOT NULL,
        reason TEXT NOT NULL,
        created_at INTEGER NOT NULL
      )
    ''');
  await db.execute(
    'CREATE INDEX IF NOT EXISTS idx_sync_quarantine_created ON sync_quarantine(created_at)',
  );
}

Future<void> _ldbEnsureSyncStateSchema(Database db) async {
  await LocalDb._ensureSyncCursorSchema(db);
  await LocalDb._ensureSyncLedgerSchema(db);
  await LocalDb._ensureSyncQuarantineSchema(db);
}

Future<void> _ldbEnsureSyncCursorSchema(Database db) =>
    LocalDb._migrateLegacyTable(
      db,
      table: 'sync_cursor',
      isCurrent: (c) =>
          c.contains('name') &&
          c.contains('value') &&
          c.contains('updated_at'),
      create: LocalDb._createSyncCursor,
      copy: (ex, legacyRows, now) async {
        for (final row in legacyRows) {
          final name = row['name'] as String?;
          if (name == null || name.isEmpty) continue;
          await ex.insert('sync_cursor', {
            'name': name,
            'value': row['value']?.toString(),
            'updated_at': (row['updated_at'] as num?)?.toInt() ?? now,
          }, conflictAlgorithm: ConflictAlgorithm.replace);
        }
      },
    );

Future<void> _ldbEnsureSyncLedgerSchema(Database db) =>
    LocalDb._migrateLegacyTable(
      db,
      table: 'sync_ledger',
      isCurrent: (c) => c.contains('chunk_id'),
      create: LocalDb._createSyncState,
      copy: (ex, legacyRows, now) async {
        for (final row in legacyRows) {
          final meta = <String, dynamic>{
            'last_batch_token': row['last_batch_token'],
            'last_batch_id': row['last_batch_id'],
            'last_batch_records': row['last_batch_records'],
            'last_history_complete_at': row['last_history_complete_at'],
            'last_trim_cutoff_ms': row['last_trim_cutoff_ms'],
            'last_trimmed_at': row['last_trimmed_at'],
            if (row['note'] != null) 'legacy_note': row['note'],
          };
          await ex.insert('sync_ledger', {
            'chunk_id': (row['id'] as String?) ?? 'capture',
            'kind': 'historical',
            'status': row['last_history_complete_at'] != null
                ? 'complete'
                : row['last_batch_acked_at'] != null
                ? 'acknowledged'
                : 'legacy',
            'created_at': (row['updated_at'] as num?)?.toInt() ?? now,
            'updated_at': (row['updated_at'] as num?)?.toInt() ?? now,
            'acked_at': (row['last_batch_acked_at'] as num?)?.toInt(),
            'last_error': null,
            'meta_json': jsonEncode(meta),
          }, conflictAlgorithm: ConflictAlgorithm.replace);
        }
      },
    );

Future<void> _ldbEnsureSyncQuarantineSchema(Database db) =>
    LocalDb._migrateLegacyTable(
      db,
      table: 'sync_quarantine',
      isCurrent: (c) => c.contains('payload_json'),
      create: LocalDb._createSyncState,
      // `id INTEGER PRIMARY KEY AUTOINCREMENT` — no natural key to REPLACE
      // on, so a resume must not re-copy into a destination that already has
      // rows or the quarantine log would double on every retry.
      copyOnlyIntoEmpty: true,
      copy: (ex, legacyRows, now) async {
        for (final row in legacyRows) {
          await ex.insert('sync_quarantine', {
            'kind': (row['source_role'] as String?) ?? 'legacy',
            'payload_json': jsonEncode({
              'fingerprint': row['fingerprint'],
              'packet_type': row['packet_type'],
              'hex': row['hex'],
              'counter': row['counter'],
              'captured_at': row['captured_at'],
            }),
            'reason': (row['reason'] as String?) ?? 'legacy_migrated',
            'created_at': (row['created_at'] as num?)?.toInt() ?? now,
          });
        }
      },
    );

Future<void> _ldbCreateEvents(Database db, String kPrimaryDeviceId) async {
  await db.execute('''
      CREATE TABLE IF NOT EXISTS events (
        device_id TEXT NOT NULL DEFAULT '$kPrimaryDeviceId',
        hex TEXT NOT NULL,
        event_id INTEGER,
        ts INTEGER,
        captured_at INTEGER NOT NULL,
        PRIMARY KEY (device_id, hex)
      )
    ''');
  // The PK is the frame hex, so a `ts` window (the timeline's day query, and
  // the retention prune) was a full table scan. Cheap to build — `events` is
  // pruned to the retention window.
  await db.execute('CREATE INDEX IF NOT EXISTS idx_events_ts ON events(ts)');
}

Future<void> _ldbCreateLegacyRawArchive(Database db, String kPrimaryDeviceId) async {
  await db.execute('''
      CREATE TABLE IF NOT EXISTS raw_archive (
        device_id TEXT NOT NULL DEFAULT '$kPrimaryDeviceId',
        hex TEXT NOT NULL,
        counter INTEGER,
        packet_type INTEGER NOT NULL,
        rec_ts INTEGER,
        captured_at INTEGER NOT NULL,
        reason TEXT NOT NULL,
        PRIMARY KEY (device_id, hex)
      )
    ''');
  await db.execute(
    'CREATE INDEX IF NOT EXISTS idx_raw_archive_captured '
    'ON raw_archive(captured_at DESC)',
  );
}

Future<void> _ldbCreateRawArchiveFrames(Database db, String rawArchiveTable, String kPrimaryDeviceId) async {
  await db.execute('''
      CREATE TABLE IF NOT EXISTS $rawArchiveTable (
        device_id TEXT NOT NULL DEFAULT '$kPrimaryDeviceId',
        hash BLOB NOT NULL,
        counter INTEGER,
        packet_type INTEGER NOT NULL,
        rec_ts INTEGER,
        captured_at INTEGER NOT NULL,
        reason TEXT NOT NULL,
        hex TEXT,
        frame BLOB,
        UNIQUE (device_id, hash)
      )
    ''');
  // Same name as the old table's index. An older build opening this file
  // runs `CREATE INDEX IF NOT EXISTS idx_raw_archive_captured ON
  // raw_archive`, which the existing name turns into a no-op instead of an
  // attempt to index a view (which fails the open).
  await db.execute(
    'CREATE INDEX IF NOT EXISTS idx_raw_archive_captured '
    'ON $rawArchiveTable(captured_at DESC)',
  );
  // Every reader filters on reason (the re-drive, the vendor inputs, the
  // thinning) and most on device too.
  await db.execute(
    'CREATE INDEX IF NOT EXISTS idx_raw_archive_reason '
    'ON $rawArchiveTable(reason, device_id)',
  );
}

Future<void> _ldbEnsureRawArchiveView(DatabaseExecutor db, String rawArchiveView, String rawArchiveLegacy, String rawArchiveHexSql, String rawArchiveTable, String kPrimaryDeviceId) async {
  final legacy = await LocalDb._objectType(db, rawArchiveLegacy) == 'table';
  await db.execute('DROP TRIGGER IF EXISTS raw_archive_insert');
  await db.execute('DROP TRIGGER IF EXISTS raw_archive_delete');
  // The view's old name, from a build of this layout before the rename.
  if (await LocalDb._objectType(db, 'raw_archive') == 'view') {
    await db.execute('DROP VIEW raw_archive');
  }
  await db.execute('DROP VIEW IF EXISTS $rawArchiveView');
  await db.execute(
    'CREATE VIEW $rawArchiveView AS '
    'SELECT device_id, $rawArchiveHexSql AS hex, counter, packet_type, '
    'rec_ts, captured_at, reason FROM $rawArchiveTable'
    '${legacy ? ' UNION ALL SELECT device_id, hex, counter, packet_type, '
        'rec_ts, captured_at, reason FROM $rawArchiveLegacy' : ''}',
  );
  await db.execute(
    'CREATE TRIGGER IF NOT EXISTS raw_archive_insert '
    'INSTEAD OF INSERT ON $rawArchiveView BEGIN '
    'INSERT OR IGNORE INTO $rawArchiveTable '
    '(device_id, hash, counter, packet_type, rec_ts, captured_at, reason, hex) '
    "VALUES (COALESCE(NEW.device_id, '$kPrimaryDeviceId'), "
    "CAST('text:' || NEW.hex AS BLOB), NEW.counter, NEW.packet_type, "
    'NEW.rec_ts, NEW.captured_at, NEW.reason, NEW.hex); END',
  );
  await db.execute(
    'CREATE TRIGGER IF NOT EXISTS raw_archive_delete '
    'INSTEAD OF DELETE ON $rawArchiveView BEGIN '
    'DELETE FROM $rawArchiveTable WHERE device_id = OLD.device_id '
    'AND $rawArchiveHexSql = OLD.hex; '
    '${legacy ? 'DELETE FROM $rawArchiveLegacy WHERE device_id = '
        'OLD.device_id AND hex = OLD.hex; ' : ''}END',
  );
}

Future<void> _ldbCreateSubstrateArchive(Database db) async {
  await db.execute('''
      CREATE TABLE IF NOT EXISTS substrate_archive (
        device_id     TEXT    NOT NULL DEFAULT '',
        utc_day       INTEGER NOT NULL,
        codec         INTEGER NOT NULL,
        from_ts       INTEGER NOT NULL,
        to_ts         INTEGER NOT NULL,
        onehz_rows    INTEGER NOT NULL,
        rr_rows       INTEGER NOT NULL,
        raw_bytes     INTEGER NOT NULL,
        fingerprint   INTEGER NOT NULL,
        tz_offset_min INTEGER,
        blob          BLOB    NOT NULL,
        created_at    INTEGER NOT NULL,
        updated_at    INTEGER NOT NULL,
        PRIMARY KEY (device_id, utc_day)
      )
    ''');
  await db.execute(
    'CREATE INDEX IF NOT EXISTS idx_substrate_archive_day '
    'ON substrate_archive(utc_day)',
  );
}

Future<void> _ldbMigrateLegacyTable(
  DatabaseExecutor txn, {
  required String table,
  required String legacy,
  required bool Function(Set<String> columns) isCurrent,
  required Future<void> Function(DatabaseExecutor ex) create,
  required Future<void> Function(DatabaseExecutor ex, List<Map<String, Object?>> legacyRows, int nowMs) copy,
  required bool copyOnlyIntoEmpty,
}) async {
  Future<bool> exists(String t) async => (await txn.rawQuery(
    "SELECT name FROM sqlite_master WHERE type = 'table' AND name = ?",
    [t],
  )).isNotEmpty;
  Future<Set<String>> columnsOf(String t) async {
    final info = await txn.rawQuery('PRAGMA table_info($t)');
    return {
      for (final c in info)
        if (c['name'] is String) c['name'] as String,
    };
  }

  if (!await exists(legacy)) {
    // Normal path.
    if (!await exists(table)) {
      await create(txn);
      return;
    }
    if (isCurrent(await columnsOf(table))) return;
    await txn.execute('ALTER TABLE $table RENAME TO $legacy');
  }
  // From here on `<table>_legacy` holds the rows of record. `<table>` is
  // either absent (crash between RENAME and CREATE) or the new shape
  // (possibly half-copied, or fully copied by an older build that then
  // died before the DROP) — create it if needed and re-copy; the copy is
  // idempotent, so a repeat is a no-op rather than a duplication.
  if (!await exists(table)) await create(txn);
  final skipCopy =
      copyOnlyIntoEmpty &&
      (Sqflite.firstIntValue(
                await txn.rawQuery('SELECT COUNT(*) FROM $table'),
              ) ??
              0) >
          0;
  if (!skipCopy) {
    await copy(
      txn,
      await txn.query(legacy),
      DateTime.now().millisecondsSinceEpoch,
    );
  }
  await txn.execute('DROP TABLE $legacy');
}

Future<void> _ldbMigrateRawArchiveStore(DatabaseExecutor txn, String rawArchiveLegacy, String kPrimaryDeviceId) async {
  // A build from before the v51 rekey, rolled back to, makes this table
  // without device_id; the view and the move both read it. Filled the
  // way the v51 rekey filled it: the primary device.
  if (!(await LocalDb._columnsOf(txn, 'raw_archive')).contains('device_id')) {
    await txn.execute(
      'ALTER TABLE raw_archive ADD COLUMN device_id TEXT NOT NULL '
      "DEFAULT '$kPrimaryDeviceId'",
    );
  }
  if (await LocalDb._objectType(txn, rawArchiveLegacy) == 'table') {
    // Only reachable if a file was hand-assembled with both; fold the
    // newer table into the aside one rather than lose either.
    await txn.execute(
      'INSERT OR IGNORE INTO $rawArchiveLegacy '
      '(device_id, hex, counter, packet_type, rec_ts, captured_at, '
      'reason) SELECT device_id, hex, counter, packet_type, rec_ts, '
      'captured_at, reason FROM raw_archive',
    );
    await txn.execute('DROP TABLE raw_archive');
  } else {
    await txn
        .execute('ALTER TABLE raw_archive RENAME TO $rawArchiveLegacy');
  }
  // Frees the name for [rawArchiveTable]'s index (see there).
  await txn.execute('DROP INDEX IF EXISTS idx_raw_archive_captured');
}
