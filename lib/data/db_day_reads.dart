part of 'db.dart';

// LocalDb supplies the current handle and owns the served-version ceiling.

Future<Map<String, dynamic>?> _ldbDayResult(DatabaseExecutor db, String dayId) async {
  final rows = await db.query(
    'day_result',
    where: 'day_id = ? AND algo_version <= ?',
    whereArgs: [dayId, LocalDb._servedAlgoCeiling],
    orderBy: 'algo_version DESC',
    limit: 1,
  );
  return rows.isEmpty ? null : LocalDb._withDate(rows.first);
}

/// Every served day's bundle, a few at a time, so a long history is never
/// all in memory at once (a bundle carries its curves). Oldest day first.
Future<void> _ldbEachServedBundleBatch(
  Database db,
  Future<void> Function(List<String> days, List<Object?> payloads) each, {
  int size = 20,
}) async {
  final ids = [
    for (final r in await db.rawQuery(
      'SELECT r.day_id FROM day_result r ${LocalDb._servedDayJoin} ORDER BY r.day_id',
    ))
      '${r['day_id']}',
  ];
  for (var i = 0; i < ids.length; i += size) {
    final end = i + size > ids.length ? ids.length : i + size;
    final chunk = ids.sublist(i, end);
    final rows = await db.rawQuery(
      'SELECT r.day_id, r.payload_json FROM day_result r ${LocalDb._servedDayJoin} '
      'WHERE r.day_id IN (${List.filled(chunk.length, '?').join(',')})',
      chunk,
    );
    await each(
      [for (final r in rows) '${r['day_id']}'],
      [for (final r in rows) r['payload_json']],
    );
  }
}

Future<List<dynamic>?> _ldbStoredNaps(DatabaseExecutor db, String dayId) async {
  if (!await LocalDb.hasJson1(db)) {
    final rows = await db.rawQuery(
      'SELECT payload_json FROM day_result '
      'WHERE day_id = ? AND algo_version <= ? '
      'ORDER BY algo_version DESC LIMIT 1',
      [dayId, LocalDb._servedAlgoCeiling],
    );
    return rows.isEmpty ? null : storedNapsOf(rows.first['payload_json']);
  }
  final rows = await db.rawQuery(
    "SELECT CASE WHEN json_valid(payload_json) THEN "
    "json_extract(payload_json, '\$.naps.value') END AS naps "
    'FROM day_result WHERE day_id = ? AND algo_version <= ? '
    'ORDER BY algo_version DESC LIMIT 1',
    [dayId, LocalDb._servedAlgoCeiling],
  );
  final raw = rows.isEmpty ? null : rows.first['naps'];
  if (raw is! String) return null;
  try {
    final v = jsonDecode(raw);
    return v is List ? v : null;
  } catch (_) {
    return null;
  }
}

Future<({num? onsetMs, num? onsetClockSec})?> _ldbStoredNightClock(
  DatabaseExecutor db,
  String dayId,
) async {
  if (!await LocalDb.hasJson1(db)) {
    final rows = await db.rawQuery(
      'SELECT payload_json, skipped FROM day_result '
      'WHERE day_id = ? AND algo_version <= ? '
      'ORDER BY algo_version DESC LIMIT 1',
      [dayId, LocalDb._servedAlgoCeiling],
    );
    if (rows.isEmpty) return null;
    return storedNightClockOf(
      rows.first['payload_json'],
      skippedColumn: (rows.first['skipped'] as num?)?.toInt() == 1,
    );
  }
  // Nested CASE: json_extract raises on a malformed document and only CASE
  // branches are evaluated lazily.
  final rows = await db.rawQuery(
    'SELECT '
    "CASE WHEN json_valid(payload_json) THEN CASE WHEN "
    "json_type(payload_json, '\$.skipped') = 'true' THEN 1 ELSE 0 END "
    'ELSE 1 END AS bad, '
    "CASE WHEN json_valid(payload_json) THEN "
    "json_extract(payload_json, '\$.sleep.window.value.onset_ms') END "
    'AS onset_ms, '
    "CASE WHEN json_valid(payload_json) THEN "
    "json_extract(payload_json, '\$.scalars.sleep_onset_sec') END "
    'AS onset_clock, skipped '
    'FROM day_result WHERE day_id = ? AND algo_version <= ? '
    'ORDER BY algo_version DESC LIMIT 1',
    [dayId, LocalDb._servedAlgoCeiling],
  );
  if (rows.isEmpty) return null;
  final r = rows.first;
  if (r['bad'] == 1 || (r['skipped'] as num?)?.toInt() == 1) return null;
  final onset = r['onset_ms'], clock = r['onset_clock'];
  return (
    onsetMs: onset is num ? onset : null,
    onsetClockSec: clock is num ? clock : null,
  );
}

