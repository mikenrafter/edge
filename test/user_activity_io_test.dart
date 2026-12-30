import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/data/activity_store.dart';
import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/data/journal_fields.dart';
import 'package:openstrap_edge/data/transaction_hooks.dart';
import 'package:openstrap_edge/models/activity_suggestion.dart' show ActivityReviewException;
import 'package:openstrap_edge/store/core/derivation_identity.dart' show kAlgoVersion;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'backup/backup_support.dart';

const _day = '2026-03-08';
const _next = '2026-03-09';
const _start = 1772971200;
const _field = JournalFieldSpec(
  key: 'custom_tea', label: 'Tea', kind: JournalFieldKind.dose,
  unit: 'ml', max: 1000, step: 25, custom: true,
);

void main() {
  late BackupEnv env;
  late Database db;
  setUpAll(() async => env = await BackupEnv.create('user_activity_io.sqlite'));
  tearDownAll(() => env.dispose());
  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    await env.wipe();
    db = await LocalDb.instance;
  });

  Future<void> reopen() async {
    await LocalDb.close();
    db = await LocalDb.instance;
  }

  Future<List<Object>> snapshot(List<String> tables) async => [
    for (final table in tables) await db.query(table, orderBy: 'rowid'),
  ];

  test('journal_set_replaces_atomically', () async {
    await LocalDb.putJournal(_day, '["tea"]', 'note');
    await LocalDb.putJournal(_next, '[]', 'next');
    await LocalDb.putJournalFieldDef(_field);
    await expectLater(LocalDb.putJournalFieldDef(_field), throwsStateError);
    await LocalDb.updateJournalFieldDef(_field);
    await LocalDb.putJournalMetrics(_day, {
      'old': const JournalMetricValue(7),
      'custom_tea': const JournalMetricValue(25, atMinuteOfDay: 720),
    });
    await LocalDb.putJournalMetrics(_next, {'old': const JournalMetricValue(1)});
    const tables = ['journal', 'journal_metric', 'journal_field_def'];
    final before = await snapshot(tables);
    for (final field in ['custom_tea', 'new']) {
      await db.execute('''CREATE TRIGGER stop_insert BEFORE INSERT ON journal_metric
        WHEN NEW.field = '$field' BEGIN SELECT RAISE(ABORT, 'stop'); END''');
      await expectLater(LocalDb.putJournalMetrics(_day, {
        'custom_tea': const JournalMetricValue(0),
        'new': const JournalMetricValue(3),
      }), throwsA(isA<DatabaseException>()));
      await db.execute('DROP TRIGGER stop_insert');
      await reopen();
      expect(await snapshot(tables), before);
    }
    await LocalDb.putJournalMetrics(_day, {'custom_tea': const JournalMetricValue(0)});
    expect(await LocalDb.journalMetricsForDay(_day), {'custom_tea': const JournalMetricValue(0)});
    expect((await LocalDb.journalMetricsByDay())[_next], {'old': const JournalMetricValue(1)});
    expect(await LocalDb.journalMetricFields(), ['custom_tea', 'old']);
    expect(await LocalDb.journalRows(sinceDaysEpoch: _day), (before.first as List).reversed);
    await LocalDb.deleteJournalFieldDef(_field.key);
    expect(await LocalDb.journalFieldDefs(), isEmpty);
    expect((await LocalDb.journalMetricsForDay(_day))[_field.key]!.atMinuteOfDay, isNull);
  });

  test('review_revision_only_finishes_its_batch', () async {
    final days = [for (var i = 1; i <= 26; i++) '2026-03-${i.toString().padLeft(2, '0')}'];
    for (final day in days.reversed) {
      await ActivityStore.markDayChanged(db, day);
    }
    final before = await LocalDb.activityReviewRevision();
    final batch = await LocalDb.applyPendingActivityReviews();
    expect(batch.keys, days.take(25));
    expect(await LocalDb.activityReviewRevision(), before + 1);
    expect(await LocalDb.putReviewedBaseline('rolling', '{}', before), isFalse);
    expect(await LocalDb.baseline('rolling'), isNull);

    // A later edit wins between application and acknowledgement of this batch.
    await ActivityStore.markDayChanged(db, days.first);
    final newer = await LocalDb.activityReviewRevision();
    await LocalDb.finishActivityReviews(batch);
    await reopen();
    final second = await LocalDb.applyPendingActivityReviews();
    expect(second.keys, [days.first, days.last]);
    expect(second[days.first], newer);
    await LocalDb.finishActivityReviews(second);
    expect(await LocalDb.applyPendingActivityReviews(), isEmpty);
    expect(await LocalDb.activityReviewRevision(), newer + 1);
  });

  Future<void> seedDay(String day, String payload, {int skipped = 0,
      int version = kAlgoVersion - 1}) async {
    await db.insert('day_result', {
      'day_id': day, 'algo_version': version, 'computed_at': 1,
      'payload_json': payload, 'window_json': '{}', 'partial': 0,
      'finalized': 1, 'skipped': skipped,
    });
  }

  Future<void> edit(String source, {String day = _day, int start = _start}) =>
      LocalDb.putNapEdit(dayId: day, startTs: start, endTs: start + 1800, source: source);

  test('nap_edit_round_trip_keeps_the_snapshot', () async {
    await db.update('activity_review_meta', {'activated_at': _start + 3600});
    await seedDay(_day, jsonEncode({
      'naps': {'value': [{
        'start': _start, 'end': _start + 1800, 'duration_min': 17,
        'in_bed_min': 30, 'confidence': 0.7, 'auto_logged': true,
      }]},
    }));
    await edit('rejected');
    final rejected = (await LocalDb.napEdits(_day)).single;
    expect(rejected['source'], 'rejected');
    expect(jsonDecode(rejected['payload_json'])['duration_min'], 17);
    await reopen();
    await LocalDb.deleteNapEdit(_day, _start);
    final restored = (await LocalDb.napEdits(_day)).single;
    final data = jsonDecode(restored['payload_json']) as Map;
    expect(restored['source'], 'confirmed');
    expect(data['duration_min'], 17);
    expect(data['confidence'], 0.7);
    expect(data.containsKey('auto_logged'), isFalse);
    await edit('rejected', start: _start - 3600);
    await LocalDb.deleteNapEdit(_day, _start - 3600);
    expect(jsonDecode((await LocalDb.napEdits(_day)).first['payload_json'])['duration_min'], 30);
    await edit('rejected', start: _start + 3600);
    await LocalDb.deleteNapEdit(_day, _start + 3600);
    expect(await LocalDb.napEdits(_day), hasLength(2));
    await seedDay(_next, jsonEncode({
      'sleep': {'window': {'value': {
        'onset_ms': _start * 1000, 'offset_ms': (_start + 1800) * 1000,
      }}},
    }));
    expect(await LocalDb.napOverlapsMainSleep(_start, _start + 1800), isTrue);
    await expectLater(edit('manual'), throwsA(isA<ActivityReviewException>()));
    await edit('manual', start: _start + 7200);
    expect(await LocalDb.deleteLegacyNapsOverlapping(_day, _start, _start + 1800), 0);
    expect(await LocalDb.napEditDays(), {_day});
    await LocalDb.applyPendingActivityReviews();
    final bundle = jsonDecode((await LocalDb.dayResult(_day))!['payload_json']);
    expect(bundle['scalars']['nap_min'], 77);
  });

  test('auto_nap_waits_for_a_window_and_yields_to_the_next_night', () async {
    await seedDay(_day, 'truncated');
    await db.insert('sleep_nap', {
      'day_id': _day, 'start_ts': _start, 'end_ts': _start + 1800,
      'created_at': _start, 'source': 'confirmed',
      'payload_json': '{"source":"confirmed","duration_min":25,"auto_logged":true}',
    });
    await ActivityStore.markDayChanged(db, _day);
    final before = await snapshot(['day_result', 'metric_series', 'sleep_nap']);
    final pending = await LocalDb.applyPendingActivityReviews();
    expect(pending.keys, [_day]);
    expect(await snapshot(['day_result', 'metric_series', 'sleep_nap']), before);

    // The next night covers the auto-logged nap. The snapshot survives so a
    // future window correction can uncover it without fabricating a new nap.
    await seedDay(_next, jsonEncode({
      'sleep': {'window': {'value': {
        'onset_ms': _start * 1000, 'offset_ms': (_start + 1800) * 1000,
      }}},
    }));
    await db.update('day_result', {'payload_json': '{"naps":{"value":[]}}'},
        where: 'day_id = ?', whereArgs: [_day]);
    await LocalDb.applyPendingActivityReviews();
    expect((await db.query('metric_series', where: "key = 'nap_min'")).single['value'], 0);
    expect(await LocalDb.napEdits(_day), before.last);
  });

  test('review_failure_leaves_no_half_day', () async {
    const third = '2026-03-10';
    await seedDay(_day, '{"retained":42}');
    await seedDay(_day, '{"future":true}', version: kAlgoVersion + 1);
    await seedDay(_next, '{"imported":true,trunc');
    await seedDay(third, '{"skipped":true,"reason":"skip"}', skipped: 1);
    for (final (index, day) in [_day, _next, third].indexed) {
      await edit('manual', day: day, start: _start + index * 86400);
    }
    const tables = ['activity_review_days', 'activity_review_meta', 'day_result',
      'metric_series', 'sleep_nap'];
    final before = await snapshot(tables);
    await db.execute('''CREATE TRIGGER stop_series BEFORE INSERT ON metric_series
      WHEN NEW.key = 'nap_min' BEGIN SELECT RAISE(ABORT, 'stop'); END''');
    await expectLater(LocalDb.applyPendingActivityReviews(), throwsA(isA<DatabaseException>()));
    await db.execute('DROP TRIGGER stop_series');
    await reopen();
    expect(await snapshot(tables), before);
    final original = MainTransactionHooks.activityReviewed;
    try {
      MainTransactionHooks.activityReviewed = (tx, days) async {
        expect(days, {_day, _next, third});
        expect(await tx.query('metric_series', where: "key = 'nap_min'"), hasLength(3));
        throw StateError('abort review');
      };
      await expectLater(LocalDb.applyPendingActivityReviews(), throwsStateError);
    } finally {
      MainTransactionHooks.activityReviewed = original;
    }
    await reopen();
    expect(await snapshot(tables), before);
    final batch = await LocalDb.applyPendingActivityReviews();
    expect(batch.keys, [_day, _next, third]);
    final rows = await db.query('day_result', orderBy: 'day_id, algo_version');
    expect(rows.map((r) => [r['algo_version'], r['finalized'], r['partial'], r['skipped']]), [
      [kAlgoVersion - 1, 1, 0, 0], [kAlgoVersion + 1, 1, 0, 0],
      [kAlgoVersion - 1, 0, 1, 0], [kAlgoVersion - 1, 0, 1, 0],
    ]);
    expect(rows[1]['payload_json'], '{"future":true}');
    final bundles = [for (final r in rows) jsonDecode(r['payload_json'] as String)];
    expect(bundles[0]['retained'], 42);
    expect(bundles[2]['imported'], isTrue);
    expect(bundles[3], isNot(contains('reason')));
    expect((await db.query('metric_series', where: "key = 'nap_min'")).map((r) => r['value']),
        [30, 30, 30]);
  });

  test('breathing_cycle_lab_restore_preserves_user_rows', () async {
    await LocalDb.putCycleSymptoms(_day, ['a'], note: 'note');
    await Future.wait([
      LocalDb.toggleCycleSymptom(_day, 'b'),
      LocalDb.toggleCycleSymptom(_day, 'c'),
    ]);
    final symptoms = (await LocalDb.cycleSymptoms()).single;
    expect(jsonDecode(symptoms['symptoms_json']), unorderedEquals(['a', 'b', 'c']));
    expect(symptoms['note'], 'note');
    await LocalDb.putCycleLog(_day, 'start', note: 'cycle');
    await LocalDb.putCycleLog(_next, 'end');
    await LocalDb.updateBreathingWindows(startedAt: 1, preRmssd: 42);
    expect(await LocalDb.breathingSessions(), isEmpty);
    await LocalDb.putBreathingSession(startedAt: _start, endedAt: _start + 90,
        pattern: 'box', seconds: 90);
    await LocalDb.updateBreathingWindows(startedAt: _start, postRmssd: 39);
    final session = (await LocalDb.breathingSessions()).single;
    expect(session['pre_rmssd'], isNull);
    expect(session['post_rmssd'], 39);
    await db.transaction((tx) async {
      expect(await LocalDb.addCycleLogIfAbsent(tx, _day, 'start', note: ' cycle '),
          ImportRowFate.alreadyHere);
      expect(await LocalDb.addCycleLogIfAbsent(tx, _day, 'end'), ImportRowFate.differs);
      expect(await LocalDb.addCycleSymptomIfAbsent(tx, _day, ['c', 'b', 'a'], note: 'note'),
          ImportRowFate.alreadyHere);
      expect(await LocalDb.addCycleSymptomIfAbsent(tx, _day, ['a']), ImportRowFate.differs);
      expect(await LocalDb.addBreathingSessionIfAbsent(tx, session), ImportRowFate.alreadyHere);
      expect(await LocalDb.addBreathingSessionIfAbsent(tx, {...session, 'seconds': 30}),
          ImportRowFate.differs);
    });
    await LocalDb.putLabMarkerDef({'key': 'm', 'label': 'M', 'unit': 'u', 'category': 'other'});
    await LocalDb.putLabResult(marker: 'm', takenOn: _day, value: 7, unit: 'u');
    await LocalDb.putJournal(_day, '["tea"]', 'copy');
    await LocalDb.putJournalFieldDef(_field);
    await LocalDb.putJournalMetrics(_day, {'custom_tea': const JournalMetricValue(0)});
    const tables = ['cycle_log', 'cycle_symptom', 'breathing_session', 'lab_result',
      'lab_marker_def', 'journal', 'journal_field_def', 'journal_metric'];
    final before = await snapshot(tables);
    final full = await LocalDb.exportCopy();
    final slice = await LocalDb.exportDaysDb({_day});
    await env.wipe();
    await LocalDb.importFromDbFile(slice);
    expect((await LocalDb.cycleLogs()).single['date'], _day);
    expect((await LocalDb.cycleSymptoms()).single, symptoms);
    expect(await LocalDb.labResults(), isEmpty);
    expect(await LocalDb.breathingSessions(), isEmpty);
    expect((await LocalDb.journalFieldDefs()).single.key, _field.key);
    expect((await LocalDb.journalMetricsForDay(_day))[_field.key]!.value, 0);
    await env.wipe();
    await LocalDb.importFromDbFile(full);
    await reopen();
    expect(await snapshot(tables), before);
    await LocalDb.putLabResult(marker: 'm', takenOn: _day, value: 9, unit: 'u');
    await db.rawUpdate('UPDATE lab_result SET updated_at = updated_at + 10000');
    await LocalDb.importFromDbFile(full);
    expect((await LocalDb.labResults(marker: 'm')).single['value'], 9);
    await LocalDb.deleteLabMarkerDef('m');
    expect(await LocalDb.labMarkerDefs(), isEmpty);
    expect(await LocalDb.labResults(), hasLength(1));
    await LocalDb.deleteLabResult('m', _day);
    await LocalDb.deleteCycleLog(_day);
    await LocalDb.putCycleSymptoms(_day, []);
    expect(await LocalDb.cycleSymptoms(), isEmpty);
    expect((await LocalDb.cycleLogs()).single['date'], _next);
    expect(await LocalDb.labResults(), isEmpty);
  });
}
