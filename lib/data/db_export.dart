part of 'db.dart';

// LocalDb owns the handles, storage gates, capability cache and reader registry.

// Inspect the private snapshot, not the live schema. A null predicate
// discards the table. The keys and predicates are all local constants.
Future<Map<String, String?>> _ldbCopyExclusions(
  Database db,
  Set<String> exclude,
) async {
  final names = {
    for (final row in await db.rawQuery(
        "SELECT name FROM sqlite_master WHERE type='table'"))
      (row['name'] as String).toLowerCase(),
  };
  final strip = <String, String?>{
    for (final name in exclude)
      if (names.contains(name)) name: null,
  };
  for (final rule in {
    'sync_cursor': LocalDb.localCursorSql,
    'occurrence': "state IS NULL OR state <> 'ended'",
  }.entries) {
    if (!names.contains(rule.key) || strip.containsKey(rule.key)) continue;
    if (rule.key == 'occurrence') {
      final columns = await LocalDb._columnsOf(db, rule.key);
      if (!columns.any((name) => name.toLowerCase() == 'state')) {
        throw const StoreRefused(StoreUnknown());
      }
    }
    if ((await db.rawQuery(
        'SELECT 1 FROM "${rule.key}" WHERE ${rule.value} LIMIT 1')).isNotEmpty) {
      strip[rule.key] = rule.value;
    }
  }
  return strip;
}

// D2 may inspect only the admitted private stage. Keep a clean copy byte
// identical and never access the newer live file for replay.
Future<Set<String>> _ldbPendingDeletions(
    Database db, BackupTables tables, int nowMs) async {
  final owners = await _ldbEraseOwners(db, tables);
  final pending = <String>{};
  if (owners.isEmpty || !await EraseMarker.hasTable(db)) {
    return pending;
  }
  await for (final page in EraseMarker.pages(db)) {
    for (final row in page) {
      final mark = EraseMarker.decode(row, nowMs);
      if (mark == null) continue;
      final target = owners[mark.kind];
      if (target != null && !pending.contains(target.name) &&
          mark.matches(await target.eraseOwner!.inspect(db, mark.id), target, nowMs) == true) {
        pending.add(target.name);
      }
    }
  }
  return pending;
}

// A foreign trigger must never execute as part of sanitizing a copy.
Future<void> _ldbDropCopyTriggers(Database db, String name) async {
  final triggers = await db.rawQuery(
      "SELECT name FROM sqlite_master WHERE type='trigger' AND lower(tbl_name)=?",
      [name]);
  for (final trigger in triggers) {
    final quoted = (trigger['name'] as String).replaceAll('"', '""');
    await db.execute('DROP TRIGGER "$quoted"');
  }
}

Future<void> _ldbStripCopy(Database db, Map<String, String?> strip) async {
  for (final entry in strip.entries) {
    final name = entry.key;
    if (entry.value == null) {
      await db.execute('DROP TABLE IF EXISTS "$name"');
    } else {
      await _ldbDropCopyTriggers(db, name);
      await db.delete(name, where: entry.value);
    }
  }
}

Future<String> _ldbExportCopy(
  Database db, {
  required bool includeSubstrateArchive,
  required bool includePrefs,
  required bool includeSounds,
  SoundFiles? sounds,
  Directory? into,
}) async {
  final tmp = into ?? await getTemporaryDirectory();
  final stamp = DateTime.now().millisecondsSinceEpoch;
  final dest = p.join(tmp.path, 'openstrap_export_$stamp.db');
  final f = File(dest);
  if (await f.exists()) await f.delete(); // VACUUM INTO requires a fresh path
  Database? copy;
  try {
    final exclude = LocalDb._backupTables.excluded(backup: includePrefs)
      ..add(buildLineTable.name);
    var archiveCopied = true;
    if (!LocalDb.debugForceAttachExport && await LocalDb._vacuumIntoSupported(db)) {
      await db.execute('VACUUM INTO ?', [dest]);
    } else {
      // Avoid a second archive-sized allocation on a nearly full phone.
      await attachCopy(
        db.path,
        dest,
        (_, table) async =>
            !includeSubstrateArchive && table == SubstrateArchive.table
                ? null
                : '',
        exclude: exclude,
      );
      archiveCopied = includeSubstrateArchive;
    }
    copy = await openDatabase(dest, singleInstance: false);
    if (LocalDb.debugFailExportStrip) throw StateError('test: strip failed');
    final strip = await _ldbCopyExclusions(copy, exclude);
    await _ldbStripCopy(copy, strip);
    if (!includeSubstrateArchive && archiveCopied) {
      await copy.delete(SubstrateArchive.table);
    }
    await markBuildLine(copy);
    if (strip.isNotEmpty || (!includeSubstrateArchive && archiveCopied)) {
      await copy.execute('VACUUM');
    }
    await copy.close();
    copy = null;
    if (includePrefs) {
      await writeBackupPrefs(dest, snapshotMs: stamp,
          sounds: sounds, includeSounds: includeSounds);
    }
  } catch (_) {
    // The caller never learns the path of a failed copy, so nobody else
    // could ever delete it: a full copy of the database left in temp.
    try {
      await copy?.close();
    } catch (_) {}
    try {
      await deleteDatabase(dest);
    } catch (_) {}
    rethrow;
  }
  return dest;
}

