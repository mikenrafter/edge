part of 'db.dart';

// LocalDb owns the restore lifecycle and both open handles. These helpers
// use the caller's source and writer, committing one bounded page at a time.

/// `raw_archive` out of a backup, whichever layout wrote it: the frame
/// store of this build, the hex-keyed table of an older one, or both (a
/// file saved mid-move). Every row is rebuilt through [LocalDb.rawArchiveRow], so a
/// frame already here, or in the backup twice, lands once. Paged on rowid,
/// like every other table the merge reads. Returns rows offered.
Future<int> _ldbMergeRawArchive(
  Database src,
  Database db, {
  required Future<void> Function(Transaction) beforePageCommit,
  required void Function() onPageCommitted,
  void Function(int added)? onRowsAdded,
}) async {
  var copied = 0;
  Future<void> pageFrom(String table, String hexSql) async {
    if (await LocalDb._objectType(src, table) != 'table') return;
    // Pre-v51 files have no device_id: every row is the primary band's.
    final hasDevice = (await src.rawQuery(
      'PRAGMA table_info($table)',
    )).any((c) => c['name'] == 'device_id');
    final deviceSql = hasDevice
        ? 'device_id'
        : "'${LocalDb.kPrimaryDeviceId}' AS device_id";
    var after = _kBeforeEveryRowid;
    while (true) {
      final page = await src.rawQuery(
        'SELECT rowid AS _r, $deviceSql, $hexSql AS hex, counter, '
        'packet_type, rec_ts, captured_at, reason FROM $table '
        'WHERE rowid > ? ORDER BY rowid LIMIT 500',
        [after],
      );
      if (page.isEmpty) return;
      after = (page.last['_r'] as num).toInt();
      var added = 0;
      await db.scopedTransaction((txn) async {
        await beforePageCommit(txn);
        final batch = txn.batch();
        final reasons = <Object?>[];
        for (final r in page) {
          final hex = r['hex'];
          if (hex is! String) continue;
          reasons.add(r['reason']);
          batch.insert(
            LocalDb.rawArchiveTable,
            LocalDb.rawArchiveRow(
              deviceId: r['device_id'] as String? ?? LocalDb.kPrimaryDeviceId,
              hex: hex,
              counter: (r['counter'] as num?)?.toInt(),
              packetType: (r['packet_type'] as num?)?.toInt() ?? 0,
              recTs: (r['rec_ts'] as num?)?.toInt(),
              capturedAt: (r['captured_at'] as num?)?.toInt() ?? 0,
              reason: r['reason'] as String? ?? 'unknown',
            ),
            conflictAlgorithm: ConflictAlgorithm.ignore,
          );
          copied++;
        }
        // An ignored insert (a frame already here) returns no row id.
        final ids = await batch.commit();
        var redrivable = false;
        for (var i = 0; i < ids.length; i++) {
          final id = ids[i];
          if (id is! int || id <= 0) continue;
          added++;
          redrivable |= LocalDb.redrivableArchiveReasons.contains(reasons[i]);
        }
        // The replay may already be done here. Unfinished rather than
        // absent, so no day is locked before it has run again.
        if (redrivable) {
          LocalDb._dayRestores++;
          await LocalDb.putComputeFreshness(
              LocalDb.kArchiveRedriveKey, jsonEncode({'recovered': 0}), txn: txn);
        }
      });
      onPageCommitted();
      onRowsAdded?.call(added);
    }
  }

  await pageFrom('raw_archive', 'hex'); // a table only in older files
  await pageFrom(LocalDb.rawArchiveTable, LocalDb._rawArchiveHexSql);
  await pageFrom(LocalDb._rawArchiveLegacy, 'hex');
  return copied;
}

/// SQLite values compared the way the column holds them: 1 and 1.0 are the
/// same number, a blob by its bytes.
bool _ldbSameStoredValue(Object? a, Object? b) {
  if (a is num && b is num) return a == b;
  if (a is List<int> && b is List<int>) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
  return a == b;
}

String _ldbStoredKeyPart(Object? v) => v is num
    ? 'n${v.toDouble()}'
    : v is List<int>
    ? 'b${base64.encode(v)}'
    : 's$v';

/// How many of [rows] writing into [table] changes: a row whose primary key
/// is new, or (when [ignore] is false for it) whose key is here holding a
/// different value in a column the row carries. A REPLACE of an identical
/// row and an INSERT OR IGNORE of a key already here change nothing.
/// [before] are rows of [table] this restore removed ahead of the write (a
/// set it replaces wholesale), read as if still there. A table with no
/// declared primary key counts every row: each insert adds one.
Future<int> _ldbCountChangingRows(
  DatabaseExecutor x,
  String table,
  List<String> pk,
  List<Map<String, Object?>> rows,
  bool Function(Map<String, Object?> row) ignore, {
  Map<String, Map<String, Object?>> before = const {},
}) async {
  // `observation` declares no key; its identity is the UNIQUE expression
  // index (device_id, ts_ms, source_kind, COALESCE(vendor_key, key)).
  final byIdentity = pk.isEmpty && LocalDb._usesObservationIdentity(table);
  if (pk.isEmpty && !byIdentity) return rows.length;
  const obsIdentity = ['device_id', 'ts_ms', 'source_kind'];
  final width = byIdentity ? 4 : pk.length;
  Object? idPart(Map<String, Object?> r, int i) => byIdentity
      ? (i < 3 ? r[obsIdentity[i]] : r['vendor_key'] ?? r['key'])
      : r[pk[i]];
  final idSql = byIdentity
      ? const [
          '"device_id"',
          '"ts_ms"',
          '"source_kind"',
          'COALESCE("vendor_key", "key")',
        ]
      : [for (final c in pk) '"${c.replaceAll('"', '""')}"'];
  String keyOf(Map<String, Object?> r) => [
    for (var i = 0; i < width; i++) _ldbStoredKeyPart(idPart(r, i)),
  ].join('\u0000');
  var changed = 0;
  const chunk = 100;
  for (var i = 0; i < rows.length; i += chunk) {
    final part = rows.sublist(
      i,
      i + chunk > rows.length ? rows.length : i + chunk,
    );
    final keyed = [
      for (final r in part)
        if (List.generate(width, (i) => i).every((i) => idPart(r, i) != null))
          r,
    ];
    changed += part.length - keyed.length;
    final here = <String, Map<String, Object?>>{};
    if (keyed.isNotEmpty) {
      final clause = '(${idSql.map((c) => '$c = ?').join(' AND ')})';
      for (final r in await x.rawQuery(
        'SELECT * FROM "${table.replaceAll('"', '""')}" WHERE '
        '${List.filled(keyed.length, clause).join(' OR ')}',
        [
          for (final r in keyed)
            for (var i = 0; i < width; i++) idPart(r, i),
        ],
      )) {
        here[keyOf(r)] = r;
      }
    }
    for (final r in keyed) {
      final k = keyOf(r);
      final old = here[k] ?? before[k];
      if (old == null) {
        changed++;
      } else if (!ignore(r) &&
          r.entries.any((e) => !_ldbSameStoredValue(e.value, old[e.key]))) {
        changed++;
      }
    }
  }
  return changed;
}

Future<List<String>> _ldbPrimaryKeyColumns(
  DatabaseExecutor x,
  String table,
) async {
  final info = await x.rawQuery(
    'PRAGMA main.table_info("${table.replaceAll('"', '""')}")',
  );
  final pk = [
    for (final c in info)
      if (((c['pk'] as num?) ?? 0) > 0) c,
  ]..sort((a, b) => (a['pk'] as num).compareTo(b['pk'] as num));
  return [for (final c in pk) c['name'] as String];
}

