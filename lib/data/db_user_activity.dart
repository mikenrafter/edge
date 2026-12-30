part of 'db.dart';

// LocalDb opens the database and scopes the transactions. These operations
// run on the supplied handle, including imports inside a caller-owned write.

Future<void> _ldbPutCycleSymptoms(
  DatabaseExecutor db,
  String date,
  List<String> symptoms, {
  String? note,
}) async {
  if (symptoms.isEmpty && (note == null || note.isEmpty)) {
    await db.delete('cycle_symptom', where: 'date = ?', whereArgs: [date]);
    return;
  }
  await db.insert('cycle_symptom', {
    'date': date,
    'symptoms_json': jsonEncode(symptoms),
    'note': note,
    'updated_at': DateTime.now().millisecondsSinceEpoch,
  }, conflictAlgorithm: ConflictAlgorithm.replace);
}

Future<List<String>> _ldbToggleCycleSymptom(
  Transaction txn,
  String date,
  String symptom,
) async {
  final rows = await txn.query(
    'cycle_symptom',
    columns: ['symptoms_json', 'note'],
    where: 'date = ?',
    whereArgs: [date],
    limit: 1,
  );
  final row = rows.isEmpty ? null : rows.first;
  final now = <String>[];
  final raw = row?['symptoms_json'];
  if (raw is String) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) now.addAll(decoded.whereType<String>());
    } catch (_) {
      // A corrupt list is treated as empty rather than blocking the tap.
    }
  }
  final note = row?['note'] as String?;
  now.contains(symptom) ? now.remove(symptom) : now.add(symptom);
  if (now.isEmpty && (note == null || note.isEmpty)) {
    await txn.delete('cycle_symptom', where: 'date = ?', whereArgs: [date]);
  } else {
    await txn.insert('cycle_symptom', {
      'date': date,
      'symptoms_json': jsonEncode(now),
      'note': note,
      'updated_at': DateTime.now().millisecondsSinceEpoch,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }
  return now;
}

Future<List<Map<String, dynamic>>> _ldbCycleSymptoms(DatabaseExecutor db) async {
  return db.query('cycle_symptom', orderBy: 'date DESC');
}

Future<bool> _ldbEditJournalIn(
  Transaction tx,
  String dayId,
  JournalWrite change,
) async {
  final rows = await tx.query(
    'journal',
    columns: ['tags_json', 'note'],
    where: 'date = ?',
    whereArgs: [dayId],
    limit: 1,
  );
  JournalDay? stored;
  if (!change.replace && rows.isNotEmpty) {
    final row = rows.single;
    // Display reads tolerate damaged JSON. An edit must never replace it
    // with an empty list or include the original text in an error report.
    final Object? tags;
    try {
      tags = jsonDecode(row['tags_json'] as String);
    } on FormatException {
      throw const FormatException('Unreadable journal tags');
    }
    if (tags is! List || tags.any((tag) => tag is! String)) {
      throw const FormatException('Unreadable journal tags');
    }
    stored = JournalDay(dayId, tags.cast<String>(), row['note'] as String);
  }
  final next = change.apply(stored);
  if (next == null) return false;
  // Replaying the same sheet should not renew the restore stamp. Compare
  // the bytes we would write, without parsing the damaged row we may replace.
  if (change.replace && rows.isNotEmpty &&
      rows.single['note'] == next.note &&
      rows.single['tags_json'] == jsonEncode(next.tags)) {
    return false;
  }
  await _ldbPutJournal(tx, dayId, jsonEncode(next.tags), next.note);
  return true;
}

Future<void> _ldbPutJournal(
  DatabaseExecutor db,
  String date,
  String tagsJson,
  String note,
) async {
  await db.insert('journal', {
    'date': date,
    'tags_json': tagsJson,
    'note': note,
    'updated_at': DateTime.now().millisecondsSinceEpoch,
  }, conflictAlgorithm: ConflictAlgorithm.replace);
}

Future<List<Map<String, dynamic>>> _ldbJournalRows(DatabaseExecutor db, {
  String? sinceDaysEpoch,
}) async {
  if (sinceDaysEpoch != null) {
    return db.query(
      'journal',
      where: 'date >= ?',
      whereArgs: [sinceDaysEpoch],
      orderBy: 'date DESC',
    );
  }
  return db.query('journal', orderBy: 'date DESC');
}

Future<void> _ldbPutJournalMetrics(
  Transaction txn,
  int now,
  String date,
  Map<String, JournalMetricValue> fields,
) async {
  await txn.delete('journal_metric', where: 'date = ?', whereArgs: [date]);
  for (final e in fields.entries) {
    await txn.insert('journal_metric', {
      'date': date,
      'field': e.key,
      'value': e.value.value,
      'at_min': e.value.atMinuteOfDay,
      'updated_at': now,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }
}

Future<Map<String, JournalMetricValue>> _ldbJournalMetricsForDay(
  DatabaseExecutor db,
  String date,
) async {
  final rows = await db.query(
    'journal_metric',
    where: 'date = ?',
    whereArgs: [date],
  );
  return {
    for (final r in rows)
      r['field'] as String: JournalMetricValue(
        (r['value'] as num).toDouble(),
        atMinuteOfDay: (r['at_min'] as num?)?.toInt(),
      ),
  };
}

Future<Map<String, Map<String, JournalMetricValue>>> _ldbJournalMetricsByDay(
  DatabaseExecutor db, {
  String? sinceDaysEpoch,
}) async {
  final rows = sinceDaysEpoch == null
      ? await db.query('journal_metric', orderBy: 'date ASC')
      : await db.query(
          'journal_metric',
          where: 'date >= ?',
          whereArgs: [sinceDaysEpoch],
          orderBy: 'date ASC',
        );
  final out = <String, Map<String, JournalMetricValue>>{};
  for (final r in rows) {
    (out[r['date'] as String] ??= {})[r['field']
        as String] = JournalMetricValue(
      (r['value'] as num).toDouble(),
      atMinuteOfDay: (r['at_min'] as num?)?.toInt(),
    );
  }
  return out;
}

Future<List<String>> _ldbJournalMetricFields(DatabaseExecutor db) async {
  final rows = await db.rawQuery(
    'SELECT DISTINCT field FROM journal_metric ORDER BY field ASC',
  );
  return [for (final r in rows) r['field'] as String];
}

Future<List<JournalFieldSpec>> _ldbJournalFieldDefs(DatabaseExecutor db) async {
  final rows = await db.query('journal_field_def', orderBy: 'label ASC');
  return [
    for (final r in rows)
      JournalFieldSpec(
        key: r['key'] as String,
        label: r['label'] as String,
        kind: JournalFieldKind.values.firstWhere(
          (k) => k.name == r['kind'],
          // A row written by a newer build with a kind this one has never
          // heard of still renders as a dose rather than crashing the whole
          // journal screen.
          orElse: () => JournalFieldKind.dose,
        ),
        unit: r['unit'] as String,
        max: (r['max_value'] as num).toDouble(),
        step: (r['step'] as num).toDouble(),
        hasTime: ((r['has_time'] as num?)?.toInt() ?? 0) == 1,
        weekdays: (r['weekdays'] as num?)?.toInt() ?? 0,
        custom: true,
      ),
  ];
}

Future<void> _ldbPutJournalFieldDef(
  DatabaseExecutor db,
  JournalFieldSpec spec,
) async {
  final exists = await db.query(
    'journal_field_def',
    where: 'key = ?',
    whereArgs: [spec.key],
    limit: 1,
  );
  if (exists.isNotEmpty) {
    throw StateError('journal field already exists: ${spec.key}');
  }
  await db.insert('journal_field_def', {
    'key': spec.key,
    'label': spec.label,
    'kind': spec.kind.name,
    'unit': spec.unit,
    'max_value': spec.max,
    'step': spec.step,
    'has_time': spec.hasTime ? 1 : 0,
    'weekdays': spec.weekdays,
    'created_at': DateTime.now().millisecondsSinceEpoch,
  });
}

Future<void> _ldbUpdateJournalFieldDef(
  DatabaseExecutor db,
  JournalFieldSpec spec,
) async {
  await db.update(
    'journal_field_def',
    {
      'label': spec.label,
      'kind': spec.kind.name,
      'unit': spec.unit,
      'max_value': spec.max,
      'step': spec.step,
      'has_time': spec.hasTime ? 1 : 0,
      'weekdays': spec.weekdays,
    },
    where: 'key = ?',
    whereArgs: [spec.key],
  );
}

Future<void> _ldbDeleteJournalFieldDef(DatabaseExecutor db, String key) async {
  await db.delete('journal_field_def', where: 'key = ?', whereArgs: [key]);
}

Future<List<Map<String, Object?>>> _ldbPendingActivityReviews(
  Transaction tx,
) => tx.query(
      'activity_review_days', orderBy: 'day_id', limit: 25,
    );

Future<List<Map<String, Object?>>> _ldbActivityReviewResult(
  Transaction tx,
  String day,
) => tx.query(
      'day_result',
      where: 'day_id = ? AND algo_version <= ?',
      whereArgs: [day, kAlgoVersion],
      orderBy: 'algo_version DESC',
      limit: 1,
    );

Future<void> _ldbFinishActivityReviews(
  Transaction tx,
  Map<String, int> revisions,
) async {
  for (final e in revisions.entries) {
    await tx.delete('activity_review_days', where: 'day_id = ? AND revision = ?', whereArgs: [e.key, e.value]);
  }
}

Future<void> _ldbPutNapEdit(Transaction tx, {
  required String dayId,
  required int startTs,
  required int endTs,
  required String source,
}) async {
  // A logged nap is credited whole on top of the main night's TST (nap_min,
  // total asleep, sleep-need credit), so one typed over the end of the
  // night — the doze after the alarm — counts those minutes twice.
  if (source == 'manual' &&
      await ActivityStore.overlapsMainSleep(tx, startTs, endTs)) {
    throw const ActivityReviewException(
      'That overlaps your main sleep, which already counts that time.',
    );
  }
  String? snapshot;
  if (source == 'rejected') {
    // A pre-upgrade nap may still live only in its retained day result.
    // Capture it before replacing that result with the user's rejection.
    final days = await tx.query('day_result',
      where: 'day_id = ? AND algo_version <= ?',
      whereArgs: [dayId, kAlgoVersion], orderBy: 'algo_version DESC', limit: 1);
    if (days.isNotEmpty) {
      // a corrupt stored row must not block rejecting the nap
      Map<String, dynamic>? old;
      try {
        old = Map<String, dynamic>.from(jsonDecode(days.single['payload_json'] as String) as Map);
      } catch (_) {}
      if (old != null) await ActivityStore.preserveLegacyNaps(tx, dayId, old);
    }
    final existing = await tx.query('sleep_nap',
      where: 'day_id = ? AND start_ts = ?', whereArgs: [dayId, startTs]);
    if (existing.isNotEmpty) snapshot = existing.single['payload_json'] as String?;
  }
  await tx.insert('sleep_nap', {
    'day_id': dayId, 'start_ts': startTs, 'end_ts': endTs,
    'source': source, 'created_at': DateTime.now().millisecondsSinceEpoch ~/ 1000,
    'payload_json': snapshot,
  }, conflictAlgorithm: ConflictAlgorithm.replace);
  // Derivation drops any detection under an edit, so a pending one here
  // would never be reconciled again and could only fail to confirm.
  await ActivityStore.supersede(tx, ActivityKind.nap, startTs, endTs);
  await ActivityStore.markDayChanged(tx, dayId);
}

Future<void> _ldbDeleteNapEdit(Transaction tx, String dayId, int startTs) async {
  final rows = await tx.query('sleep_nap',
    where: 'day_id = ? AND start_ts = ?', whereArgs: [dayId, startTs]);
  await ActivityStore.markDayChanged(tx, dayId);
  String? restoreSource, restorePayload;
  if (rows.isNotEmpty && rows.single['source'] == 'rejected') {
    final payload = rows.single['payload_json'];
    if (payload is String) {
      final source = (jsonDecode(payload) as Map)['source'];
      if (source == 'confirmed' || source == 'legacy') restoreSource = source as String;
    } else {
      // A rejection from before activity review has no snapshot, and a
      // detection that old is never offered for review again. Put the
      // window back as a legacy nap so it is not lost for good; with no
      // measured split, asleep and in-bed are the whole window.
      final cutoff = (await tx.query('activity_review_meta')).single['activated_at'] as int;
      if (startTs < cutoff) {
        final min = (((rows.single['end_ts'] as int) - startTs) / 60).round();
        restoreSource = 'legacy';
        restorePayload = jsonEncode({
          'duration_min': min, 'in_bed_min': min,
          'confidence': null, 'source': 'legacy',
        });
      }
    }
  }
  if (restoreSource != null) {
    // Removing a rejection means "Put it back". Keep its original asleep
    // minutes and confidence even after raw recordings have expired.
    // This is now an explicit decision, even for a legacy snapshot: a
    // later main-window correction must not suppress it as old detection.
    restoreSource = 'confirmed';
    final restored = Map<String, dynamic>.from(jsonDecode(
      restorePayload ?? rows.single['payload_json'] as String) as Map);
    restored['source'] = restoreSource;
    // Putting it back is the user's own decision now: an auto-logged nap
    // inside a night is absorbed, a nap they restored is not.
    restored.remove('auto_logged');
    restorePayload = jsonEncode(restored);
    await tx.update('sleep_nap', {
      'source': restoreSource,
      'created_at': DateTime.now().millisecondsSinceEpoch ~/ 1000,
      'payload_json': restorePayload,
    }, where: 'day_id = ? AND start_ts = ?', whereArgs: [dayId, startTs]);
  } else {
    await tx.delete('sleep_nap', where: 'day_id = ? AND start_ts = ?', whereArgs: [dayId, startTs]);
  }
}

Future<int> _ldbDeleteLegacyNapsOverlapping(
  DatabaseExecutor db,
  String dayId,
  int startSec,
  int endSec,
) async {
  return db.delete('sleep_nap',
      where: "day_id = ? AND source = 'legacy' AND start_ts < ? AND end_ts > ?",
      whereArgs: [dayId, endSec, startSec]);
}

Future<List<Map<String, dynamic>>> _ldbNapEdits(
  DatabaseExecutor db,
  String dayId,
) async {
  return db.query(
    'sleep_nap',
    where: 'day_id = ?',
    whereArgs: [dayId],
    orderBy: 'start_ts ASC',
  );
}

Future<Set<String>> _ldbNapEditDays(DatabaseExecutor db) async {
  final rows = await db.query('sleep_nap', columns: ['day_id']);
  return {for (final r in rows) r['day_id'] as String};
}

Future<void> _ldbPutBreathingSession(DatabaseExecutor db, {
  required int startedAt,
  required int endedAt,
  required String pattern,
  required int seconds,
  double? coherence,
  double? confidence,
}) async {
  await db.insert('breathing_session', {
    'started_at': startedAt,
    'ended_at': endedAt,
    'pattern': pattern,
    'seconds': seconds,
    'coherence': coherence,
    'confidence': confidence,
  }, conflictAlgorithm: ConflictAlgorithm.replace);
}

Future<void> _ldbUpdateBreathingWindows(DatabaseExecutor db, {
  required int startedAt,
  double? preRmssd,
  double? postRmssd,
}) async {
  await db.update(
    'breathing_session',
    {'pre_rmssd': preRmssd, 'post_rmssd': postRmssd},
    where: 'started_at = ?',
    whereArgs: [startedAt],
  );
}

Future<List<Map<String, dynamic>>> _ldbBreathingSessions(DatabaseExecutor db, {
  required int limit,
}) async {
  return db.query(
    'breathing_session',
    orderBy: 'started_at DESC',
    limit: limit,
  );
}

Future<void> _ldbPutLabResult(DatabaseExecutor db, {
  required String marker,
  required String takenOn,
  required double value,
  required String unit,
  required String note,
}) async {
  await db.insert('lab_result', {
    'marker': marker,
    'taken_on': takenOn,
    'value': value,
    'unit': unit,
    'note': note,
    'updated_at': DateTime.now().millisecondsSinceEpoch,
  }, conflictAlgorithm: ConflictAlgorithm.replace);
}

Future<void> _ldbDeleteLabResult(
  DatabaseExecutor db,
  String marker,
  String takenOn,
) async {
  await db.delete(
    'lab_result',
    where: 'marker = ? AND taken_on = ?',
    whereArgs: [marker, takenOn],
  );
}

Future<List<Map<String, dynamic>>> _ldbLabResults(DatabaseExecutor db, {
  String? marker,
}) async {
  return db.query(
    'lab_result',
    where: marker == null ? null : 'marker = ?',
    whereArgs: marker == null ? null : [marker],
    orderBy: 'taken_on DESC',
  );
}

Future<List<Map<String, dynamic>>> _ldbLabMarkerDefs(DatabaseExecutor db) async {
  return db.query('lab_marker_def', orderBy: 'label ASC');
}

Future<void> _ldbPutLabMarkerDef(
  DatabaseExecutor db,
  Map<String, dynamic> row,
) async {
  await db.insert('lab_marker_def', {
    ...row,
    'created_at': DateTime.now().millisecondsSinceEpoch,
  }, conflictAlgorithm: ConflictAlgorithm.replace);
}

Future<void> _ldbDeleteLabMarkerDef(DatabaseExecutor db, String key) async {
  await db.delete('lab_marker_def', where: 'key = ?', whereArgs: [key]);
}

Future<void> _ldbPutCycleLog(DatabaseExecutor db, String date, String kind, {
  String? note,
}) async {
  await db.insert('cycle_log', {
    'date': date,
    'kind': kind,
    'note': note,
  }, conflictAlgorithm: ConflictAlgorithm.replace);
}

Future<void> _ldbDeleteCycleLog(DatabaseExecutor db, String date) async {
  await db.delete('cycle_log', where: 'date = ?', whereArgs: [date]);
}

Future<ImportRowFate> _ldbAddCycleLogIfAbsent(
  DatabaseExecutor tx,
  String date,
  String kind, {
  String? note,
}) async {
  final here = await tx.rawQuery(
      'SELECT kind, note FROM cycle_log WHERE date = ? LIMIT 1', [date]);
  if (here.isNotEmpty) {
    final h = here.single;
    return h['kind'] == kind && _ldbSameNote(h['note'], note)
        ? ImportRowFate.alreadyHere
        : ImportRowFate.differs;
  }
  await tx.insert('cycle_log', {'date': date, 'kind': kind, 'note': note});
  return ImportRowFate.added;
}

/// Notes as a sheet carries them: absent and empty are the same, and the
/// surrounding whitespace a spreadsheet trims is not a difference.
bool _ldbSameNote(Object? a, Object? b) =>
    ('${a ?? ''}').trim() == ('${b ?? ''}').trim();

Future<ImportRowFate> _ldbAddCycleSymptomIfAbsent(
  DatabaseExecutor tx,
  String date,
  List<String> symptoms, {
  String? note,
}) async {
  final here = await tx.rawQuery(
      'SELECT symptoms_json, note FROM cycle_symptom WHERE date = ? LIMIT 1',
      [date]);
  if (here.isNotEmpty) {
    final h = here.single;
    Set<String>? stored;
    try {
      stored = {
        for (final x in jsonDecode('${h['symptoms_json']}') as List) '$x',
      };
    } catch (_) {
      stored = null; // unreadable here: not provably the same
    }
    final same = stored != null &&
        stored.length == symptoms.toSet().length &&
        stored.containsAll(symptoms) &&
        _ldbSameNote(h['note'], note);
    return same ? ImportRowFate.alreadyHere : ImportRowFate.differs;
  }
  await tx.insert('cycle_symptom', {
    'date': date,
    'symptoms_json': jsonEncode(symptoms),
    'note': note,
    'updated_at': DateTime.now().millisecondsSinceEpoch,
  });
  return ImportRowFate.added;
}

Future<ImportRowFate> _ldbAddBreathingSessionIfAbsent(
  DatabaseExecutor tx,
  Map<String, Object?> row,
) async {
  final here = await tx.rawQuery(
      'SELECT * FROM breathing_session WHERE started_at = ? LIMIT 1',
      [row['started_at']]);
  if (here.isNotEmpty) {
    final h = here.single;
    return row.entries.every((e) => _ldbSameStoredValue(e.value, h[e.key]))
        ? ImportRowFate.alreadyHere
        : ImportRowFate.differs;
  }
  await tx.insert('breathing_session', row);
  return ImportRowFate.added;
}

Future<List<Map<String, dynamic>>> _ldbCycleLogs(DatabaseExecutor db) async {
  return db.query('cycle_log', orderBy: 'date ASC');
}