Future<List<Map<String, dynamic>>> _ldbRecentDayResults(
  DatabaseExecutor db,
  int limit,
) async {
  // For each day_id pick MAX(algo_version), then join back for the full row.
  final rows = await db.rawQuery(
    'SELECT r.* FROM day_result r '
    '${LocalDb._servedNewestDaysJoin} '
    'ORDER BY r.day_id DESC',
    [limit],
  );
  return [for (final r in rows) LocalDb._withDate(r)];
}

Future<List<Map<String, dynamic>>> _ldbRecentDayResultsMeta(
  DatabaseExecutor db,
  int limit,
) async {
  final rows = await db.rawQuery(
    'SELECT r.day_id, r.algo_version, r.computed_at, r.finalized, '
    'r.skipped, r.partial, r.rhr, r.rmssd, r.readiness '
    'FROM day_result r '
    '${LocalDb._servedNewestDaysJoin} '
    'ORDER BY r.day_id DESC',
    [limit],
  );
  return [for (final r in rows) LocalDb._withDate(r)];
}

Future<List<Map<String, dynamic>>> _ldbRecentDayScalars(
  DatabaseExecutor db,
  int limit,
  List<String> keys,
) async {
  if (!await LocalDb.hasJson1(db)) {
    final rows = await db.rawQuery(
      'SELECT r.day_id, r.payload_json FROM day_result r '
      '${LocalDb._servedNewestDaysJoin} ORDER BY r.day_id DESC',
      [limit],
    );
    // Off the UI isolate: a bundle carries its curves, and this is the
    // slow-phone path.
    final payloads = [for (final r in rows) r['payload_json']];
    final facts = await Isolate.run(
      () => [for (final p in payloads) dayScalarsOf(p, keys)],
    );
    return [
      for (var i = 0; i < rows.length; i++)
        LocalDb._withDate({'day_id': rows[i]['day_id'], ...facts[i]}),
    ];
  }
  // Nested CASE rather than AND: json_type/json_extract RAISE on a malformed
  // document, and SQLite only promises lazy evaluation for CASE branches —
  // one corrupt bundle must null its own day, not fail the whole read.
  final cols = [
    for (final k in keys)
      'CASE WHEN json_valid(r.payload_json) THEN '
          "CASE WHEN json_type(r.payload_json, '\$.scalars.$k') "
          "IN ('integer', 'real') "
          "THEN json_extract(r.payload_json, '\$.scalars.$k') END "
          'END AS "$k"',
  ];
  final rows = await db.rawQuery(
    'SELECT r.day_id${cols.isEmpty ? '' : ', ${cols.join(', ')}'} '
    'FROM day_result r '
    '${LocalDb._servedNewestDaysJoin} '
    'ORDER BY r.day_id DESC',
    [limit],
  );
  return [for (final r in rows) LocalDb._withDate(r)];
}

Future<Map<String, int>> _ldbDayResultVersions(DatabaseExecutor db) async {
  final rows = await db.rawQuery(
    'SELECT day_id, MAX(algo_version) AS v FROM day_result '
    'WHERE algo_version <= ? GROUP BY day_id',
    [LocalDb._servedAlgoCeiling],
  );
  return {
    for (final r in rows)
      if (r['day_id'] is String && r['v'] is num)
        r['day_id'] as String: (r['v'] as num).toInt(),
  };
}

Future<List<Map<String, dynamic>>> _ldbSleepWindowRows(
  DatabaseExecutor db,
  int limit,
  String? before,
) async {
  // Stream the served versions newest first from the covering day/version
  // index. CROSS JOIN keeps that stream outside the row lookup, so SQLite
  // can stop after N non-skipped days instead of fetching and sorting every
  // day's row (whose skipped column sits after the large payload).
  // The limit MUST follow skipped: a newer skip must neither consume a slot
  // nor fall back to an older non-skipped version of the same day.
  return db.rawQuery(
    'SELECT r.day_id AS day_id, r.window_json AS window_json, '
    // Legacy v9 rows keep window_json = '{}' and carry the offset in the
    // payload; ship the payload only for those.
    "CASE WHEN r.window_json LIKE '%offset_ms%' THEN NULL "
    'ELSE r.payload_json END AS payload_json '
    'FROM (${LocalDb._servedVersions} ORDER BY day_id DESC) m '
    'CROSS JOIN day_result r ${LocalDb._servedOn} '
    'WHERE r.skipped = 0 '
    '${before == null ? '' : 'AND m.day_id < ? '}'
    'ORDER BY m.day_id DESC LIMIT ?',
    [?before, limit],
  );
}

Future<String?> _ldbSleepWindowJsonFor(DatabaseExecutor db, String dayId) async {
  final rows = await db.rawQuery(
    'SELECT r.window_json AS window_json '
    'FROM day_result r '
    '${LocalDb._servedDayJoin} '
    'WHERE r.skipped = 0 AND r.day_id = ? LIMIT 1',
    [dayId],
  );
  return rows.isEmpty ? null : rows.first['window_json'] as String?;
}

