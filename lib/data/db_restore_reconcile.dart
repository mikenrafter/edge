part of 'db.dart';

// Snapshot each race once for the entire restore. A skipped parent's verdict
// must survive until its segment table is visited, across every page.
Future<
  ({
    Set<String> tables,
    Future<bool> Function(Transaction, String, Map<String, Object?>) accept,
  })
>
_ldbRestoreRaces(
  Database db,
  Map<String, Map<String, Map<String, Object?>>> removedBeforeWrite,
) async {
  // A LOCAL race wins over an OLDER snapshot, but a NEWER backup must be
  // able to advance it (e.g. the final boundaries recorded on another
  // phone). `discarded` is an explicit local decision and always wins.
  // Segments follow their parent's verdict, because they arrive as separate
  // rows and would otherwise rewrite the boundaries of a skipped race.
  final protectedHyrox = <String>{};
  final hyroxLastEdit = <String, int>{};
  // Session ids whose imported hyrox_session row the merge skipped (locally
  // discarded or newer). Their segment rows must be skipped too: segments
  // follow their parent's verdict, and hyrox_session is merged before
  // hyrox_segment in _ldbRestoreTables, so the set is complete before the
  // segment pass starts.
  final skippedHyrox = <String>{};
  try {
    // A race arrives as a parent row plus its segment rows, and a replaced
    // parent has its local segments cleared first. A restore cut off between
    // the two leaves a parent with none or only some of its segments; if that
    // parent counted as "local and current" the next restore would skip the
    // segments for good. So a parent only earns the newer-than-snapshot
    // protection once every segment its plan calls for is on disk.
    final haveHyroxSegments = <String, int>{
      for (final r in await db.rawQuery(
        'SELECT session_id, COUNT(*) AS n FROM hyrox_segment '
        'GROUP BY session_id',
      ))
        '${r['session_id']}': (r['n'] as num?)?.toInt() ?? 0,
    };
    int? plannedHyroxSegments(Object? planJson) {
      try {
        final j = jsonDecode('$planJson');
        final segs = j is Map ? j['segments'] : null;
        return segs is List ? segs.length : null;
      } catch (_) {
        return null;
      }
    }

    for (final r in await db.query(
      'hyrox_session',
      columns: ['id', 'status', 'updated_at', 'finalized_at', 'plan_json'],
      distinct: true,
    )) {
      final id = '${r['id']}';
      // Finalization is one-way: a finalized local race is a record and is
      // never replaced by an import, not even a newer backup's unfinalized
      // copy. Discarded is an explicit local decision and always wins too.
      // The exception is a finalized race an interrupted import left without
      // all its segments: the next import has to be able to finish it.
      final planned = plannedHyroxSegments(r['plan_json']);
      final cutOff = planned != null && (haveHyroxSegments[id] ?? 0) < planned;
      if (r['status'] == 'discarded' ||
          (r['finalized_at'] != null && !cutOff)) {
        protectedHyrox.add(id);
      }
      if (planned == null || cutOff) continue;
      hyroxLastEdit[id] = (r['updated_at'] as num?)?.toInt() ?? 0;
    }
  } on DatabaseException {
    /* table absent in an older build of this file — nothing to protect */
  }
  // A local race is protected from an import when the athlete explicitly
  // discarded it, or when the local row was edited no earlier than the
  // imported snapshot (a newer backup may still advance the race). [row] is
  // the imported hyrox_session row, null for segment rows.
  bool isHyroxProtected(String id, Map<String, Object?>? row) {
    if (protectedHyrox.contains(id)) return true;
    if (row == null) return false;
    final local = hyroxLastEdit[id];
    if (local == null) return false;
    final theirs = (row['updated_at'] as num?)?.toInt() ?? 0;
    return local >= theirs;
  }

  // A LOCAL race wins over an OLDER snapshot, but a NEWER backup must be
  // able to advance it (e.g. the final boundaries recorded on another
  // phone). `discarded` is an explicit local decision and always wins.
  // Segments follow their parent's verdict, because they arrive as separate
  // rows and would otherwise rewrite the boundaries of a skipped race.
  final protectedTriathlons = <String>{};
  final triLastEdit = <String, int>{};
  final skippedTriathlons = <String>{};
  // A local race is protected from an import when the athlete explicitly
  // discarded it, or when the local row was edited no earlier than the
  // imported snapshot (a newer backup may still advance the race). [row] is
  // the imported triathlon_session row, null for segment rows.
  bool triProtected(String id, Map<String, Object?>? row) {
    if (protectedTriathlons.contains(id)) return true;
    if (row == null) return false;
    final local = triLastEdit[id];
    if (local == null) return false;
    final theirs = (row['updated_at'] as num?)?.toInt() ?? 0;
    return local >= theirs;
  }

  try {
    // A race arrives as a parent row and its segment rows, in separate
    // statements. A restore cut off between the two leaves a parent with
    // none or only some of its segments; if that parent counted as "local
    // and current" the next restore would skip its segments for good. So a
    // parent only earns the newer-than-snapshot protection once every
    // segment its plan calls for is on disk.
    final haveSegments = <String, int>{
      for (final r in await db.rawQuery(
        'SELECT session_id, COUNT(*) AS n FROM triathlon_segment '
        'GROUP BY session_id',
      ))
        '${r['session_id']}': (r['n'] as num?)?.toInt() ?? 0,
    };
    int? plannedSegments(Object? planJson) {
      try {
        final j = jsonDecode('$planJson');
        final segs = j is Map ? j['segments'] : null;
        return segs is List ? segs.length : null;
      } catch (_) {
        return null;
      }
    }

    for (final r in await db.query(
      'triathlon_session',
      columns: ['id', 'status', 'updated_at', 'finalized_at', 'plan_json'],
      distinct: true,
    )) {
      final id = '${r['id']}';
      // Same rule as hyrox: finalization is one-way, so a finalized local
      // race is never replaced by an import, however new.
      // The exception is a finalized race an interrupted import left without
      // all its segments: the next import has to be able to finish it.
      final planned = plannedSegments(r['plan_json']);
      final cutOff = planned != null && (haveSegments[id] ?? 0) < planned;
      if (r['status'] == 'discarded' ||
          (r['finalized_at'] != null && !cutOff)) {
        protectedTriathlons.add(id);
      }
      if (planned == null || cutOff) continue;
      triLastEdit[id] = (r['updated_at'] as num?)?.toInt() ?? 0;
    }
  } on DatabaseException {
    /* table absent in an older build of this file — nothing to protect */
  }

  Future<bool> accept(
    Transaction txn,
    String t,
    Map<String, Object?> row,
  ) async {
    if (t == 'hyrox_session' && isHyroxProtected('${row['id']}', row)) {
      skippedHyrox.add('${row['id']}');
      return false; // locally discarded/finalized, or newer than the snapshot
    }
    if (t == 'hyrox_session') {
      // The session pass runs before the segment pass and FKs are
      // off: a replaced parent would keep local segment rows the
      // backup does not carry. Delete them so the restored race
      // shows exactly the backup's segments. Skipped (protected)
      // sessions never reach here, so their segments stay protected.
      // MUST run on the transaction (txn), not db — calling db.*
      // inside db.transaction deadlocks.
      // Kept aside first: the same segments written back are not
      // a change (see [_ldbCountChangingRows]).
      final segPk = await _ldbPrimaryKeyColumns(txn, 'hyrox_segment');
      final gone = removedBeforeWrite['hyrox_segment'] ??= {};
      for (final r in await txn.query(
        'hyrox_segment',
        where: 'session_id = ?',
        whereArgs: ['${row['id']}'],
      )) {
        gone[[for (final c in segPk) _ldbStoredKeyPart(r[c])].join('\u0000')] =
            r;
      }
      await txn.delete(
        'hyrox_segment',
        where: 'session_id = ?',
        whereArgs: ['${row['id']}'],
      );
    }
    if (t == 'hyrox_segment' &&
        (isHyroxProtected('${row['session_id']}', null) ||
            skippedHyrox.contains('${row['session_id']}'))) {
      return false; // parent skipped — the segments follow its verdict
    }
    if (t == 'triathlon_session' && triProtected('${row['id']}', row)) {
      // Locally discarded, or newer than the snapshot. Its
      // segments are skipped with it: the parent table is merged
      // first, so the verdict is already known when they arrive.
      skippedTriathlons.add('${row['id']}');
      return false;
    }
    if (t == 'triathlon_segment' &&
        (protectedTriathlons.contains('${row['session_id']}') ||
            skippedTriathlons.contains('${row['session_id']}'))) {
      return false;
    }
    return true;
  }

  return (
    tables: const {
      'hyrox_session',
      'hyrox_segment',
      'triathlon_session',
      'triathlon_segment',
    },
    accept: accept,
  );
}

