part of 'db.dart';

Future<void> _ldbExtendCoverageVia(
  DatabaseExecutor txn, {
  required String deviceId,
  required List<Sample?> samples,
  required List<int> sampleSecs,
  required Set<int> rrOnly,
  required List<NeutralSample>? neutrals,
  required Map<String, int>? toleranceSec,
  required String? deviceFamily,
}) async {
  assert(samples.length == sampleSecs.length,
      'sampleSecs must be parallel to samples');
  final seen = <String, List<int>>{};
  void observe(String signal, int sec) =>
      (seen[signal] ??= <int>[]).add(sec);
  for (var i = 0; i < samples.length; i++) {
    final s = samples[i];
    if (s == null) continue;
    final sec = sampleSecs[i];
    // A record with no usable timestamp describes no second, so it can
    // found no interval. `_queueDecodedOneHz` refuses the same rows.
    if (sec <= 0) continue;
    // Gen4 R10-lite banks only its beats, no decoded_onehz row, so it may
    // claim rrIntervals and nothing else.
    if (rrOnly.contains(i)) {
      if (s.rrIntervalsMs.isNotEmpty) observe('rrIntervals', sec);
      continue;
    }
    if (s.hr > 0) observe('hr1Hz', sec);
    if (s.ax != null && s.ay != null && s.az != null) {
      observe('accel1Hz', sec);
    }
    if (s.spo2RedRaw != null || s.spo2IrRaw != null) {
      observe('ppgRedIr', sec);
    }
    if (s.skinTempCand != null) observe('skinTempRaw', sec);
    if (s.rrIntervalsMs.isNotEmpty) observe('rrIntervals', sec);
  }
  // A wearable storing HR a minute or more apart covers `hrSparse`, never
  // `hr1Hz`: its rows must not be spliced into a 1 Hz substrate. Its spans
  // tolerate two of its own gaps, or every reading would be its own row.
  final sparseSec =
      kAdapterSignals[deviceFamily]?[InputSignal.hrSparse]?.inSeconds ?? 0;
  final hrSignal = sparseSec > 1 ? 'hrSparse' : 'hr1Hz';
  if (sparseSec > 1) {
    toleranceSec = {'hrSparse': 2 * sparseSec, ...?toleranceSec};
  }
  if (neutrals != null) {
    for (final n in neutrals) {
      if (n.tsEpoch <= 0) continue;
      if (n.hr != null) observe(hrSignal, n.tsEpoch);
      if (n.rrMs.isNotEmpty) observe('rrIntervals', n.tsEpoch);
    }
  }
  if (seen.isEmpty) return;

  const kBucket = 60; // seconds — the resolver's grid, same as the backfill
  for (final e in seen.entries) {
    final signal = e.key;
    final tolerance = toleranceSec?[signal] ?? (2 * kBucket);
    // ONE TOLERANCE, TWO JOBS: it splits this batch's seconds into spans AND
    // decides whether the first span extends the stored open interval. The
    // same number for both is what makes the result independent of where the
    // batch boundaries happened to fall — the run of seconds a device was
    // emitting is the same fact whether it arrived in one commit or five.
    final secs = e.value..sort();
    final spans = <(int, int)>[]; // [start, end) — end exclusive
    var spanStart = secs.first;
    var prev = secs.first;
    for (final sec in secs.skip(1)) {
      if (sec - prev > tolerance) {
        spans.add((spanStart, prev + 1));
        spanStart = sec;
      }
      prev = sec;
    }
    spans.add((spanStart, prev + 1));

    for (var i = 0; i < spans.length; i++) {
      final (firstSec, lastSec) = spans[i];
      // THE INTERVAL THIS SPAN CAN EXTEND, not just the newest one. A live
      // commit opens an interval at "now"; if only the newest-start row were
      // a candidate, every older history-drain chunk would fail the extend
      // test against it and insert a fresh row, one per signal per chunk,
      // forever (nothing prunes this table). Looking up the row that starts
      // at or before this span and ends within tolerance of it lets chunk
      // N+1 extend chunk N.
      final open = await txn.query(
        'device_coverage',
        columns: ['start_ts', 'end_ts'],
        where: 'device_id = ? AND signal = ? AND start_ts <= ? '
            'AND end_ts >= ?',
        whereArgs: [deviceId, signal, firstSec, firstSec - tolerance],
        orderBy: 'start_ts DESC',
        limit: 1,
      );
      final startTs =
          open.isEmpty ? null : (open.single['start_ts'] as num).toInt();
      final endTs =
          open.isEmpty ? null : (open.single['end_ts'] as num).toInt();
      // EXTEND ONLY A SPAN THAT STARTS AT OR AFTER THE OPEN INTERVAL and is
      // within tolerance of its end. `firstSec - endTs <= tolerance` on its
      // own is also true when the whole span PREDATES the interval (the
      // difference is negative), and the `lastSec > endTs` body then wrote
      // nothing at all. That is the normal WHOOP path: a live commit opens an
      // interval at "now", the historical drain then commits records from
      // hours earlier, and those hours got no coverage row — after which
      // `resolveOwnership` reports no owner for them and the substrate load
      // can drop the matching rows. Same-device intervals may overlap (see
      // `_createDeviceCoverage`) and every reader unions them, so the safe
      // repair is a separate interval.
      if (startTs != null &&
          endTs != null &&
          firstSec >= startTs &&
          firstSec - endTs <= tolerance) {
        if (lastSec > endTs) {
          await txn.update(
            'device_coverage',
            {'end_ts': lastSec},
            where: 'device_id = ? AND signal = ? AND start_ts = ?',
            whereArgs: [deviceId, signal, startTs],
          );
        }
      } else {
        await txn.insert(
          'device_coverage',
          {
            'device_id': deviceId,
            'signal': signal,
            'start_ts': firstSec,
            'end_ts': lastSec,
          },
          conflictAlgorithm: ConflictAlgorithm.ignore,
        );
      }
    }
  }
}

