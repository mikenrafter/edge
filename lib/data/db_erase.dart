part of 'db.dart';

// LocalDb owns the reader barrier, write gate, transactions and identity.
// Derived-only clearing does not erase the inputs for a later recomputation.
Future<void> _ldbClearDerivedDays(Transaction txn, List<String> sorted) async {
  for (final (table, column) in const [
    ('day_result', 'day_id'),
    ('metric_series', 'date'),
    ('metric_series_version', 'date'),
    ('metric_method', 'date'),
    ('sleep_session_candidates', 'day_id'),
    ('wake_day_features', 'day_id'),
  ]) {
    for (final chunk in LocalDb._sqlVarChunks(sorted)) {
      await txn.rawDelete(
        'DELETE FROM $table WHERE $column IN '
        '(${List.filled(chunk.length, '?').join(',')})',
        chunk,
      );
    }
  }
}

Future<int> _ldbDeleteDays(
  Transaction txn,
  List<String> sorted,
  Set<String> dayIds,
  Future<int> Function(Transaction, String) deleteSteps,
) async {
  int deleted = 0;
  Future<void> deleteByIn(
    Transaction txn,
    String table,
    String column,
    List<String> values,
  ) async {
    // Chunked: "select all" on a multi-year history binds one day label per
    // parameter, which would blow SQLITE_MAX_VARIABLE_NUMBER.
    for (final chunk in LocalDb._sqlVarChunks(values)) {
      final placeholders = List.filled(chunk.length, '?').join(',');
      deleted += await txn.rawDelete(
        'DELETE FROM $table WHERE $column IN ($placeholders)',
        chunk,
      );
    }
  }

  // `raw_archive` frames are kept, but a later archive re-drive must not
  // decode them back into a day the user deleted: record the windows.
  final prevRow = await txn.query(
    'compute_freshness',
    where: 'key = ?',
    whereArgs: [LocalDb.kRedriveExcludedKey],
    limit: 1,
  );
  // An unreadable earlier list is replaced, not fatal: the deletion
  // itself must still go through.
  final excluded = LocalDb._mergeWindows([
    ...?(prevRow.isEmpty
        ? null
        : LocalDb._parseWindows(prevRow.first['payload_json'])),
    for (final dayId in sorted) LocalDb._localDayWindow(dayId),
  ]);
  await txn.insert('compute_freshness', {
    'key': LocalDb.kRedriveExcludedKey,
    'payload_json': jsonEncode([
      for (final w in excluded) [w.$1, w.$2],
    ]),
    'updated_at': DateTime.now().millisecondsSinceEpoch,
  }, conflictAlgorithm: ConflictAlgorithm.replace);
  // The archived copy of these seconds goes too — "delete this day" is a
  // privacy action, and the archive holds the same data, compressed.
  deleted += await SubstrateArchive.deleteRanges(txn, [
    for (final dayId in sorted) LocalDb._localDayWindow(dayId),
  ]);
  for (final dayId in sorted) {
    final (startSec, endSec) = LocalDb._localDayWindow(dayId);
    deleted += await txn.delete(
      'decoded_rr',
      where: 'rec_ts >= ? AND rec_ts < ?',
      whereArgs: [startSec, endSec],
    );
    deleted += await txn.delete(
      'decoded_onehz',
      where: 'rec_ts >= ? AND rec_ts < ?',
      whereArgs: [startSec, endSec],
    );
    deleted += await txn.delete(
      'samples',
      where: 'ts >= ? AND ts < ?',
      whereArgs: [startSec, endSec],
    );
    deleted += await txn.delete(
      'events',
      where: 'ts >= ? AND ts < ?',
      whereArgs: [startSec, endSec],
    );
    deleted += await txn.delete(
      'band_events',
      where: 'ts >= ? AND ts < ?',
      whereArgs: [startSec, endSec],
    );
    deleted += await txn.delete(
      'band_battery',
      where: 'ts >= ? AND ts < ?',
      whereArgs: [startSec, endSec],
    );
    deleted += await deleteSteps(txn, dayId);
    // CASCADE the GPS route and the typed sets BEFORE their session row
    // disappears — otherwise the join key is gone and every lat/lng point
    // of a deleted run (and every logged set) stays on disk forever. Must
    // run first: once `sessions` is deleted the subquery is empty and the
    // children are unreachable.
    for (final child in const [
      'workout_route',
      'workout_split',
      'strength_set',
      'session_sensor',
      'external_hr',
    ]) {
      deleted += await txn.rawDelete(
        'DELETE FROM $child WHERE session_id IN '
        '(SELECT id FROM sessions WHERE start_ts >= ? AND start_ts < ?)',
        [startSec, endSec],
      );
    }
    // HYROX rows are NOT children of `sessions`: their key is the hyrox
    // session id, and a segment's `workout_id` merely points at one.
    // Treating them as session children matched nothing (a privacy leak
    // on delete) and could delete a race segment whose string id collided
    // with a workout id.
    //
    // A race belongs to a day when it STARTS that day, or when one of its
    // segments OVERLAPS it. Overlap is not "starts inside": a segment that
    // began yesterday and is still open, or ends today, was recorded on
    // this day too. An open segment has no end, so it overlaps every later
    // window. Deleting either day takes the WHOLE race — half a race is a
    // record nobody can read.
    //
    // The ids are read first and deleted second: deleting the segments
    // before the parent statement would empty the very subquery the parent
    // delete is built from, which is how a cross-midnight race used to
    // survive its own deletion.
    // An open segment only overlaps later days while the session is still
    // live; a FINALIZED race (incl. an abandoned DNF with an open cut
    // segment) is bounded by COALESCE(session.end_ts, session.start_ts).
    // The predicate is the shared LocalDb._hyroxInWindowSql so export and delete
    // cannot drift apart.
    final hyroxIds = <String>[
      for (final r in await txn.query(
        'hyrox_session',
        columns: ['id'],
        where: 'id IN ${LocalDb._hyroxInWindowSql}',
        whereArgs: [
          startSec,
          endSec,
          endSec,
          startSec,
          startSec,
          startSec,
          startSec,
        ],
      ))
        r['id'] as String,
    ];
    for (final chunk in LocalDb._sqlVarChunks(hyroxIds)) {
      final marks = List.filled(chunk.length, '?').join(',');
      // Collect the linked workouts BEFORE the segment rows go: a segment
      // deleted with its `sessions` row left behind would orphan the
      // workout's route and splits on a day the user asked to delete.
      final linked = await txn.query(
        'hyrox_segment',
        columns: ['workout_id'],
        where: 'session_id IN ($marks) AND workout_id IS NOT NULL',
        whereArgs: chunk,
      );
      for (final w in linked) {
        final wid = w['workout_id'] as String;
        await txn.delete(
          'workout_route',
          where: 'session_id = ?',
          whereArgs: [wid],
        );
        await txn.delete(
          'workout_split',
          where: 'session_id = ?',
          whereArgs: [wid],
        );
        await txn.delete(
          'session_sensor',
          where: 'session_id = ?',
          whereArgs: [wid],
        );
        await txn.delete(
          'strength_set',
          where: 'session_id = ?',
          whereArgs: [wid],
        );
        await txn.delete(
          'external_hr',
          where: 'session_id = ?',
          whereArgs: [wid],
        );
        deleted += await txn.delete(
          'sessions',
          where: 'id = ?',
          whereArgs: [wid],
        );
      }
      deleted += await txn.rawDelete(
        'DELETE FROM hyrox_segment WHERE session_id IN ($marks)',
        chunk,
      );
      deleted += await txn.rawDelete(
        'DELETE FROM hyrox_session WHERE id IN ($marks)',
        chunk,
      );
    }
    // Triathlon rows are NOT children of `sessions`: their key is the
    // triathlon session id, and a segment's `workout_id` merely points at
    // one. Treating them as session children matched nothing (a privacy
    // leak on delete) and could delete a race segment whose string id
    // collided with a workout id.
    //
    // A race belongs to a day when it STARTS that day, or when one of its
    // segments OVERLAPS it. Overlap is not "starts inside": a segment that
    // began yesterday and is still open, or ends today, was recorded on
    // this day too. An open segment has no end, so it overlaps every later
    // window. Deleting either day takes the WHOLE race — half a race is a
    // record nobody can read.
    //
    // The ids are read first and deleted second: deleting the segments
    // before the parent statement would empty the very subquery the parent
    // delete is built from, which is how a cross-midnight race used to
    // survive its own deletion.
    // Same predicate as the export: LocalDb._triathlonInWindowSql.
    final triIds = <String>[
      for (final r in await txn.query(
        'triathlon_session',
        columns: ['id'],
        where: 'id IN ${LocalDb._triathlonInWindowSql}',
        whereArgs: [
          startSec,
          endSec,
          endSec,
          startSec,
          startSec,
          startSec,
          startSec,
        ],
      ))
        r['id'] as String,
    ];
    for (final chunk in LocalDb._sqlVarChunks(triIds)) {
      final marks = List.filled(chunk.length, '?').join(',');
      // Collect the linked workouts BEFORE the segment rows go: a segment
      // deleted with its `sessions` row left behind would orphan the
      // workout's route and splits on a day the user asked to delete.
      final linked = await txn.query(
        'triathlon_segment',
        columns: ['workout_id'],
        where: 'session_id IN ($marks) AND workout_id IS NOT NULL',
        whereArgs: chunk,
      );
      for (final w in linked) {
        final wid = w['workout_id'] as String;
        await txn.delete(
          'workout_route',
          where: 'session_id = ?',
          whereArgs: [wid],
        );
        await txn.delete(
          'workout_split',
          where: 'session_id = ?',
          whereArgs: [wid],
        );
        await txn.delete(
          'session_sensor',
          where: 'session_id = ?',
          whereArgs: [wid],
        );
        await txn.delete(
          'strength_set',
          where: 'session_id = ?',
          whereArgs: [wid],
        );
        await txn.delete(
          'external_hr',
          where: 'session_id = ?',
          whereArgs: [wid],
        );
        deleted += await txn.delete(
          'sessions',
          where: 'id = ?',
          whereArgs: [wid],
        );
      }
      deleted += await txn.rawDelete(
        'DELETE FROM triathlon_segment WHERE session_id IN ($marks)',
        chunk,
      );
      deleted += await txn.rawDelete(
        'DELETE FROM triathlon_session WHERE id IN ($marks)',
        chunk,
      );
    }
    deleted += await txn.delete(
      'sessions',
      where: 'start_ts >= ? AND start_ts < ?',
      whereArgs: [startSec, endSec],
    );
    // Kept forever elsewhere as "the only copy", which is exactly why a
    // privacy delete must take them: a chest strap's per-second HR, and
    // the night a ring or watch staged for this day (a re-derive would
    // rebuild the deleted night from it).
    deleted += await txn.delete(
      'external_hr',
      where: 'ts >= ? AND ts < ?',
      whereArgs: [startSec, endSec],
    );
    deleted += await txn.rawDelete(
      'DELETE FROM vendor_sleep_epoch WHERE ${LocalDb._vendorNightInWindowSql}',
      [endSec, endSec, startSec, endSec],
    );
    deleted += await txn.delete(
      'live_coverage',
      where: 'end_ts > ? AND start_ts < ?',
      whereArgs: [startSec, endSec],
    );
    // when the band was worn is part of the day too. cut the window out of
    // each overlapping interval, keeping what sticks out either side.
    for (final r in await txn.query(
      'device_coverage',
      where: 'end_ts > ? AND start_ts < ?',
      whereArgs: [startSec, endSec],
    )) {
      final d = r['device_id'], sig = r['signal'];
      final s0 = r['start_ts'] as int, e0 = r['end_ts'] as int;
      await txn.delete(
        'device_coverage',
        where: 'device_id = ? AND signal = ? AND start_ts = ?',
        whereArgs: [d, sig, s0],
      );
      deleted++;
      if (s0 < startSec) {
        await txn.insert('device_coverage', {
          'device_id': d,
          'signal': sig,
          'start_ts': s0,
          'end_ts': startSec,
        }, conflictAlgorithm: ConflictAlgorithm.replace);
      }
      if (e0 > endSec) {
        // an unrelated interval may already own the key (d, sig, endSec);
        // keep whichever reaches further instead of shrinking it.
        final ex = await txn.query(
          'device_coverage',
          columns: ['end_ts'],
          where: 'device_id = ? AND signal = ? AND start_ts = ?',
          whereArgs: [d, sig, endSec],
        );
        final end = (ex.isNotEmpty && (ex.first['end_ts'] as int) > e0)
            ? ex.first['end_ts'] as int
            : e0;
        await txn.insert('device_coverage', {
          'device_id': d,
          'signal': sig,
          'start_ts': endSec,
          'end_ts': end,
        }, conflictAlgorithm: ConflictAlgorithm.replace);
      }
    }
  }
  // A night about to go may be the one that absorbed a neighbouring day's
  // auto-logged nap; queue that day so the nap comes back.
  for (final day in sorted) {
    final stored = await txn.query(
      'day_result',
      columns: ['payload_json'],
      where: 'day_id = ? AND algo_version <= ?',
      whereArgs: [day, kAlgoVersion],
      orderBy: 'algo_version DESC',
      limit: 1,
    );
    if (stored.isEmpty) continue;
    // A payload that will not parse has no readable window; the delete goes
    // on regardless.
    Object? bundle;
    try {
      bundle = jsonDecode(stored.single['payload_json'] as String);
    } catch (_) {}
    if (bundle is Map) {
      await ActivityStore.queueNapsCoveredBy(
        txn,
        day,
        const {},
        previous: bundle,
      );
    }
  }
  await deleteByIn(txn, 'day_result', 'day_id', sorted);
  await deleteByIn(txn, 'metric_series', 'date', sorted);
  await deleteByIn(txn, 'metric_series_version', 'date', sorted);
  await deleteByIn(txn, 'metric_method', 'date', sorted);
  await deleteByIn(txn, 'journal', 'date', sorted);
  await deleteByIn(txn, 'journal_metric', 'date', sorted);
  // Use the frozen log day, which can differ from the phone's current
  // calendar day. Each removed id needs a mark against older full backups.
  final moments = LocalDb._backupTables.owners.singleWhere(
      (table) => table.eraseKind == EraseKind.moment);
  final nowMs = DateTime.now().millisecondsSinceEpoch;
  for (final chunk in LocalDb._sqlVarChunks(sorted)) {
    final slots = List.filled(chunk.length, '?').join(',');
    // Removing every selected row advances the page without an OFFSET.
    while (true) {
      final page = await txn.query('moment', columns: ['id'],
          where: 'day_id IN ($slots)', whereArgs: chunk, limit: 400);
      for (final row in page) {
        if (!await EraseMarker.deleteIn(txn, moments, row['id'] as String, nowMs)) {
          throw StateError('Selected moment was not deleted');
        }
        deleted++;
      }
      if (page.length < 400) break;
    }
  }
  await deleteByIn(txn, 'cycle_log', 'date', sorted);
  await deleteByIn(txn, 'notifications', 'date', sorted);
  await deleteByIn(txn, 'sleep_session_candidates', 'day_id', sorted);
  await deleteByIn(txn, 'wake_day_features', 'day_id', sorted);
  // Day-keyed USER rows. Same class of leak as workout_route: "delete this
  // day" must not leave the user's own logged health data behind.
  await deleteByIn(txn, 'cycle_symptom', 'date', sorted);
  await deleteByIn(txn, 'workout_suggestions', 'date', sorted);
  await deleteByIn(txn, 'sleep_override', 'day_id', sorted);
  await deleteByIn(txn, 'sleep_nap', 'day_id', sorted);
  await deleteByIn(txn, 'activity_suggestions', 'day_id', sorted);
  await deleteByIn(txn, 'activity_review_days', 'day_id', sorted);
  // The frozen readiness headline is a cursor, not a day row, so nothing
  // above reaches it. A pin that outlives its day is that day's readiness
  // still on disk, and it would come back on the chart, in the log and
  // in a push.
  final pinRows = await txn.query(
    'sync_cursor',
    columns: ['value'],
    where: 'name = ?',
    whereArgs: [LocalDb.kFrozenHeadlineCursor],
    limit: 1,
  );
  if (pinRows.isNotEmpty) {
    final pinDay = LocalDb._parseFrozenHeadline(pinRows.first['value'])?.day;
    if (pinDay != null && dayIds.contains(pinDay)) {
      deleted += await txn.delete(
        'sync_cursor',
        where: 'name = ?',
        whereArgs: [LocalDb.kFrozenHeadlineCursor],
      );
    }
  }
  return deleted;
}

Future<List<Map<String, Object?>>> _ldbWipeTables(Database db) {
  final names = {
    ...kRestoreClassification.keys,
    ...LocalDb._backupTables.entries.keys,
  };
  // At most one row per owned table, in a single schema snapshot. Refuse
  // before deletion if the inventory ever outgrows this working set.
  if (names.length > 400) throw StateError('Reset inventory exceeds one page');
  final slots = List.filled(names.length, '?').join(',');
  return db.rawQuery(
    "SELECT name FROM sqlite_master WHERE type = 'table' AND name IN ($slots) "
    // Clear revisions after the decoded/session DELETE triggers have finished.
    "ORDER BY name IN ('input_rev', 'session_ceiling_rev') LIMIT 400",
    names.toList(),
  );
}

Future<int> _ldbWipeRows(
  Transaction txn,
  List<Map<String, Object?>> rows,
) async {
  var deleted = 0;
  for (final r in rows) {
    final t = r['name'];
    if (t is String) deleted += await txn.delete(t);
  }
  return deleted;
}