Future<List<String>> _ldbDayResultDayIdsDesc(DatabaseExecutor db) async {
  final rows = await db.rawQuery(
    'SELECT day_id FROM day_result WHERE algo_version <= ? '
    'GROUP BY day_id ORDER BY day_id DESC',
    [LocalDb._servedAlgoCeiling],
  );
  return [
    for (final r in rows)
      if (r['day_id'] is String) r['day_id'] as String,
  ];
}

Future<List<Map<String, Object?>>> _ldbHypnogramRowsNoJson1(Database db) async {
  final rows = <Map<String, Object?>>[];
  await _ldbEachServedBundleBatch(db, (days, payloads) async {
    rows.addAll(await Isolate.run(() => [
          for (var i = 0; i < days.length; i++)
            ...hypnogramRowsOf(days[i], payloads[i]),
        ]));
  });
  final order = {for (var i = 0; i < rows.length; i++) rows[i]: i};
  num? start(Map<String, Object?> r) => r['start_ts'] is num ? r['start_ts'] as num : null;
  rows.sort((a, b) {
    final d = (a['date'] as String).compareTo(b['date'] as String);
    if (d != 0) return d;
    final x = start(a), y = start(b);
    if (x == null || y == null) {
      if (x == null && y != null) return -1;
      if (y == null && x != null) return 1;
    } else if (x != y) {
      return x.compareTo(y);
    }
    return order[a]!.compareTo(order[b]!);
  });
  return rows;
}

Future<Set<String>> _ldbDaysWithSleepTst(Database db) async {
  if (!await LocalDb.hasJson1(db)) {
    final out = <String>{};
    await _ldbEachServedBundleBatch(db, (days, payloads) async {
      final has = await Isolate.run(
        () => [for (final p in payloads) hasSleepTst(p)],
      );
      for (var i = 0; i < days.length; i++) {
        if (has[i]) out.add(days[i]);
      }
    });
    return out;
  }
  final rows = await db.rawQuery(
    'SELECT r.day_id FROM day_result r '
    '${LocalDb._servedDayJoin} '
    // json_valid() first: json_extract() ERRORS on a malformed payload, and a
    // corrupt bundle must degrade to "no sleep that day", never take out the
    // whole Records screen.
    'WHERE json_valid(r.payload_json) '
    "AND json_extract(r.payload_json, '\$.sleep.accounting.value.tst_sec') "
    'IS NOT NULL',
  );
  return {
    for (final r in rows)
      if (r['day_id'] is String) r['day_id'] as String,
  };
}

Future<List<String>> _ldbAvailableDayIds(DatabaseExecutor db) async {
  // Latest version per day (matches [dayResult]), then drop skip-markers.
  final rows = await db.rawQuery(
    'SELECT r.day_id FROM day_result r '
    '${LocalDb._servedDayJoin} '
    'WHERE r.skipped = 0 '
    'ORDER BY r.day_id DESC',
  );
  return [
    for (final r in rows)
      if (r['day_id'] is String && (r['day_id'] as String).isNotEmpty)
        r['day_id'] as String,
  ];
}

Future<Set<String>> _ldbDayResultIds(DatabaseExecutor db, int algoVersion) async {
  final rows = await db.query(
    'day_result',
    columns: ['day_id'],
    where: 'algo_version = ? AND skipped = 0 AND partial = 0',
    whereArgs: [algoVersion],
  );
  return {for (final r in rows) r['day_id'] as String};
}

/// Covering index for [LocalDb.availableDayIds] and [LocalDb.dayResultIds]. `skipped` and
/// `partial` sit after `payload_json` in the row, so filtering on them
/// without it follows every bundle's overflow chain (tens of MB over a
/// long history) to return a list of day labels. Built on first use, off
/// `openDatabase`, so that one-time walk never runs under the launch
/// watchdog. A failure leaves the reads on the table, as before.
Future<void> _ldbEnsureDayResultServedIndex(Database db) async {
  try {
    final have = await db.rawQuery(
      "SELECT 1 FROM sqlite_master WHERE type = 'index' AND name = ?",
      ['idx_day_result_served'],
    );
    if (have.isNotEmpty) return;
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_day_result_served '
      'ON day_result(algo_version, day_id, skipped, partial)',
    );
  } catch (_) {}
}

Future<Set<String>> _ldbFinalizedDayIds(Database db, int algoVersion) async {
  final indexed = await LocalDb._ensureDayResultImportedFlag(db);
  final rows = await db.query(
    'day_result',
    columns: ['day_id'],
    where: indexed
        ? 'algo_version = ? AND finalized = 1 AND imported = 0'
        : 'algo_version = ? AND finalized = 1 '
            'AND payload_json NOT LIKE ${LocalDb._importedPayloadLike}',
    whereArgs: [algoVersion],
  );
  return {for (final r in rows) r['day_id'] as String};
}