Future<void> _ldbAddLiveCoverage(
  DatabaseExecutor db, {
  required LiveCoverageWindow w,
  required int steps,
  required String day,
  required String source,
  required String deviceId,
}) async {
  await db.insert('live_coverage', {
    'start_ts': w.startTs,
    'end_ts': w.endTs,
    'steps': steps,
    'day': day,
    'source': source,
    'device_id': deviceId,
  });
}

Future<void> _ldbReplacePhoneCoverageForDay(
  Transaction txn,
  String day,
  List<({int startTs, int endTs, int steps})> windows,
) async {
  await txn.delete(
    'live_coverage',
    where: 'day = ? AND source = ?',
    whereArgs: [day, LocalDb.kStepSourcePhone],
  );
  for (final w in windows) {
    if (w.steps < 0 || w.endTs <= w.startTs) continue;
    await txn.insert('live_coverage', {
      'start_ts': w.startTs,
      'end_ts': w.endTs,
      'steps': w.steps,
      'day': day,
      'source': LocalDb.kStepSourcePhone,
    });
  }
}

Future<int> _ldbClearPhoneCoverage(DatabaseExecutor db) async {
  return db.delete(
    'live_coverage',
    where: 'source = ?',
    whereArgs: [LocalDb.kStepSourcePhone],
  );
}

Future<void> _ldbSetSignalPriority(
  Transaction txn,
  String name,
  List<String> order,
) async {
  await txn.delete('signal_priority', where: 'signal = ?', whereArgs: [name]);
  for (var i = 0; i < order.length; i++) {
    await txn.insert('signal_priority', {
      'signal': name,
      'device_id': order[i],
      'rank': i,
      'user_set': 1,
    });
  }
}

Future<void> _ldbClearSignalPriority(
  DatabaseExecutor db,
  InputSignal signal,
) async {
  await db.delete(
    'signal_priority',
    where: 'signal = ? AND user_set = 1',
    whereArgs: [signal.name],
  );
}
