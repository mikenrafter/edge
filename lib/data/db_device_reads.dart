part of 'db.dart';

Future<List<Map<String, Object?>>> _ldbStepCalibrationDays(
  DatabaseExecutor db,
  String deviceFamily,
  int wearing,
  int limit,
) async {
  return db.query(
    'step_calibration_day',
    where: 'device_family = ? AND wearing = ?',
    whereArgs: [deviceFamily, wearing],
    orderBy: 'day DESC',
    limit: limit,
  );
}

Future<StepCalibrationProfile?> _ldbStepCalibrationProfile(
  DatabaseExecutor db,
  String deviceFamily,
  int wearing,
) async {
  final r = await db.query(
    'step_calibration',
    where: 'device_family = ? AND wearing = ?',
    whereArgs: [deviceFamily, wearing],
    limit: 1,
  );
  if (r.isEmpty) return null;
  final row = r.first;
  final version = (row['version'] as num?)?.toInt() ?? 0;
  if (version != kStepCalibrationVersion) return null;
  return StepCalibrationProfile(
    deviceFamily: deviceFamily,
    wearing: wearing,
    factor: (row['factor'] as num?)?.toDouble() ?? 1.0,
    nDays: (row['n_days'] as num?)?.toInt() ?? 0,
    version: version,
  );
}

Future<List<StepCalibrationRun>> _ldbLiveStepCalibrationRuns(DatabaseExecutor db) async {
  // Only runs the CURRENT counter scored. The open-time clear removes the
  // rest, but a restore can merge untagged rows in after that ran, and a
  // refit in between must not read them. See [kLiveStepCounterVersion].
  final rows = await db.query(
    'live_step_calibration_run',
    where: 'counter_version = ?',
    whereArgs: [kLiveStepCounterVersion],
    orderBy: 'run_ts DESC',
  );
  final out = <StepCalibrationRun>[];
  for (final r in rows) {
    final category = StepCategory.parse(r['category']);
    // A row whose category or reference this build does not know is SKIPPED,
    // not guessed: attaching a run to the wrong family would corrupt that
    // family's fit with another one's evidence.
    if (category == null) continue;
    final reference = switch (r['reference']) {
      'wearerCount' => StepReference.wearerCount,
      'phonePedometer' => StepReference.phonePedometer,
      _ => null,
    };
    if (reference == null) continue;
    out.add(StepCalibrationRun(
      category: category,
      reference: reference,
      expectedSteps: (r['expected_steps'] as num?)?.toInt() ?? 0,
      rawSteps: (r['raw_steps'] as num?)?.toInt() ?? 0,
      cadenceSpm: (r['cadence_spm'] as num?)?.toDouble() ?? 0,
      // NULL PASSES THROUGH AS NULL. These two columns are nullable precisely
      // so a routine whose caller never measured them stores an ABSENCE — and
      // a `?? 0` here would turn that absence back into a real still reading at
      // the bottom of the scale, which is the fabrication the nullable column
      // exists to prevent. `cadence_spm` above keeps its `?? 0` because it is
      // NOT NULL and 0 there means "no cadence measurable", not a measurement.
      peakToPeakG: (r['p2p_g'] as num?)?.toDouble(),
      confidence: (r['confidence'] as num?)?.toDouble(),
    ));
  }
  return out;
}

Future<LiveStepGainProfile?> _ldbLiveStepGainProfile(
  DatabaseExecutor db,
  StepCategory category,
) async {
  final rows = await db.query(
    'live_step_calibration',
    where: 'category = ?',
    whereArgs: [category.key],
    limit: 1,
  );
  if (rows.isEmpty) return null;
  final row = rows.first;
  if ((row['version'] as num?)?.toInt() != kLiveStepGainVersion) return null;
  final gain = (row['gain'] as num?)?.toDouble();
  // The row's own clamp is re-checked here: a hand-edited or restored row must
  // not be able to present a gain the fit would never have produced.
  if (gain == null || !gain.isFinite) return null;
  if (gain < gainFloor(category) || gain > gainCeiling(category)) return null;
  return LiveStepGainProfile(
    version: kLiveStepGainVersion,
    category: category,
    gain: gain,
    nRuns: (row['n_runs'] as num?)?.toInt() ?? 0,
    updatedAt: DateTime.fromMillisecondsSinceEpoch(
      ((row['updated_ts'] as num?)?.toInt() ?? 0) * 1000,
    ),
  );
}

Future<List<Map<String, Object?>>> _ldbListEcgReadings(DatabaseExecutor db, {
  required int limit,
  required int? fromTs,
  required int? toTs,
}) async {
  final where = [if (fromTs != null) 'start_ts >= ?', if (toTs != null) 'start_ts < ?'];
  return db.query('ecg_reading',
      where: where.isEmpty ? null : where.join(' AND '),
      whereArgs: [?fromTs, ?toTs],
      orderBy: 'start_ts DESC',
      limit: limit);
}

Future<Map<String, Object?>?> _ldbEcgReading(DatabaseExecutor db, String id) async {
  final r = await db.query('ecg_reading', where: 'id = ?', whereArgs: [id]);
  return r.isEmpty ? null : r.first;
}

Future<List<Map<String, Object?>>> _ldbEcgReadingPackets(
  DatabaseExecutor db,
  String id,
) async {
  return db.query(
    'ecg_reading_packet',
    where: 'reading_id = ?',
    whereArgs: [id],
    orderBy: 'ordinal ASC',
  );
}

Future<int> _ldbEcgRawPacketCount(DatabaseExecutor db) async {
  final r = await db.rawQuery('SELECT COUNT(*) AS n FROM ecg_raw_packet');
  return (r.first['n'] as num?)?.toInt() ?? 0;
}

Future<Map<String, Object?>?> _ldbDeviceRow(DatabaseExecutor db, String id) async {
  final r = await db.query('device', where: 'id = ?', whereArgs: [id]);
  return r.isEmpty ? null : r.first;
}

Future<List<Map<String, Object?>>> _ldbDeviceRows(DatabaseExecutor db) async {
  return db.query('device', orderBy: 'last_seen DESC');
}