// One attachment and cleanup state per merge. The caller owns the probe,
// finalized-day snapshot, table order, and retries before independent reads.
({
  Future<void> Function() attach,
  Future<void> Function() detach,
  Future<bool> Function(String) merge,
  Future<void> Function({
    List<String> tempTables,
    bool closeSource,
    required bool preserveError,
  })
  cleanup,
})
_ldbRestoreAttachment(
  Database db,
  Database src,
  String path, {
  required bool tolerant,
  required Map<int, int> mapping,
  required bool Function(String) mapsVersion,
  required Map<String, int> counts,
  required Set<String> Function() beginDays,
  required void Function(String, int) addChanged,
  required Future<void> Function(Transaction) beforePageCommit,
  required void Function() onPageCommitted,
  required Future<void>? Function() beforeDetach,
  required Future<void> Function(Transaction, String, int, int) insert,
}) {
  // `imp` is the file being restored, ATTACHed to this connection for the
  // bulk INSERT ... SELECT copies. It is attached ONLY while one of those
  // runs (see [mergeBulkTable]), never while `src` reads the same file: a
  // transaction on this connection also locks every attached database, and
  // with the backup in rollback-journal mode a BEGIN EXCLUSIVE here (a
  // derive's `updateBaseline`, a `bumpUsageCounter`) locks `src` out of it.
  // On a phone that failed `src`'s reads with SQLITE_BUSY mid-restore.
  var impAttached = false;
  Future<void> attachImp() async {
    await db.execute('ATTACH DATABASE ? AS imp', [path]);
    impAttached = true;
  }

  Future<void> detachImp() async {
    if (!impAttached) return;
    await beforeDetach();
    await db.execute('DETACH DATABASE imp');
    impAttached = false;
  }

  // Attempt every cleanup operation. Preserve the original restore error,
  // but surface a cleanup failure when the copy otherwise succeeded.
  Future<void> cleanupRestore({
    List<String> tempTables = const [],
    bool closeSource = false,
    required bool preserveError,
  }) async {
    Object? firstError;
    StackTrace? firstStack;
    Future<void> attempt(Future<void> Function() action) async {
      try {
        await action();
      } catch (error, stack) {
        firstError ??= error;
        firstStack ??= stack;
      }
    }

    for (final name in tempTables) {
      await attempt(() => db.execute('DROP TABLE IF EXISTS temp.$name'));
    }
    if (closeSource) {
      if (impAttached) {
        await attempt(() => db.execute('DETACH DATABASE imp'));
      }
      await attempt(src.close);
    }
    final error = firstError;
    if (!preserveError && error != null) {
      Error.throwWithStackTrace(error, firstStack!);
    }
  }

  String quoteSql(String name) => '"${name.replaceAll('"', '""')}"';
  String sourceColumn(String name) => 's.${quoteSql(name)}';
  String numericSql(String value) => "typeof($value) IN ('integer', 'real')";

  Future<bool> mergeBulkTableAttached(String t) async {
    final exists = await db.rawQuery(
      "SELECT 1 FROM imp.sqlite_master WHERE type = 'table' AND name = ?",
      [t],
    );
    if (exists.isEmpty) return true;

    final importedDays = t == 'day_result' ? beginDays() : null;
    final destInfo = await db.rawQuery(
      'PRAGMA main.table_info(${quoteSql(t)})',
    );
    if (destInfo.isEmpty) return false;
    final sourceInfo = await db.rawQuery(
      'PRAGMA imp.table_info(${quoteSql(t)})',
    );
    final destColumns = [
      for (final column in destInfo) column['name'] as String,
    ];
    final sourceColumns = {
      for (final column in sourceInfo) column['name'] as String,
    };
    final maxRowid = Sqflite.firstIntValue(
      await db.rawQuery('SELECT MAX(rowid) FROM imp.${quoteSql(t)}'),
    );
    if (maxRowid == null) {
      counts[t] = 0;
      return true;
    }

    if (!sourceColumns.any(destColumns.contains)) return false;

    const deviceKeyed = {'samples', 'decoded_onehz', 'decoded_rr'};
    final isDeviceKeyed = deviceKeyed.contains(t);
    final sourceTsMs = sourceColumns.contains('ts_ms')
        ? sourceColumn('ts_ms')
        : 'NULL';
    final sourceDeviceId = sourceColumns.contains('device_id')
        ? sourceColumn('device_id')
        : 'NULL';
    final sourceRecTs = sourceColumns.contains('rec_ts')
        ? sourceColumn('rec_ts')
        : 'NULL';
    final sourceRrTsMs = sourceColumns.contains('rr_ts_ms')
        ? sourceColumn('rr_ts_ms')
        : 'NULL';
    final recoveredRecTs = t == 'decoded_rr'
        ? 'CASE WHEN $sourceRecTs IS NULL THEN '
              'CASE WHEN ${numericSql(sourceRrTsMs)} '
              'THEN CAST($sourceRrTsMs AS INTEGER) / 1000 ELSE NULL END '
              'ELSE $sourceRecTs END'
        : sourceRecTs;
    final keyTime = t == 'samples'
        ? (sourceColumns.contains('ts') ? sourceColumn('ts') : 'NULL')
        : t == 'decoded_rr'
        ? recoveredRecTs
        : sourceRecTs;
    final derivedTsMs =
        'CASE WHEN $sourceTsMs IS NULL THEN CAST($keyTime AS INTEGER) * 1000 '
        'ELSE $sourceTsMs END';
    final derivedDeviceId =
        'CASE WHEN $sourceTsMs IS NULL THEN COALESCE($sourceDeviceId, '
        "'${LocalDb.kPrimaryDeviceId}') ELSE $sourceDeviceId END";

    final expressions = <String, String>{};
    for (final column in destColumns) {
      if (sourceColumns.contains(column)) {
        expressions[column] = sourceColumn(column);
      }
    }
    // Remap the source expression once. Identity checks, change counts
    // and the insert must all see the same version, even on replay.
    if (mapsVersion(t) && expressions.containsKey('algo_version')) {
      final version = expressions['algo_version']!;
      final cases = mapping.entries
          .map((e) => 'WHEN ${e.key} THEN ${e.value}')
          .join(' ');
      expressions['algo_version'] = 'CASE $version $cases ELSE $version END';
    }
    if (t == 'decoded_onehz') {
      if (destColumns.contains('on_wrist')) expressions['on_wrist'] = 'NULL';
      if (destColumns.contains('hr_valid')) expressions['hr_valid'] = 'NULL';
      if (destColumns.contains('skin_temp_c') &&
          sourceColumns.contains('skin_temp_c')) {
        final skinTemp = sourceColumn('skin_temp_c');
        expressions['skin_temp_c'] =
            'CASE WHEN ${numericSql(skinTemp)} AND $skinTemp <= -49.995 '
            'THEN NULL ELSE $skinTemp END';
      }
    }
    if (t == 'decoded_rr' && destColumns.contains('rec_ts')) {
      expressions['rec_ts'] = recoveredRecTs;
    }
    if (isDeviceKeyed && destColumns.contains('device_id')) {
      expressions['device_id'] = derivedDeviceId;
    }
    if (isDeviceKeyed && destColumns.contains('ts_ms')) {
      expressions['ts_ms'] = derivedTsMs;
    }
    final columns = [
      for (final column in destColumns)
        if (expressions.containsKey(column)) column,
    ];
    if (columns.isEmpty) return false;

    final filters = <String>[];
    if (t == 'decoded_rr') {
      // The oracle drops a beat with no rec_ts and no usable rr_ts_ms even
      // when ts_ms is present; letting it through fails NOT NULL for the
      // whole chunk.
      filters.add(
        'NOT ($sourceRecTs IS NULL AND NOT (${numericSql(sourceRrTsMs)}))',
      );
    }
    if (isDeviceKeyed) {
      filters.add('NOT ($sourceTsMs IS NULL AND NOT (${numericSql(keyTime)}))');
    }
    if (t == 'day_result') {
      filters.add('NOT EXISTS (SELECT 1 FROM temp._restore_snapshots p '
          'WHERE p.day_id = CAST(${sourceColumn('day_id')} AS TEXT))');
      // The oracle compares interpolated strings, before destination
      // affinity can coerce a foreign TEXT version such as '0100' to 100.
      final newer = !tolerant && expressions.containsKey('computed_at')
          ? ' OR p.computed_at > ${sourceColumn('computed_at')}'
          : '';
      filters.add(
        'NOT EXISTS (SELECT 1 FROM temp._restore_protected_day_results p '
        'WHERE p.day_id = CAST(${sourceColumn('day_id')} AS TEXT) AND '
        'p.algo_version = CAST(${expressions['algo_version']} AS TEXT) '
        'AND (p.finalized = 1$newer))',
      );
    }
    if (t == 'metric_series' ||
        t == 'metric_series_version' ||
        t == 'metric_method') {
      filters.add(
        'NOT EXISTS (SELECT 1 FROM temp._restore_kept_days p '
        'WHERE CAST(p.day_id AS TEXT) = CAST(${sourceColumn('date')} AS TEXT))',
      );
    }
    final unbounded = filters.isEmpty ? '1' : filters.join(' AND ');
    final where = ['s.rowid > ?', 's.rowid <= ?', ...filters].join(' AND ');
    final selectSql =
        'SELECT ${[for (final column in columns) '${expressions[column]} AS ${quoteSql(column)}'].join(', ')} FROM imp.${quoteSql(t)} s WHERE $where';
    // Rowid order: when derived keys collide, the later source row wins, as
    // on the per-row path.
    final insertSql =
        'INSERT OR REPLACE INTO main.${quoteSql(t)} '
        '(${columns.map(quoteSql).join(', ')}) $selectSql ORDER BY s.rowid';
    // Source rows whose write changes something: a key that is new here,
    // or one held with a different value in a column the copy writes.
    // changes() after the REPLACE counts an identical row too, so a second
    // restore of the same file would report every row as added.
    final pk = [
      for (final c
          in destInfo.where((c) => ((c['pk'] as num?) ?? 0) > 0).toList()
            ..sort((a, b) => (a['pk'] as num).compareTo(b['pk'] as num)))
        c['name'] as String,
    ];
    // `observation` declares no key: what a REPLACE collides on is its
    // UNIQUE expression index, so that is the identity a row is matched by.
    final byIdentity =
        pk.isEmpty &&
        LocalDb._usesObservationIdentity(t) &&
        const [
          'device_id',
          'ts_ms',
          'source_kind',
          'vendor_key',
          'key',
        ].every(expressions.containsKey);
    final changedSql =
        (pk.isEmpty && !byIdentity) || !pk.every(expressions.containsKey)
        ? null
        : 'SELECT COUNT(*) FROM imp.${quoteSql(t)} s WHERE $where AND '
              'NOT EXISTS (SELECT 1 FROM main.${quoteSql(t)} m WHERE ${[
                if (byIdentity) ...['m.device_id = ${expressions['device_id']}', 'm.ts_ms = ${expressions['ts_ms']}', 'm.source_kind = ${expressions['source_kind']}', 'COALESCE(m.vendor_key, m.key) = '
                    'COALESCE(${expressions['vendor_key']}, ${expressions['key']})'] else for (final c in pk) 'm.${quoteSql(c)} = ${expressions[c]}',
                for (final c in columns)
                  if (!pk.contains(c)) 'm.${quoteSql(c)} IS ${expressions[c]}',
              ].join(' AND ')})';

    // Small enough that a band-sync commit (which must land before the ACK)
    // never waits long behind one, and a salvage loses little to one
    // unreadable chunk.
    const chunkRows = 25000;
    var failed = true;
    var copied = 0;
    try {
      // Chunk ends by row count, not fixed rowid ranges: a legacy
      // `rec_ts INTEGER PRIMARY KEY` table has rowids near 1.8e9, which
      // fixed 25k ranges walked as ~70k mostly empty transactions.
      final ends = <int>[];
      for (var lo = _kBeforeEveryRowid; ;) {
        final hi = Sqflite.firstIntValue(
          await db.rawQuery(
            'SELECT MAX(r) FROM (SELECT rowid AS r FROM imp.${quoteSql(t)} '
            'WHERE rowid > ? ORDER BY rowid LIMIT $chunkRows)',
            [lo],
          ),
        );
        if (hi == null) break;
        ends.add(hi);
        lo = hi;
      }
      if (t == 'decoded_rr') {
        // The highest beat per second over the WHOLE source, not one chunk:
        // REPLACE renumbers rowids, so one second's beats can straddle
        // chunks out of order, and a per-chunk max would clear beats an
        // earlier chunk just restored.
        // Unlike the oracle's per-2k-page sweep, this also retains an earlier
        // high beat when a later oracle page carries only lower indices.
        await db.execute('DROP TABLE IF EXISTS temp._restore_rr_src_max');
        await db.execute('''CREATE TEMP TABLE _restore_rr_src_max
            (d TEXT, k INTEGER, m INTEGER, PRIMARY KEY (d, k))''');
        // Paged like the copy below, so a band-sync commit can land between
        // pages instead of waiting out a scan of the whole source.
        for (var i = 0; i < ends.length; i++) {
          // REPLACE with a LEFT JOIN rather than an UPSERT: Android 8-10
          // ship a system SQLite older than ON CONFLICT DO UPDATE.
          // GROUP BY ordinals, not d/k: a source column of the same name
          // would win over the alias.
          await db.execute(
            '''INSERT OR REPLACE INTO temp._restore_rr_src_max
                (d, k, m)
              SELECT c.d, c.k, MAX(c.m, COALESCE(x.m, c.m))
              FROM (SELECT $derivedDeviceId AS d, $derivedTsMs AS k,
                      MAX(CAST(${sourceColumn('beat_index')} AS INTEGER)) AS m
                    FROM imp.${quoteSql(t)} s
                    WHERE s.rowid > ? AND s.rowid <= ? AND $unbounded
                      AND ${numericSql(sourceColumn('beat_index'))}
                    GROUP BY 1, 2) c
              LEFT JOIN temp._restore_rr_src_max x ON x.d = c.d AND x.k = c.k''',
            [i == 0 ? _kBeforeEveryRowid : ends[i - 1], ends[i]],
          );
        }
      }
      var lower = _kBeforeEveryRowid;
      for (final upper in ends) {
        final first = lower == _kBeforeEveryRowid;
        var pageChanged = 0;
        await db.scopedTransaction((txn) async {
          await beforePageCommit(txn);
          if (t == 'day_result' && first) {
            // Inside the first chunk's transaction, so a day the engine
            // finalizes while the restore runs is still protected.
            await txn.execute(
              'DROP TABLE IF EXISTS temp._restore_protected_day_results',
            );
            await txn.execute(
              'CREATE TEMP TABLE _restore_protected_day_results AS '
              'SELECT CAST(day_id AS TEXT) AS day_id, '
              'CAST(algo_version AS TEXT) AS algo_version, finalized, computed_at '
              'FROM main.day_result WHERE finalized = 1 OR skipped = 0',
            );
            await txn.execute(
              'CREATE INDEX temp._restore_day_key '
              'ON _restore_protected_day_results(day_id, algo_version)',
            );
          }
          if (t == 'day_result') {
            final days = await txn.rawQuery(
              'SELECT DISTINCT ${sourceColumn('day_id')} AS day_id '
              'FROM imp.${quoteSql(t)} s WHERE $where',
              [lower, upper],
            );
            importedDays?.addAll(days.map((row) => '${row['day_id']}'));
          }
          final changing = changedSql == null
              ? null
              : Sqflite.firstIntValue(
                  await txn.rawQuery(changedSql, [lower, upper]),
                );
          if (t == 'day_result') await LocalDb._rearmDayUpgrades(txn);
          await insert(txn, insertSql, lower, upper);
          final wrote =
              Sqflite.firstIntValue(await txn.rawQuery('SELECT changes()')) ??
              0;
          copied += wrote;
          pageChanged = changing ?? wrote;
          if (t == 'decoded_rr') {
            // Materialised and driven from the chunk's seconds, so the
            // delete walks decoded_rr's (device_id, ts_ms, beat_index) key
            // once per carried second. A correlated EXISTS over the CTE
            // scanned every local beat against every carried second.
            await txn.execute('DROP TABLE IF EXISTS temp._restore_rr_carried');
            await txn.execute(
              '''CREATE TEMP TABLE _restore_rr_carried AS
                SELECT DISTINCT x.d AS d, x.k AS k, x.m AS m
                FROM (SELECT $derivedDeviceId AS d, $derivedTsMs AS k
                      FROM imp.${quoteSql(t)} s WHERE $where
                        AND ${numericSql(sourceColumn('beat_index'))}) c
                JOIN temp._restore_rr_src_max x ON x.d = c.d AND x.k = c.k''',
              [lower, upper],
            );
            await txn.execute(
              '''DELETE FROM main.decoded_rr WHERE rowid IN (
                SELECT r.rowid FROM temp._restore_rr_carried c
                JOIN main.decoded_rr r
                  ON r.device_id = c.d AND r.ts_ms = c.k AND r.beat_index > c.m)''',
            );
            // A stale local beat removed here is a change to what is stored,
            // even when every beat the backup carries matches.
            pageChanged +=
                Sqflite.firstIntValue(await txn.rawQuery('SELECT changes()')) ??
                0;
            await txn.execute('DROP TABLE temp._restore_rr_carried');
          }
        });
        onPageCommitted();
        addChanged(t, pageChanged);
        lower = upper;
      }
      failed = false;
    } finally {
      await cleanupRestore(
        tempTables: [
          if (t == 'day_result') '_restore_protected_day_results',
          if (t == 'decoded_rr') ...[
            '_restore_rr_carried',
            '_restore_rr_src_max',
          ],
        ],
        preserveError: failed,
      );
    }
    counts[t] = copied;
    return true;
  }

  Future<bool> mergeBulkTable(String t) async {
    await attachImp();
    try {
      return await mergeBulkTableAttached(t);
    } finally {
      // Never let a failed detach replace the table's result: after a good
      // copy its pages are committed and its count stands; after a failed
      // copy the copy's own error is the one worth reporting. `imp` stays
      // flagged attached, and the next table retries the detach before it
      // reads anything (see the table loop in LocalDb._mergeFromDbFileBody), so
      // no `src` read runs attached.
      try {
        await detachImp();
      } catch (e) {
        debugPrint('restore: detach after $t failed: $e');
      }
    }
  }

  return (
    attach: attachImp,
    detach: detachImp,
    merge: mergeBulkTable,
    cleanup: cleanupRestore,
  );
}