Future<Map<String, List<String>>> _ldbRestoreOwners(
  Database src,
  String t,
  List<Map<String, Object?>> page,
  bool sourceHasActivityDecisions,
) async {
  // A confirmed activity belongs to its review decision even when the
  // user moved its window. Match by that identity, not just overlap.
  // Read only the owners for this page; older backups have no ledger.
  final activityOwners = <String, List<String>>{};
  if (sourceHasActivityDecisions) {
    final kind = t == 'sleep_nap' ? 'nap' : 'workout';
    final links = [
      for (final r in page)
        t == 'sleep_nap'
            ? '${r['day_id']}:${r['start_ts']}'
            : r['id'] as String,
    ];
    for (final chunk in LocalDb._sqlVarChunks(links)) {
      final owners = await src.query(
        'activity_suggestions',
        columns: ['id', 'linked_id'],
        where:
            "kind = '$kind' AND status = 'confirmed' AND "
            "linked_id IN (${List.filled(chunk.length, '?').join(',')})",
        whereArgs: chunk,
      );
      for (final owner in owners) {
        activityOwners
            .putIfAbsent(owner['linked_id'] as String, () => [])
            .add(owner['id'] as String);
      }
    }
  }
  return activityOwners;
}

// This state is per table, not per page. The snapshot and replaced dates span
// all pages while the live checks and queued deletions use the current transaction.
Future<
  ({
    bool Function(Map<String, Object?>) keepsLocal,
    bool reconcile,
    Future<bool> Function(
      Transaction,
      Map<String, Object?>,
      Map<String, List<String>>,
      Future<void> Function(void Function(Batch)),
    )
    accept,
  })