bool _ldbSqliteHasVacuumInto(String version) {
  final parts = [for (final x in version.trim().split('.')) int.tryParse(x) ?? 0];
  final major = parts.isNotEmpty ? parts[0] : 0;
  final minor = parts.length > 1 ? parts[1] : 0;
  return major > 3 || (major == 3 && minor >= 27);
}

Future<int> _ldbDatabaseBytesOnDisk(String dbName) async {
  final path = p.join(await getDatabasesPath(), dbName);
  var total = 0;
  for (final f in [File(path), File('$path-wal')]) {
    if (await f.exists()) total += await f.length();
  }
  return total;
}

Future<bool> _ldbVacuumAndCheckpoint(Database db) async {
  await db.execute('VACUUM');
  // VACUUM renumbers every btree root page; see [LocalDb.vacuumIfBloated].
  await LocalDb._closeMaintenanceReaders();
  for (var attempt = 0; attempt < 2; attempt++) {
    if (attempt > 0) {
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }
    if (LocalDb.checkpointCompleted(await db.rawQuery('PRAGMA wal_checkpoint(TRUNCATE)'))) {
      return true;
    }
  }
  return false;
}

Future<int> _ldbDatabaseFileBytes(String dbName) async {
  final dir = await getDatabasesPath();
  final path = p.join(dir, dbName);
  final f = File(path);
  if (!await f.exists()) return 0;
  return await f.length();
}