// PAGED SOURCE READ — never `SELECT *` a whole table.
//
// This used to be a single `src.query(t)`. sqflite serialises an entire
// result set into Java objects on the platform side BEFORE any of it
// crosses the channel, so importing another device's `decoded_onehz`
// (86,400 rows per day of history) materialised the whole table on the
// 256 MB Dalvik heap at once — and then held it live for the duration
// of the insert loop. That is the production
// `java.lang.OutOfMemoryError` seen on 0.9.19 from ImportScreen
// ("target footprint 268435456, growth limit 268435456"); the OOM
// surfaced on whichever thread happened to allocate next, which is why
// it was blamed on a BLE binder callback.
//
// Keyset pagination on `rowid` (none of these tables is WITHOUT ROWID),
// NOT LIMIT/OFFSET — OFFSET re-scans the skipped prefix on every page,
// which is quadratic over a full history.
// `_rowid` is aliased into the projection so the cursor can advance;
// LocalDb._mergeFromDbFileBody filters it straight back out when it
// rebuilds the row: its `cols.contains(e.key)` guard only admits real
// destination columns and no table has a column by that name.
// A substrate_archive row is a whole compressed day, so it is paged
// small, and its blob is NEVER in the page: one oversized row is
// more than an Android cursor window holds. [SubstrateArchive.restoreRows] reads each
// blob in chunks instead (see [SubstrateArchive.readBlob]).
Future<
  ({
    List<Map<String, Object?>> first,
    Future<List<Map<String, Object?>>> Function(List<Map<String, Object?>> page)
    next,
  })?
