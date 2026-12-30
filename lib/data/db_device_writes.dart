part of 'db.dart';

Future<void> _ldbPutStepCalibrationDay(DatabaseExecutor db, {
  required String day,
  required String deviceFamily,
  required int wearing,
  required int? referenceSteps,
  required int? counterTicks,
}) async {
  await db.insert(
    'step_calibration_day',
    {
      'day': day,
      'device_family': deviceFamily,
      'wearing': wearing,
      'reference_steps': referenceSteps,
      'counter_ticks': counterTicks,
    },
    conflictAlgorithm: ConflictAlgorithm.replace,
  );
}

Future<int> _ldbSetDeviceWearing(DatabaseExecutor db, int wearing, String id) async {
  return db.rawUpdate(
    'UPDATE device SET wearing = ?, wearing_set_ts = '
    'CASE WHEN wearing = ? THEN wearing_set_ts ELSE ? END '
    'WHERE id = ?',
    [
      wearing,
      wearing,
      DateTime.now().millisecondsSinceEpoch ~/ 1000,
      id,
    ],
  );
}

Future<int> _ldbAdoptDeviceWearing(
  DatabaseExecutor db,
  int wearing,
  int setTs,
  String id,
) async {
  return db.rawUpdate(LocalDb._adoptWearingSql, [wearing, setTs, id]);
}

Future<void> _ldbPutStepCalibrationProfile(
  DatabaseExecutor db,
  StepCalibrationProfile p,
) async {
  await db.insert(
    'step_calibration',
    {
      'device_family': p.deviceFamily,
      'wearing': p.wearing,
      'factor': p.factor,
      'n_days': p.nDays,
      'version': p.version,
      'updated_ts': DateTime.now().millisecondsSinceEpoch ~/ 1000,
    },
    conflictAlgorithm: ConflictAlgorithm.replace,
  );
}

Future<void> _ldbPutLiveStepCalibrationRun(
  DatabaseExecutor db,
  StepCalibrationRun r,
  int runTs,
) async {
  await db.insert(
    'live_step_calibration_run',
    {
      'category': r.category.key,
      'run_ts': runTs,
      'reference': switch (r.reference) {
        StepReference.wearerCount => 'wearerCount',
        StepReference.phonePedometer => 'phonePedometer',
      },
      'expected_steps': r.expectedSteps,
      'raw_steps': r.rawSteps,
      'cadence_spm': r.cadenceSpm,
      'p2p_g': r.peakToPeakG,
      'confidence': r.confidence,
      'counter_version': kLiveStepCounterVersion,
    },
    conflictAlgorithm: ConflictAlgorithm.replace,
  );
}

Future<void> _ldbPutLiveStepGainProfile(DatabaseExecutor db, LiveStepGainProfile p) async {
  await db.insert(
    'live_step_calibration',
    {
      'category': p.category.key,
      'gain': p.gain,
      'n_runs': p.nRuns,
      'version': p.version,
      'updated_ts': DateTime.now().millisecondsSinceEpoch ~/ 1000,
    },
    conflictAlgorithm: ConflictAlgorithm.replace,
  );
}

Future<void> _ldbInsertEcgReading(
  Transaction txn,
  Map<String, Object?> reading,
  List<Map<String, Object?>> packets,
) async {
  await txn.insert(
    'ecg_reading',
    reading,
    conflictAlgorithm: ConflictAlgorithm.fail,
  );
  final batch = txn.batch();
  for (var i = 0; i < packets.length; i++) {
    batch.insert(
      'ecg_reading_packet',
      {...packets[i], 'reading_id': reading['id'], 'ordinal': i},
      conflictAlgorithm: ConflictAlgorithm.fail,
    );
  }
  await batch.commit(noResult: true);
}

Future<void> _ldbDeleteEcgReading(Transaction txn, String id) async {
  await txn.delete(
    'ecg_reading_packet',
    where: 'reading_id = ?',
    whereArgs: [id],
  );
  await txn.update(
    'ecg_raw_packet',
    {'reading_id': null},
    where: 'reading_id = ?',
    whereArgs: [id],
  );
  await txn.delete('ecg_reading', where: 'id = ?', whereArgs: [id]);
}

Future<int> _ldbMarkDeviceSynced(DatabaseExecutor db, String id) async {
  return db.rawUpdate('UPDATE device SET last_seen = ? WHERE id = ?',
      [DateTime.now().millisecondsSinceEpoch ~/ 1000, id]);
}

Future<int> _ldbSetDeviceBattery(DatabaseExecutor db, String id, int pct) async {
  return db.rawUpdate(
      'UPDATE device SET battery_pct = ?, battery_ts = ? WHERE id = ?',
      [pct, DateTime.now().millisecondsSinceEpoch ~/ 1000, id]);
}

Future<void> _ldbUpsertDevice(DatabaseExecutor db, {
  required String id,
  required String? adapterId,
  required String? remoteId,
  required String? label,
  required String? tier,
  required bool clearAdapterId,
}) async {
  final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
  await db.insert('device', {
    'id': id,
    'adapter_id': adapterId,
    'remote_id': remoteId,
    'label': label,
    'tier': tier,
    'first_seen': now,
    'last_seen': now,
    // NAMED, not left to the column DEFAULT. `id == ''` IS the primary band
    // permanently, and the v51 rung stamps that row `'primary'` on every
    // UPGRADED database — so taking the `'paired'` default here would give a
    // FRESH install a different role for the same row than an upgraded one,
    // and the first reader of this column would be wrong on exactly the
    // installs that never migrated. Insert-only (the conflict algorithm is
    // IGNORE), so it can never demote a row that already exists.
    'role': id == LocalDb.kPrimaryDeviceId ? 'primary' : 'paired',
  }, conflictAlgorithm: ConflictAlgorithm.ignore);
  // ONE flag decides both the placeholder and its argument. It is a local
  // and not the expression twice because the two must never disagree: a
  // statement whose `?` count differs from the argument list binds every
  // value one column to the left, which SQLite accepts silently.
  final blankAdapter = adapterId == null && clearAdapterId;
  await db.rawUpdate(
    'UPDATE device SET '
    '${blankAdapter ? 'adapter_id = NULL, ' : 'adapter_id = COALESCE(?, adapter_id), '}'
    'remote_id = COALESCE(?, remote_id), label = COALESCE(?, label), '
    'tier = COALESCE(?, tier), '
    // A re-pair or relabel of a paired sensor is not a sync: only
    // markDeviceSynced moves its last_seen, so "recent data" stays honest.
    'last_seen = CASE WHEN id = \'${LocalDb.kPrimaryDeviceId}\' THEN ? ELSE last_seen END '
    'WHERE id = ?',
    [
      if (!blankAdapter) adapterId,
      remoteId,
      label,
      tier,
      now,
      id,
    ],
  );
}

Future<void> _ldbDeleteDevice(Transaction txn, String id) async {
  await txn.delete('device', where: 'id = ?', whereArgs: [id]);
  if (id != LocalDb.kPrimaryDeviceId) {
    await txn.delete(
      'signal_priority',
      where: 'device_id = ?',
      whereArgs: [id],
    );
  }
}
