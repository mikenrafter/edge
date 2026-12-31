part of 'db.dart';

Future<bool> _ldbHasLiveCoverageWindow(
  DatabaseExecutor db,
  int startTs,
  int endTs,
  String source,
) async {
  final r = await db.rawQuery(
    'SELECT 1 FROM live_coverage WHERE start_ts <= ? AND end_ts >= ? '
    'AND source = ? AND device_id = ? LIMIT 1',
    [startTs, endTs, source, LocalDb.kPrimaryDeviceId],
  );
  return r.isNotEmpty;
}

Future<int> _ldbPhoneStepsForDay(DatabaseExecutor db, String day) async {
  final r = await db.rawQuery(
    'SELECT COALESCE(SUM(steps),0) s FROM live_coverage '
    'WHERE day = ? AND source = ?',
    [day, LocalDb.kStepSourcePhone],
  );
  return (r.first['s'] as num?)?.toInt() ?? 0;
}

Future<List<({int startTs, int endTs, int steps})>> _ldbPhoneCoverageForDay(
  DatabaseExecutor db,
  String day,
) async {
  final rows = await db.query(
    'live_coverage',
    columns: ['start_ts', 'end_ts', 'steps'],
    where: 'day = ? AND source = ?',
    whereArgs: [day, LocalDb.kStepSourcePhone],
  );
  return [
    for (final r in rows)
      (
        startTs: (r['start_ts'] as num).toInt(),
        endTs: (r['end_ts'] as num).toInt(),
        steps: (r['steps'] as num).toInt(),
      ),
  ];
}

Future<ResolvedDaySteps> _ldbResolvedStepsForDay(
  DatabaseExecutor db,
  String day,
) async {
  final rows = await db.query(
    'live_coverage',
    columns: ['start_ts', 'end_ts', 'steps', 'source', 'device_id'],
    where: 'day = ?',
    whereArgs: [day],
  );
  return resolveDaySteps([
    for (final r in rows)
      CoverageSpan(
        startTs: (r['start_ts'] as num).toInt(),
        endTs: (r['end_ts'] as num).toInt(),
        steps: (r['steps'] as num).toInt(),
        // Anything not explicitly 'phone' is band — pre-v27 rows default to
        // it, and relabelling them would suppress a real band count.
        fromBand: r['source'] != LocalDb.kStepSourcePhone,
        // WHICH sensor, so two equal-ranked spans from two different straps
        // compete instead of both being credited in full (see
        // [_ensureLiveCoverageDeviceId]). Pre-v49 rows take the column
        // default — the primary band — so a single-device install resolves
        // exactly as it did before the column existed.
        deviceId: (r['device_id'] as String?) ?? LocalDb.kPrimaryDeviceId,
      ),
  ]);
}

Future<List<Map<String, Object?>>> _ldbCoverageWindowsOverlapping(
  DatabaseExecutor db,
  int loSec,
  int hiSec,
  String source,
) async {
  return db.query(
    'live_coverage',
    where: 'end_ts >= ? AND start_ts < ? AND source = ?',
    whereArgs: [loSec, hiSec, source],
  );
}

Future<List<String>> _ldbSignalPriority(
  DatabaseExecutor db,
  InputSignal signal,
) async {
  final rows = await db.query(
    'signal_priority',
    columns: ['device_id'],
    where: 'signal = ?',
    whereArgs: [signal.name],
    orderBy: 'rank ASC, device_id ASC',
  );
  return [for (final r in rows) r['device_id'] as String];
}

Future<Set<String>> _ldbUserSetSignals(DatabaseExecutor db) async {
  final rows = await db.query(
    'signal_priority',
    columns: ['signal'],
    where: 'user_set = 1',
    distinct: true,
  );
  return {for (final r in rows) r['signal'] as String};
}

Future<Map<String, List<String>>> _ldbSignalPriorities(
  DatabaseExecutor db,
) async {
  final rows = await db.query('signal_priority', orderBy: 'signal ASC, rank ASC, device_id ASC');
  final out = <String, List<String>>{};
  for (final r in rows) {
    (out[r['signal'] as String] ??= []).add(r['device_id'] as String);
  }
  return out;
}

Future<List<CoverageInterval>> _ldbCoverageIntervals(
  DatabaseExecutor db,
  InputSignal signal,
  int from,
  int to,
) async {
  final rows = await db.query(
    'device_coverage',
    where: 'signal = ? AND end_ts > ? AND start_ts < ?',
    whereArgs: [signal.name, from, to], // rides idx_coverage_window
  );
  return [
    for (final r in rows)
      (
        deviceId: r['device_id'] as String,
        start: (r['start_ts'] as num).toInt(),
        end: (r['end_ts'] as num).toInt(),
      ),
  ];
}

Future<Map<String, List<String>>> _ldbCoverageDevicesByDay(
  DatabaseExecutor db, {
  required List<String> signals,
  required int fromSec,
  required int toSec,
}) async {
  final marks = List.filled(signals.length, '?').join(',');
  final rows = await db.rawQuery(
    'SELECT DISTINCT device_id, start_ts, end_ts FROM device_coverage '
    'WHERE signal IN ($marks) AND end_ts > ? AND start_ts < ?',
    [...signals, fromSec, toSec],
  );
  // Interval -> LOCAL day labels. A night's span crosses midnight, so one
  // row lands on two days; `dayLabelOf` is the only helper that gets the 23 h
  // and 25 h days right, and walking with `DateTime(y, m, d + 1)` walks the
  // calendar rather than adding 86400 s.
  final out = <String, Set<String>>{};
  for (final r in rows) {
    final id = r['device_id'] as String? ?? LocalDb.kPrimaryDeviceId;
    final a = ((r['start_ts'] as num).toInt()).clamp(fromSec, toSec);
    // `end_ts` is EXCLUSIVE (see the table's doc), so the last second this
    // row actually covers is one before it. Converted BEFORE the clamp: an
    // interval ending exactly at local midnight otherwise walks into the
    // next day and hands it a contributor it had no coverage in.
    final b = ((r['end_ts'] as num).toInt() - 1).clamp(fromSec, toSec);
    var d = DateTime.fromMillisecondsSinceEpoch(a * 1000);
    final last = DateTime.fromMillisecondsSinceEpoch(b * 1000);
    // Bounded by the clamp above: at most one iteration per day in the
    // window, whatever the row claims.
    while (!d.isAfter(last)) {
      (out[dayLabelOf(d)] ??= <String>{}).add(id);
      d = DateTime(d.year, d.month, d.day + 1);
    }
  }
  return {for (final e in out.entries) e.key: e.value.toList()..sort()};
}