>
_ldbRestorePages(Database src, String t, {int limit = 2000, bool tolerant = false}) async {
  final isArchive = t == SubstrateArchive.table;
  var pageSize = isArchive ? 8 : limit;
  const rowidKey = '_rowid';
  var lastRowid = _kBeforeEveryRowid;
  final projection = isArchive ? SubstrateArchive.metaColumns.join(', ') : '*';
  // A salvage shrinks the page on a read error, to get every row up to
  // the damaged one. ponytail: rows past it stay in the quarantined
  // file; a backwards walk would reach the tail if that ever matters.
  Future<List<Map<String, Object?>>> nextPage() async {
    for (;;) {
      try {
        return await src.rawQuery(
          'SELECT rowid AS $rowidKey, $projection FROM $t '
          'WHERE rowid > ? ORDER BY rowid ASC LIMIT ?',
          [lastRowid, pageSize],
        );
      } on DatabaseException {
        if (!tolerant || pageSize == 1) rethrow;
        pageSize ~/= 2;
      }
    }
  }

  try {
    final first = await nextPage();
    return (
      first: first,
      next: (page) async {
        // Advance past the last row this page actually delivered. Read the
        // cursor BEFORE dropping the page, and stop on a short page rather
        // than issuing one more query to discover the end.
        lastRowid = (page.last[rowidKey] as num).toInt();
        if (page.length < pageSize) return const <Map<String, Object?>>[];
        return nextPage();
      },
    );
  } on DatabaseException catch (e) {
    // ONLY "this export doesn't carry that table" is skippable. A blanket
    // catch here made every read failure — corruption, a truncated or
    // malformed source file, an I/O error — look identical to an absent
    // table: the table was skipped, `counts[t]` was never set, and the
    // summed total then reported a PARTIAL import as a success. Silent
    // partial success on someone's health history is the worst available
    // outcome, so anything that is not a missing table now propagates.
    if (e.isNoSuchTableError()) return null;
    rethrow;
  }
}

