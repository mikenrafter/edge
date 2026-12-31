part of 'db.dart';

Future<void> _ldbPutVendorSleepEpochs(
  Transaction txn, {
  required List<VendorEpoch> sorted,
  required List<(int, int)> spans,
  required int now,
  required String deviceId,
  required String source,
  required bool wholeNights,
}) async {
  // `+start_ts` keeps these on idx_vendor_sleep_epoch_end (bounded by
  // the span) instead of the PK, whose start_ts range is open below.
  final deletes = txn.batch();
  for (final (lo, hi) in spans) {
    // A re-reported whole night that starts later would otherwise keep
    // the old report's leading epochs, chained in by onset.
    if (wholeNights) {
      deletes.rawDelete(
          'DELETE FROM vendor_sleep_epoch WHERE device_id = ? AND '
          'night_onset_ts IN (SELECT night_onset_ts FROM '
          'vendor_sleep_epoch WHERE device_id = ? AND +start_ts < ? '
          'AND end_ts > ?)',
          [deviceId, deviceId, hi, lo]);
    }
    deletes.delete('vendor_sleep_epoch',
        where: 'device_id = ? AND +start_ts < ? AND end_ts > ?',
        whereArgs: [deviceId, hi, lo]);
  }
  await deletes.commit(noResult: true);
  int? onset;
  var prevEnd = 0;
  var inserts = txn.batch();
  for (final e in sorted) {
    if (onset == null || e.startSec - prevEnd > LocalDb._kVendorNightChainSec) {
      // The chain lookup must see the epochs queued so far.
      await inserts.commit(noResult: true);
      inserts = txn.batch();
      final prior = await txn.rawQuery(
        'SELECT night_onset_ts FROM vendor_sleep_epoch '
        'WHERE device_id = ? AND end_ts >= ? AND +start_ts < ? '
        'ORDER BY end_ts DESC LIMIT 1',
        [deviceId, e.startSec - LocalDb._kVendorNightChainSec, e.startSec],
      );
      onset = prior.isEmpty
          ? e.startSec
          : (prior.first['night_onset_ts'] as num).toInt();
    }
    inserts.insert('vendor_sleep_epoch', {
      'device_id': deviceId,
      'night_onset_ts': onset,
      'start_ts': e.startSec,
      'end_ts': e.endSec,
      'stage': e.stage,
      'source': source,
      'decoded_at': now,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
    prevEnd = e.endSec;
  }
  await inserts.commit(noResult: true);
}

Future<void> _ldbPutImportedMeasurements(
  Transaction txn,
  List<Map<String, Object?>> rows,
) async {
  final batch = txn.batch();
  for (final r in rows) {
    batch.insert(
      'imported_measurement',
      r,
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }
  await batch.commit(noResult: true);
}

Future<int> _ldbDeleteImportedMeasurementsMissing(
  Transaction txn,
  int startSec,
  int endSec,
  Set<String> kinds,
  Set<String> present,
) async {
  final rows = await txn.query(
    'imported_measurement',
    columns: ['uuid'],
    where: 'ts >= ? AND ts <= ? '
        'AND kind IN (${List.filled(kinds.length, '?').join(',')})',
    whereArgs: [startSec, endSec, ...kinds],
  );
  final gone = [
    for (final r in rows)
      if (!present.contains(r['uuid'])) r['uuid'] as String,
  ];
  for (final u in gone) {
    await txn.delete('imported_measurement',
        where: 'uuid = ?', whereArgs: [u]);
  }
  return gone.length;
}

Future<void> _ldbPutImportedWorkouts(
  Transaction txn,
  List<Map<String, Object?>> rows,
  Map<String, Set<String>> unread,
) async {
  final batch = txn.batch();
  for (final r in rows) {
    final keep = unread['${r['uuid']}'] ?? const {};
    final old = keep.isEmpty
        ? null
        : (await txn.query('imported_workout',
                where: 'uuid = ?', whereArgs: [r['uuid']]))
            .firstOrNull;
    batch.insert(
      'imported_workout',
      {...r, for (final c in keep) c: old?[c]},
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }
  await batch.commit(noResult: true);
}

Future<void> _ldbDeleteImportedWorkout(Transaction txn, String uuid) async {
  await txn.delete('imported_workout',
      where: 'uuid = ?', whereArgs: [uuid]);
  await txn.delete('workout_route',
      where: 'session_id = ?', whereArgs: [uuid]);
}

Future<void> _ldbSupersedeImportedWorkout(
  Transaction txn,
  String uuid,
  String sessionId,
) async {
  await txn.rawUpdate(
      'UPDATE sessions SET '
      'entered_distance_m = COALESCE(entered_distance_m, '
      '(SELECT distance_m FROM imported_workout WHERE uuid = ?)), '
      'steps = COALESCE(steps, '
      '(SELECT steps FROM imported_workout WHERE uuid = ?)) '
      'WHERE id = ?',
      [uuid, uuid, sessionId]);
  // A session that already has its own route keeps it whole: moving only
  // the non-colliding points would splice two routes into one.
  await txn.rawUpdate(
      'UPDATE workout_route SET session_id = ? WHERE session_id = ? '
      'AND NOT EXISTS (SELECT 1 FROM workout_route WHERE session_id = ?)',
      [sessionId, uuid, sessionId]);
  await txn.delete('workout_route',
      where: 'session_id = ?', whereArgs: [uuid]);
  await txn.delete('imported_workout',
      where: 'uuid = ?', whereArgs: [uuid]);
}

Future<void> _ldbDeleteImportedWorkoutsFrom(
  Transaction txn,
  Set<String> sources,
  String marks,
) async {
  await txn.delete(
    'workout_route',
    where: 'session_id IN (SELECT uuid FROM imported_workout '
        'WHERE source IN ($marks))',
    whereArgs: [...sources],
  );
  await txn.delete(
    'imported_workout',
    where: 'source IN ($marks)',
    whereArgs: [...sources],
  );
}

Future<int> _ldbDeleteImportedWorkoutsMissing(
  Transaction txn,
  int startSec,
  int endSec,
  Set<String> present,
) async {
  final rows = await txn.query(
    'imported_workout',
    columns: ['uuid'],
    where: 'start_ts >= ? AND start_ts <= ?',
    whereArgs: [startSec, endSec],
  );
  final gone = [
    for (final r in rows)
      if (!present.contains(r['uuid'])) r['uuid'] as String,
  ];
  for (final u in gone) {
    await txn.delete('imported_workout',
        where: 'uuid = ?', whereArgs: [u]);
    await txn.delete('workout_route',
        where: 'session_id = ?', whereArgs: [u]);
  }
  return gone.length;
}

Future<void> _ldbAppendExternalHr(
  Transaction txn,
  List<Map<String, Object?>> rows,
) async {
  final batch = txn.batch();
  for (final r in rows) {
    batch.insert(
      'external_hr',
      r,
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }
  await batch.commit(noResult: true);
}