Future<void> _ldbExportDays(Database src, Database out, List<String> sorted) async {
  // Every source read on the export path is PAGED on rowid. A day-ranged
  // `SELECT *` over `decoded_onehz` is 86,400 rows, and sqflite materialises
  // a whole result set as Java objects before any of it reaches Dart — the
  // same platform-heap exhaustion that OOMed the import path. Keyset, not
  // OFFSET, so paging stays linear.
  const exportPageSize = 2000;
  const rowidKey = '_rowid';

  /// Streams `table` (optionally filtered) into [out] one page at a time.
  /// The `$rowidKey` cursor column is read off the raw page here and
  /// stripped before the rows are written.
  ///
  /// [bounded]: for the big raw tables, whose filtered column is indexed.
  /// Looks the range's rowid bounds up first so the walk does not cover the
  /// whole table once per exported day.
  ///
  /// PAGING COLUMN: rowid, not the filtered column, so one helper serves
  /// every table regardless of what it is filtered on. That means a filtered
  /// page walks the rowid chain and tests the predicate per row rather than
  /// driving off the `rec_ts`/`ts` index. It stays cheap because both factors
  /// are small: `decoded_onehz` is bounded by `rawRetentionDays` (days, not
  /// years — it is pruned behind the data edge), and the never-pruned tables
  /// paged per day here are hundreds to thousands of rows. Measured on a real
  /// 435k-row ledger the worst case — the exhaustion page that scans to the
  /// end of the table — is ~10 ms. Revisit only if retention grows a lot;
  /// per-table cursors would need a composite `(ts, rowid)` key for the
  /// non-unique columns, which is not worth the complexity today.
  Future<void> copyPaged(
    String table, {
    String? where,
    List<Object?> whereArgs = const [],
    bool bounded = false,
  }) async {
    var lastRowid = 0;
    var clause = where == null ? '' : 'AND ($where) ';
    if (bounded) {
      final b = (await src.rawQuery(
        'SELECT MIN(rowid) AS lo, MAX(rowid) AS hi FROM $table WHERE $where',
        whereArgs,
      ))
          .first;
      if (b['lo'] == null) return;
      lastRowid = (b['lo'] as int) - 1;
      clause = 'AND rowid <= ${b['hi']} $clause';
    }
    while (true) {
      final page = await src.rawQuery(
        'SELECT rowid AS $rowidKey, * FROM $table '
        'WHERE rowid > ? $clause'
        'ORDER BY rowid ASC LIMIT ?',
        [lastRowid, ...whereArgs, exportPageSize],
      );
      if (page.isEmpty) return;
      final clean = [
        for (final row in page)
          <String, Object?>{
            for (final e in row.entries)
              if (e.key != rowidKey) e.key: e.value,
          },
      ];
      await out.scopedTransaction((txn) async {
        final batch = txn.batch();
        for (final row in clean) {
          batch.insert(
            table,
            row,
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
        }
        await batch.commit(noResult: true);
      });
      lastRowid = (page.last[rowidKey] as num).toInt();
      if (page.length < exportPageSize) return;
    }
  }

  Future<void> copyRows(
    String table, {
    String? where,
    List<Object?> whereArgs = const [],
    bool bounded = false,
  }) => copyPaged(
        table,
        where: where,
        whereArgs: whereArgs,
        bounded: bounded,
      );

  Future<void> copyRawRange(int startSec, int endSec) async {
    // Both decoded tables are copied on their own ranges. R-R is NOT pulled
    // through its 1 Hz parents: gen4 R10-lite history banks beats with no
    // parent row, and those seconds would never be exported.
    await copyRows(
      'decoded_onehz',
      where: 'rec_ts >= ? AND rec_ts < ?',
      whereArgs: [startSec, endSec],
      bounded: true,
    );
    // By hour, on decoded_rr's rec_ts index: a rowid walk filtered on
    // rec_ts would scan the whole table once per exported day, and an hour
    // is a few thousand beats at most — a bounded page without a cursor.
    for (var from = startSec; from < endSec; from += 3600) {
      final to = from + 3600 < endSec ? from + 3600 : endSec;
      final rr = await src.rawQuery('SELECT * FROM decoded_rr WHERE rec_ts >= ? AND rec_ts < ?', [
        from,
        to,
      ]);
      if (rr.isEmpty) continue;
      await out.scopedTransaction((txn) async {
        final batch = txn.batch();
        for (final row in rr) {
          batch.insert('decoded_rr', row, conflictAlgorithm: ConflictAlgorithm.replace);
        }
        await batch.commit(noResult: true);
      });
    }
    await copyRows('samples', where: 'ts >= ? AND ts < ?', whereArgs: [startSec, endSec]);
    await copyRows('events', where: 'ts >= ? AND ts < ?', whereArgs: [startSec, endSec]);
    await copyRows('band_events', where: 'ts >= ? AND ts < ?', whereArgs: [startSec, endSec]);
    await copyRows('band_battery', where: 'ts >= ? AND ts < ?', whereArgs: [startSec, endSec]);
    await copyRows(
      'sessions',
      where: 'start_ts >= ? AND start_ts < ?',
      whereArgs: [startSec, endSec],
    );
    // The sessions' children, the same set deleteDays removes with them:
    // a restored run without its route, splits or sets is half a record.
    for (final child in const [
      'workout_route',
      'workout_split',
      'strength_set',
      'session_sensor',
      'external_hr',
    ]) {
      await copyRows(
        child,
        where:
            'session_id IN '
            '(SELECT id FROM sessions WHERE start_ts >= ? AND start_ts < ?)',
        whereArgs: [startSec, endSec],
      );
    }
    await copyRows('external_hr', where: 'ts >= ? AND ts < ?', whereArgs: [startSec, endSec]);
    await copyRows(
      'vendor_sleep_epoch',
      where: LocalDb._vendorNightInWindowSql,
      whereArgs: [endSec, endSec, startSec, endSec],
    );
    // Same midnight rule as deleteDays (shared predicate LocalDb._hyroxInWindowSql):
    // a race is exported for a day when it starts that day OR one of its
    // segments starts that day or overlaps it, and always whole.
    await copyRows(
      'hyrox_session',
      where: 'id IN ${LocalDb._hyroxInWindowSql}',
      whereArgs: [startSec, endSec, endSec, startSec, startSec, startSec, startSec],
    );
    await copyRows(
      'hyrox_segment',
      where: 'session_id IN ${LocalDb._hyroxInWindowSql}',
      whereArgs: [startSec, endSec, endSec, startSec, startSec, startSec, startSec],
    );
    // Same midnight rule as deleteDays (shared LocalDb._triathlonInWindowSql).
    await copyRows(
      'triathlon_session',
      where: 'id IN ${LocalDb._triathlonInWindowSql}',
      whereArgs: [startSec, endSec, endSec, startSec, startSec, startSec, startSec],
    );
    await copyRows(
      'triathlon_segment',
      where: 'session_id IN ${LocalDb._triathlonInWindowSql}',
      whereArgs: [startSec, endSec, endSec, startSec, startSec, startSec, startSec],
    );
    await copyRows(
      'live_coverage',
      where: 'end_ts > ? AND start_ts < ?',
      whereArgs: [startSec, endSec],
    );
    // ownership for the window, same overlap predicate deleteDays cuts with.
    // without it a restored day re-derives with no owner and mixes devices.
    // clipped to the window, like deleteDays cuts: a whole overlapping
    // interval would hand a neighbouring day's ownership back on restore.
    // longest-reaching last: clipped starts can collide on the PK and
    // replace keeps the last row written.
    final cov = await src.query(
      'device_coverage',
      where: 'end_ts > ? AND start_ts < ?',
      whereArgs: [startSec, endSec],
      orderBy: 'end_ts ASC',
    );
    await out.scopedTransaction((txn) async {
      for (final r in cov) {
        final s0 = r['start_ts'] as int, e0 = r['end_ts'] as int;
        await txn.insert('device_coverage', {
          'device_id': r['device_id'],
          'signal': r['signal'],
          'start_ts': s0 < startSec ? startSec : s0,
          'end_ts': e0 > endSec ? endSec : e0,
        }, conflictAlgorithm: ConflictAlgorithm.replace);
      }
    });
  }

  for (final dayId in sorted) {
    final (startSec, endSec) = LocalDb._localDayWindow(dayId);
    await copyRawRange(startSec, endSec);
    await copyRows('day_result', where: 'day_id = ?', whereArgs: [dayId]);
    for (final table in ['sleep_nap', 'activity_suggestions', 'activity_review_days']) {
      await copyRows(table, where: 'day_id = ?', whereArgs: [dayId]);
    }
    await copyRows('metric_series', where: 'date = ?', whereArgs: [dayId]);
    await copyRows('metric_series_version', where: 'date = ?', whereArgs: [dayId]);
    await copyRows('metric_method', where: 'date = ?', whereArgs: [dayId]);
    // A wearable's own daily step count is a derive input
    // ([deviceDaySteps]); without it the exported day re-derives with
    // a different total. Only that row, not the rest of the device's
    // observations.
    await copyRows(
      'observation',
      where: "date = ? AND key = 'steps' AND device_id IS NOT NULL",
      whereArgs: [dayId],
    );
    await copyRows('journal', where: 'date = ?', whereArgs: [dayId]);
    await copyRows('journal_metric', where: 'date = ?', whereArgs: [dayId]);
    await copyRows('cycle_log', where: 'date = ?', whereArgs: [dayId]);
    // deleteDays removes these too, so the export has to carry them.
    await copyRows('cycle_symptom', where: 'date = ?', whereArgs: [dayId]);
    await copyRows('workout_suggestions', where: 'date = ?', whereArgs: [dayId]);
    await copyRows('sleep_override', where: 'day_id = ?', whereArgs: [dayId]);
    await copyRows('notifications', where: 'date = ?', whereArgs: [dayId]);
    await copyRows('sleep_session_candidates', where: 'day_id = ?', whereArgs: [dayId]);
    await copyRows('wake_day_features', where: 'day_id = ?', whereArgs: [dayId]);
  }
  // Custom journal field definitions are not day-scoped, so they ride along
  // whole. Without them an exported day carries numbers under keys like
  // `custom_magnesium` with no label, no unit and no idea what scale they
  // are on — the values survive the export and their meaning does not.
  await copyRows('journal_field_def');
  await copyRows('activity_review_meta');
  // An old day's substrate lives in the archive, not the live tables:
  // exported as archive buckets cut to exactly these days, still
  // compressed, and merged by the ordinary restore on import.
  await SubstrateArchive.copyArchiveInto(src, out, [
    for (final dayId in sorted) LocalDb._localDayWindow(dayId),
  ]);
}

Future<int> _ldbFreelistBytes(Database db) async {
  final free = Sqflite.firstIntValue(await db.rawQuery('PRAGMA freelist_count')) ?? 0;
  final pageSize = Sqflite.firstIntValue(await db.rawQuery('PRAGMA page_size')) ?? 4096;
  return free * pageSize;
}

Future<int> _ldbVacuumIfBloated(Database db, int free) async {
  await db.execute('VACUUM');
  // Readers cache allow-listed btree roots. Closing registered handles makes
  // their next read rebuild that cache after VACUUM renumbers pages.
  await LocalDb._closeMaintenanceReaders();
  // The VACUUM wrote the whole database through the -wal. Copy it back and
  // truncate it now, rather than at the next write; the size limit set on
  // open covers it if a reader holds this checkpoint back.
  try {
    await db.rawQuery('PRAGMA wal_checkpoint(TRUNCATE)');
  } catch (_) {
    /* non-fatal: the bytes are reclaimed, the -wal shrinks on a later write */
  }
  return free;
}