Future<Map<EraseKind, StoredTable>> _ldbEraseOwners(
    Database db, BackupTables tables) async => {
  for (final target in tables.owners)
    if (await LocalDb._objectType(db, target.name) == 'table')
      target.eraseKind!: target,
};

// Marker pages precede all imported items. A stopped import can therefore
// contain a prefix of deletions but never an item awaiting a later deletion.
Future<void> _ldbMergeErased(
  Database src, Database db, Map<EraseKind, StoredTable> owners, int Function() clock,
  Set<(String, String)> affected, RestoreProgress? progress, {
  required Future<void> Function(Transaction) beforePageCommit,
  required void Function() onPageCommitted,
  required Map<String, int> counts,
  required void Function(String, int) addChanged,
  required bool tolerant,
}) async {
  final name = erasedTable.name;
  progress?.phase = name;
  var copied = 0;
  if (await EraseMarker.hasTable(src)) {
    await for (final page in EraseMarker.pages(src)) {
      final removed = <(String, String)>{};
      var changed = 0, bad = 0, latest = 0;
      await db.scopedTransaction((txn) async {
        final nowMs = clock();
        await beforePageCommit(txn);
        for (final row in page) {
          final mark = EraseMarker.decode(row, nowMs);
          if (mark == null) {
            bad++;
            continue;
          }
          if (await mark.retain(txn, nowMs)) changed++;
          if (mark.atMs > latest) latest = mark.atMs;
          final target = owners[mark.kind];
          if (target == null) continue;
          final winner = await EraseMarker.lookup(txn, mark.kind, mark.id, nowMs);
          if (winner == null) throw StateError('Deletion was not recorded');
          if (await winner.suppress(txn, target, nowMs)) {
            removed.add((mark.kind.name, mark.id));
          }
        }
      });
      onPageCommitted();
      affected.addAll(removed);
      progress?.recordDeletions(latest, affected.length, bad);
      addChanged(name, changed);
      copied += changed;
      // Salvage can return even if the next page fails.
      if (tolerant && copied != 0) counts[name] = copied;
    }
  }
  if (copied != 0) counts[name] = copied;
  progress?.markersComplete = true;
}