>
_ldbRestorePolicy(
  Database db,
  String t,
  (List<String>, String?)? edited,
  Set<String> finalizedDays,
) async {
  // sleep_user_profile is an accumulator (one fold per finalized
  // night), so the local-wins rule below would let a few local nights
  // throw away a backup's months. The side that folded more nights
  // keeps it; restored nights arrive finalized and never re-fold.
  final localProfileNights = t == 'baselines'
      ? SleepProfilePolicy.foldedDays(
          (await LocalDb.baseline(
                'sleep_user_profile',
                executor: db,
              ))?['payload_json']
              as String?,
        ).length
      : 0;
  // Hand-entered rows the user may have edited since the backup was
  // taken. A plain REPLACE handed every colliding key back to the
  // backup's older copy: a rewritten journal note, a corrected lab
  // value or sleep window, a finished workout turned back into the
  // 'live' one a mid-workout backup caught. So the newer side keeps
  // the key; a table with no edit stamp keeps the local row, and a
  // restore only adds what this install has lost.
  //
  // Snapshotted BEFORE the table merges, so a key the backup fills in
  // on page 1 does not read as "local" on page 2.
  final localEdits = <String, int>{};
  String editKey(Map<String, Object?> r) =>
      [for (final c in edited!.$1) '${r[c]}'].join('|');
  if (edited != null) {
    final keys = edited.$1.join(', ');
    final stamp = edited.$2 == null ? '0' : 'MAX(COALESCE(${edited.$2}, 0))';
    for (final r in await db.rawQuery(
      'SELECT $keys, $stamp AS f FROM $t GROUP BY $keys',
    )) {
      localEdits[editKey(r)] = (r['f'] as num?)?.toInt() ?? 0;
    }
    // Also seed deletion tombstones for `alarms` so an older unified
    // backup cannot resurrect an alarm deleted locally on this install.
    if (t == 'alarms') {
      for (final r in await db.query(
        'sync_cursor',
        columns: ['name', 'value'],
        where: "name LIKE '${LocalDb._kAlarmDeletedPrefix}%'",
      )) {
        final deletedId = (r['name'] as String).substring(
          LocalDb._kAlarmDeletedPrefix.length,
        );
        final deletedAt = int.tryParse('${r['value']}') ?? 0;
        final prev = localEdits[deletedId];
        if (prev == null || deletedAt > prev) {
          localEdits[deletedId] = deletedAt;
        }
      }
    }
  }
  // Sets already replaced wholesale by a newer backup copy — the
  // local set is cleared once, on the first row, never per page.
  final replacedSets = <String>{};

  // A device with its own finalized history keeps its own
  // baselines (the frozen movement floor among them).
  bool keepsLocal(Map<String, Object?> row) =>
      t == 'baselines' &&
      (row['key'] == 'sleep_user_profile'
          ? SleepProfilePolicy.foldedDays(
                  row['payload_json'] as String?,
                ).length <=
                localProfileNights
          : finalizedDays.isNotEmpty);

  Future<bool> accept(
    Transaction txn,
    Map<String, Object?> row,
    Map<String, List<String>> activityOwners,
    Future<void> Function(void Function(Batch)) queue,
  ) async {
    if (t == 'sleep_nap' || t == 'sessions') {
      var keepLocalDecision = false;
      final link = t == 'sleep_nap'
          ? '${row['day_id']}:${row['start_ts']}'
          : row['id'];
      final owners = activityOwners[link];
      for (final chunk in LocalDb._sqlVarChunks(owners ?? <String>[])) {
        final decided = await txn.query(
          'activity_suggestions',
          columns: ['id'],
          where:
              "status != 'pending' AND "
              "id IN (${List.filled(chunk.length, '?').join(',')})",
          whereArgs: chunk,
          limit: 1,
        );
        if (decided.isNotEmpty) {
          keepLocalDecision = true;
          break;
        }
      }
      if (keepLocalDecision) {
        // The decision merge below keeps this local answer. Do not
        // import the losing answer's activity, including after discard.
        // Recompose any day bundle that the backup may bring back.
        if (t == 'sleep_nap') {
          await ActivityStore.markDayChanged(txn, row['day_id'] as String);
        }
        return false;
      }
    }
    if (t == 'sleep_nap') {
      final local = await txn.query(
        'sleep_nap',
        where: 'start_ts < ? AND end_ts > ? AND created_at >= ?',
        whereArgs: [row['end_ts'], row['start_ts'], row['created_at']],
      );
      // A newer local correction has already answered this window.
      if (local.isNotEmpty) return false;
    }
    if (edited != null) {
      final key = editKey(row);
      var mine = localEdits[key];
      // Re-read current alarm timestamp and deletion tombstone
      // inside `txn` so a concurrent UI edit or deletion committed
      // after the pre-loop snapshot cannot be undone by restore.
      if (t == 'alarms') {
        final alarmId = '${row['id']}';
        final liveRow = await txn.query(
          'alarms',
          columns: ['updated_at'],
          where: 'id = ?',
          whereArgs: [alarmId],
          limit: 1,
        );
        if (liveRow.isNotEmpty) {
          final ts = (liveRow.single['updated_at'] as num?)?.toInt() ?? 0;
          if (mine == null || ts > mine) mine = ts;
        }
        final liveTomb = await txn.query(
          'sync_cursor',
          columns: ['value'],
          where: 'name = ?',
          whereArgs: ['${LocalDb._kAlarmDeletedPrefix}$alarmId'],
          limit: 1,
        );
        if (liveTomb.isNotEmpty) {
          final ts = int.tryParse('${liveTomb.single['value']}') ?? 0;
          if (mine == null || ts > mine) mine = ts;
        }
      }
      if (mine != null) {
        final stamp = edited.$2;
        final theirs = stamp == null ? null : (row[stamp] as num?)?.toInt();
        if (theirs == null || theirs <= mine) return false;
        // The backup's day is newer, and a day's fields are a SET:
        // patching it row by row would keep a field the backup's
        // version had already removed.
        if (t == 'journal_metric' && replacedSets.add(key)) {
          await queue(
            (batch) =>
                batch.delete(t, where: 'date = ?', whereArgs: [row['date']]),
          );
        }
      }
    }
    if (t == 'activity_suggestions') {
      final local = await txn.query(
        t,
        where: 'id = ?',
        whereArgs: [row['id']],
        limit: 1,
      );
      if (local.isNotEmpty &&
          (local.single['status'] != 'pending' ||
              (row['status'] == 'pending' &&
                  (local.single['updated_at'] as int) >=
                      (row['updated_at'] as int)))) {
        return false;
      }
    }
    if (t == 'activity_review_meta') {
      final local = await txn.query(t, limit: 1);
      if (local.isNotEmpty) {
        final old = local.single;
        final a = old['activated_at'] as int, b = row['activated_at'] as int;
        row['activated_at'] = a < b ? a : b;
        row['revision'] =
            (old['revision'] as int) + (row['revision'] as int) + 1;
      }
    }
    return true;
  }

  return (
    keepsLocal: keepsLocal,
    reconcile:
        edited != null ||
        t == 'sleep_nap' ||
        t == 'activity_suggestions' ||
        t == 'activity_review_meta',
    accept: accept,
  );
}

Future<void> _ldbFinishRestore(
  Database db,
  Map<String, int> counts,
  Future<void> Function(List<Map<String, Object?>> days) markDays,
) async {
  if (counts.values.any((count) => count > 0)) {
    await ActivityStore.suppressImportedAlerts(db);
  }
  if ((counts['workout_suggestions'] ?? 0) > 0) {
    await db.update('activity_review_meta', {'legacy_migrated': 0});
    await ActivityStore(db).migrateLegacy();
  }
  if ((counts['sleep_nap'] ?? 0) > 0 ||
      (counts['activity_suggestions'] ?? 0) > 0) {
    // Imported day bundles may be older than a decision we kept locally.
    // Recompose accepted naps after the merge, in bounded transactions.
    String cursor = '';
    while (true) {
      final days = await db.rawQuery(
        '''SELECT DISTINCT day_id FROM sleep_nap
          WHERE day_id > ? ORDER BY day_id LIMIT 100''',
        [cursor],
      );
      if (days.isEmpty) break;
      await markDays(days);
      cursor = days.last['day_id'] as String;
    }
  }
}