// Recheck local markers on the same writer that verifies and removes the
// item. Reading a marker alone must not rotate identity or commit a restore.
Future<void> _ldbReplayErased(
  Database db, Map<EraseKind, StoredTable> owners, int Function() clock,
  Set<(String, String)> affected, RestoreProgress? progress, {
  required Future<void> Function(Transaction) beforePageCommit,
  required void Function() onPageCommitted,
  required bool initial,
}) async {
  await for (final page in EraseMarker.pages(db)) {
    final removed = <(String, String)>{};
    var latest = 0, bad = 0;
    await db.scopedTransaction((txn) async {
      final nowMs = clock();
      for (final row in page) {
        final mark = EraseMarker.decode(row, nowMs);
        if (mark == null) {
          bad++;
          continue;
        }
        if (mark.atMs > latest) latest = mark.atMs;
        final target = owners[mark.kind];
        if (target == null) continue;
        final current = await EraseMarker.lookup(txn, mark.kind, mark.id, nowMs);
        if (current == null || !await current.suppress(txn, target, nowMs)) continue;
        removed.add((mark.kind.name, mark.id));
      }
      if (removed.isNotEmpty) await beforePageCommit(txn);
    });
    if (removed.isNotEmpty) onPageCommitted();
    affected.addAll(removed);
    // A second read can invalidate private text without counting the same
    // unreadable rows twice.
    progress?.recordDeletions(latest, affected.length, bad, countUnreadable: initial);
  }
}

Future<bool> _ldbAcceptSelection(Database db, BackupTables tables,
    RestoreProgress progress, String key, Object? value) async {
  final target = tables.selectionOwner(key);
  if (target == null) return true;
  // Partial imports still restore ordinary preferences. A later marker
  // page could invalidate a private selection, so defer it until retry.
  if (!progress.markersComplete || !EraseMarker.validId(value)) return false;
  final nowMs = DateTime.now().millisecondsSinceEpoch;
  return db.scopedTransaction((txn) async {
    final marker = await EraseMarker.lookup(
        txn, target.eraseKind!, value as String, nowMs);
    return marker == null || marker.matches(
        await target.eraseOwner!.read(txn, marker.id), target, nowMs) == false;
  });
}

// A declared merge key need not be the primary key. Read it on the page's
// transaction, including changes made by earlier rows of this same page.
// Never REPLACE a different row that happens to share another unique index.
Future<(int, int)> _ldbMergeDescribedPage(
  Transaction txn,
  StoredTable table,
  List<Map<String, Object?>> page,
  Set<String> columns,
  int nowMs,
  Set<(String, String)> suppressed,
) async {
  final where = table.eraseKind == null
      ? table.mergeKey.map((key) => '"$key" = ?').join(' AND ')
      : '"${table.mergeKey.single}" COLLATE BINARY = ?';
  final stamp = table.editStamp;
  var changed = 0, unreadable = 0;
  for (final raw in page) {
    final row = <String, Object?>{
      for (final key in columns)
        if (raw.containsKey(key)) key: raw[key],
    };
    if (table.name == 'occurrence' && row['state'] != 'ended') continue;
    final key = [for (final part in table.mergeKey) row[part]];
    final edited = row[stamp];
    final kind = table.eraseKind;
    if (kind != null) {
      final id = key.single;
      if (id is! String || !EraseMarker.validId(id)) {
        unreadable++;
        continue;
      }
      final marker = await EraseMarker.lookup(txn, kind, id, nowMs);
      if (marker != null && marker.suppresses(edited, nowMs)) {
        suppressed.add((kind.name, id));
        continue;
      }
    }
    if (key.any((v) => v is! int && (v is! String || v.isEmpty)) ||
        (stamp != null && (edited is! int || edited < 0))) {
      unreadable++;
      continue;
    }
    final accepts = table.acceptsRestore;
    final local = await txn.query(table.name, where: where, whereArgs: key,
        columns: accepts != null ? null : (stamp == null ? table.mergeKey : [stamp]),
        limit: 2);
    if (accepts != null &&
        (local.length > 1 || !accepts(row, local.firstOrNull, nowMs))) {
      unreadable++;
      continue;
    }
    if (local.isNotEmpty) {
      if (stamp == null || local.length != 1) continue;
      final current = local.single[stamp];
      if (current is! int || current < 0 || current >= (edited as int)) continue;
    }
    try {
      if (local.isEmpty) {
        await txn.insert(table.name, row, conflictAlgorithm: ConflictAlgorithm.abort);
        changed++;
      } else {
        changed += await txn.update(table.name, row,
            where: where, whereArgs: key, conflictAlgorithm: ConflictAlgorithm.abort);
      }
    } on DatabaseException catch (error) {
      // Only a rejected row can be skipped. I/O, locks and transaction
      // failures must propagate so a partial import is reported as such.
      final code = (error.getResultCode() ?? 0) & 0xff;
      if (code != 19 && code != 20) rethrow;
      unreadable++;
    }
  }
  return (changed, unreadable);
}

// Row policy and page writes share one transaction and one batch. Policy
// queues journal deletions and device updates before the corresponding inserts.
// A null result means the archive policy already wrote the page itself.
Future<int> _ldbCommitRestorePage(
  Database db,
  String t, {
  required List<String> pk,
  required bool Function(Map<String, Object?>) keepsLocal,
  required Map<String, Map<String, Object?>> Function() before,
  required Future<List<Map<String, Object?>>?> Function(
    Transaction txn,
    Future<void> Function(void Function(Batch)) queue,
  )
  prepare,
  required Future<void> Function(Transaction) beforePageCommit,
  required void Function() onPageCommitted,
  required void Function(String, int) addChanged,
}) async {
  var copied = 0;
  var pageChanged = 0;
  await db.scopedTransaction((txn) async {
    // Rotate atomically with the first committed page. A killed
    // process must not leave old scratch valid after partial restore.
    await beforePageCommit(txn);
    // CHUNKED, for the same reason commitSyncBatch chunks: sqflite
    // serialises a whole batch's args into ONE platform message, and
    // the decoded_rr sweep below adds a delete per restored second on top.
    const chunkOps = 4000;
    late var batch = txn.batch();
    var ops = 0;
    Future<void> flush() async {
      if (ops == 0) return;
      await batch.commit(noResult: true);
      batch = txn.batch();
      ops = 0;
    }

    Future<void> queue(void Function(Batch) operation) async {
      operation(batch);
      if (++ops >= chunkOps) await flush();
    }

    if (t == 'day_result') await LocalDb._rearmDayUpgrades(txn);
    final rows = await prepare(txn, queue);
    if (rows == null) return;
    // REPLACE the beat set for a colliding second, don't patch it.
    // decoded_rr is keyed by (device_id, ts_ms, beat_index), so a
    // row-by-row replace-insert only overwrites the indices the
    // foreign export actually reaches: importing [500] over a local [700, 710, 720]
    // leaves beats 1 and 2 behind and hands that second a spliced
    // foreign/local RR series — silently wrong RMSSD, out of a restore.
    // [LocalDb._queueDecodedOneHz] guards the identical hazard on the write
    // path with a DELETE ahead of its inserts.
    //
    // Here the delete has to TRAIL the inserts and be bounded by the
    // highest index this page carried, because a second's beats can
    // straddle a page boundary: a leading `DELETE WHERE rec_ts = ?` on
    // page 2 would wipe the beats page 1 just imported. Trailing +
    // bounded is idempotent across the split — page 1 inserts 0,1 and
    // clears >1; page 2 inserts 2,3 and clears >3 — and beat_index is
    // dense by construction, so "everything past the last one" is
    // exactly the stale local tail.
    // v47: keyed on (device_id, ts_ms), the beat's real key — so the
    // tail sweep can only ever clear the WRITING device's stale
    // beats, never the other band's for the same second.
    final highestBeat = <(Object?, Object?), int>{};
    pageChanged = await _ldbCountChangingRows(
      txn,
      t,
      pk,
      rows,
      keepsLocal,
      before: before(),
    );
    for (final row in rows) {
      batch.insert(
        t,
        row,
        conflictAlgorithm: keepsLocal(row)
            ? ConflictAlgorithm.ignore
            : ConflictAlgorithm.replace,
      );
      copied++;
      if (t == 'decoded_rr') {
        final idx = row['beat_index'];
        final key = (row['device_id'], row['ts_ms']);
        if (key.$2 != null && idx is num) {
          final n = idx.toInt();
          final prev = highestBeat[key];
          if (prev == null || n > prev) highestBeat[key] = n;
        }
      }
      if (++ops >= chunkOps) await flush();
    }
    for (final e in highestBeat.entries) {
      // The sweep removes stale local beats: count them, they change
      // what is stored even when the beats carried here are identical.
      pageChanged +=
          Sqflite.firstIntValue(
            await txn.rawQuery(
              'SELECT COUNT(*) FROM decoded_rr WHERE device_id = ? '
              'AND ts_ms = ? AND beat_index > ?',
              [e.key.$1, e.key.$2, e.value],
            ),
          ) ??
          0;
      batch.delete(
        'decoded_rr',
        where: 'device_id = ? AND ts_ms = ? AND beat_index > ?',
        whereArgs: [e.key.$1, e.key.$2, e.value],
      );
      if (++ops >= chunkOps) await flush();
    }
    await flush();
  });
  onPageCommitted();
  addChanged(t, pageChanged);
  return copied;
}

/// Neither the attached copy nor the page writer touches snapshot days.
/// Use the measured day this build can serve, even if its version is older
/// than the import. Recheck local measurements inside the write transaction.
Future<void> _ldbTakeOverSnapshots(
  Database db,
  Database src,
  Set<String> days,
  Map<int, int> mapping,
  Future<Set<String>> Function(String) destCols,
  Future<void> Function(Transaction) beforePageCommit,
  void Function() onPageCommitted,
  void Function(String, String, int, int) record,
) async {
  const series = LocalDb._snapshotSeries;
  Map<String, Object?> translate(Map<String, Object?> row) {
    final version = mapping[row['algo_version']];
    return version == null ? row : {...row, 'algo_version': version};
  }

  Future<Set<String>> srcCols(String t) async => {
        for (final c in await src.rawQuery('PRAGMA table_info($t)'))
          '${c['name']}',
      };
  final dayCols = await srcCols('day_result');
  if (dayCols.isEmpty) return;
  String flag(String c) => dayCols.contains(c) ? c : '0 AS $c';
  final cols = {
    for (final t in ['day_result', ...series])
      if ((await srcCols(t)).isNotEmpty) t: await destCols(t),
  };
  for (final day in days) {
    final headers = await src.rawQuery(
        'SELECT algo_version, ${flag('computed_at')}, ${flag('finalized')}, '
        '${flag('skipped')}, ${flag('partial')}, payload_json LIKE ${LocalDb._importedPayloadLike} AS snap '
        'FROM day_result WHERE day_id = ?',
        [day]);
    if (headers.any((h) => h['algo_version'] is! int)) continue;
    // Compare in this store's numbering, including the stamp left by a
    // one-shot rescale. Apply the same translation to the rows we install.
    final rows = [for (final h in headers) translate(h)];
    // Only the row this build will serve, whole and as final as the
    // snapshot. A newer build's headline-only row stays out, and so does an
    // older import. A whole one refuses the day: a one-shot rescore there
    // changes the series and leaves the stamp.
    if (rows.any((h) =>
        (h['algo_version'] as int) > LocalDb._servedAlgoCeiling &&
        h['partial'] != 1)) {
      continue;
    }
    final readable = [
      for (final h in rows)
        if ((h['algo_version'] as int) <= LocalDb._servedAlgoCeiling) h,
    ];
    if (readable.isEmpty) continue;
    final served = readable.reduce((a, b) =>
        (a['algo_version'] as int) > (b['algo_version'] as int) ? a : b);
    final version = served['algo_version'] as int;
    if (served['snap'] == 1 ||
        served['finalized'] != 1 ||
        served['partial'] == 1 ||
        served['skipped'] == 1) {
      continue;
    }
    final incoming = {
      for (final MapEntry(key: t, value: dest) in cols.entries)
        t: [
          for (final row in await src.query(t,
              where: '${t == 'day_result' ? 'day_id' : 'date'} = ?',
              whereArgs: [day]))
            {
              for (final e in row.entries)
                if (dest.contains(e.key)) e.key: e.value,
            },
        ],
    };
    for (final t in ['day_result', 'metric_series_version']) {
      if (incoming.containsKey(t)) {
        incoming[t] = incoming[t]!.map(translate).toList();
      }
    }
    final carried = {
      for (final h in readable)
        if (h['snap'] != 1) h['algo_version'],
    };
    incoming['day_result']!
        .removeWhere((r) => !carried.contains(r['algo_version']));
    // The series carry no version of their own, so they must be known to be
    // that row's. A rescale writes a later row over an older stamp; a row
    // the stamp's own version was written after is not one.
    final stamp = incoming['metric_series_version']?.firstOrNull;
    final stamped = stamp?['algo_version'];
    if (stamp == null
        ? rows.length > 1
        : (stamp['source'] ?? 'band') != 'band' ||
            stamped is! int ||
            stamped > version ||
            rows.any((h) =>
                h['algo_version'] == stamped &&
                (h['computed_at'] as num? ?? 0) >
                    (served['computed_at'] as num? ?? 0))) {
      continue;
    }
    final changed = <String, int>{};
    await db.scopedTransaction((txn) async {
      await beforePageCommit(txn);
      // This device has its own row, maybe derived in the meantime.
      // An older empty marker is not one.
      final own = await txn.query('day_result',
          columns: ['day_id'],
          where: 'day_id = ? AND payload_json NOT LIKE ${LocalDb._importedPayloadLike} '
              'AND (skipped = 0 OR finalized = 1 OR algo_version >= ?)',
          whereArgs: [day, version],
          limit: 1);
      if (own.isNotEmpty) return;
      Map? bundle(List<Map<String, Object?>> from) {
        if (from.isEmpty) return null;
        try {
          return jsonDecode('${from.first['payload_json']}') as Map;
        } catch (_) {
          return null; // unreadable: no night window to compare
        }
      }

      final previous = bundle(await txn.query('day_result',
          columns: ['payload_json'],
          where: 'day_id = ? AND algo_version <= ?',
          whereArgs: [day, LocalDb._servedAlgoCeiling],
          orderBy: 'algo_version DESC',
          limit: 1));
      for (final MapEntry(key: t, value: add) in incoming.entries) {
        changed[t] = await _ldbCountChangingRows(
            txn, t, await _ldbPrimaryKeyColumns(txn, t), add, (_) => false);
      }
      await txn.delete('day_result',
          where: 'day_id = ? AND payload_json LIKE ${LocalDb._importedPayloadLike}',
          whereArgs: [day]);
      for (final t in series) {
        await txn.delete(t, where: 'date = ?', whereArgs: [day]);
      }
      final batch = txn.batch();
      for (final MapEntry(key: t, value: add) in incoming.entries) {
        for (final row in add) {
          batch.insert(t, row, conflictAlgorithm: ConflictAlgorithm.replace);
        }
      }
      await batch.commit(noResult: true);
      await LocalDb._rearmDayUpgrades(txn);
      await ActivityStore.queueNapsCoveredBy(
          txn,
          day,
          bundle([
                for (final row in incoming['day_result']!)
                  if (row['algo_version'] == version) row,
              ]) ??
              const {},
          previous: previous);
      // Naps decided here go into the new bundle too.
      if ((await txn.query('sleep_nap',
              columns: ['day_id'],
              where: 'day_id = ?',
              whereArgs: [day],
              limit: 1))
          .isNotEmpty) {
        await ActivityStore.markDayChanged(txn, day);
      }
    });
    onPageCommitted();
    if (changed.isEmpty) continue;
    changed.forEach((t, n) => record(day, t, incoming[t]!.length, n));
  }
}
