import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/data/backup_extras.dart' show RestoreProgress;
import 'package:openstrap_edge/data/db.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'backup/backup_support.dart';

const _day = '2026-05-01';
const _next = '2026-05-02';

Map<String, Object?> _nap(int start, int end, int stamp) => {
  'day_id': _day,
  'start_ts': start,
  'end_ts': end,
  'source': 'manual',
  'created_at': stamp,
};

Map<String, Object?> _suggestion(String kind, String status) => {
  'id': kind,
  'kind': kind,
  'day_id': _day,
  'start_ts': 10,
  'end_ts': 20,
  'detection_start': 10,
  'detection_end': 20,
  'details_json': '{}',
  'status': status,
  'linked_id': kind == 'nap' ? '$_day:10' : 'workout-1',
  'created_at': 1,
  'updated_at': 10,
};

Map<String, Object?> _race(String id, String status, int stamp) => {
  'id': id,
  'kind': 'race',
  'preset': 'p',
  'status': status,
  'created_at': 1,
  'plan_json': '{"segments":[{}]}',
  'updated_at': stamp,
};

Map<String, Object?> _segment(String id, String station) => {
  'session_id': id,
  'idx': 0,
  'kind': 'run',
  'station': station,
};

void main() {
  late BackupEnv env;
  late Database db;
  var serial = 0;
  setUpAll(() async => env = await BackupEnv.create('reconcile_test.sqlite'));
  setUp(() async {
    await env.wipe();
    db = await LocalDb.instance;
  });
  tearDown(() {
    LocalDb.debugBeforePageCommit = null;
  });
  tearDownAll(() => env.dispose());

  Future<String> backup(
    List<String> tables,
    Future<void> Function(Database) seed,
  ) async {
    final path = '${env.docs.path}/source-${serial++}.sqlite';
    final src = await openDatabase(path, singleInstance: false);
    try {
      for (final table in tables) {
        final ddl = await db.rawQuery(
          "SELECT sql FROM sqlite_master WHERE type='table' AND name=?",
          [table],
        );
        await src.execute(ddl.single['sql'] as String);
      }
      await seed(src);
    } finally {
      await src.close();
    }
    return path;
  }

  Future<void> metrics(Database src) => src.execute("""
    WITH RECURSIVE n(i) AS (VALUES (0) UNION ALL SELECT i+1 FROM n WHERE i<2000)
    INSERT INTO journal_metric(date,field,value,updated_at)
    SELECT '$_day','field-'||i,i,20 FROM n
  """);

  test('newer_local_edit_and_alarm_tombstone_win', () async {
    for (final date in [_day, _next, '2026-05-03']) {
      await db.insert('journal', {
        'date': date,
        'updated_at': 10,
        'note': 'mine',
        'tags_json': '[]',
      });
    }
    await db.insert('journal_metric', {
      'date': _day,
      'field': 'obsolete',
      'value': 1,
      'updated_at': 10,
    });
    final alarm = {
      'id': 'early',
      'hour': 6,
      'minute': 30,
      'weekdays_mask': 1,
      'updated_at': 1,
    };
    await db.insert('alarms', alarm);
    final path = await backup(['alarms', 'journal', 'journal_metric'], (
      src,
    ) async {
      await src.insert('alarms', {...alarm, 'updated_at': 10});
      for (final (i, date) in [_day, _next, '2026-05-03'].indexed) {
        await src.insert('journal', {
          'date': date,
          'updated_at': 9 + i,
          'note': 'backup',
          'tags_json': '[]',
        });
      }
      await metrics(src);
    });
    final progress = RestoreProgress();
    var raced = false;
    LocalDb.debugBeforePageCommit = (txn) async {
      if (progress.phase != 'alarms') return;
      // Model the delete between the pre-table snapshot and the live check.
      expect(await txn.delete('alarms', where: "id='early'"), 1);
      await LocalDb.setCursor('alarm_deleted:early', '11', txn: txn);
      raced = true;
    };
    await LocalDb.importFromDbFile(path, progress: progress);
    expect(raced, isTrue);
    expect(await db.query('alarms'), isEmpty);
    expect((await db.query('journal', orderBy: 'date')).map((r) => r['note']), [
      'mine',
      'mine',
      'backup',
    ]);
    final fields = await db.query('journal_metric');
    expect(fields.map((r) => r['field']).toSet(), {
      for (var i = 0; i <= 2000; i++) 'field-$i',
    });
  });

  test('profile_fold_and_changed_count_agree', () async {
    String payload(List<String> days, String label) =>
        jsonEncode({'folded_days': days, 'source': label});
    const key = 'sleep_user_profile';
    final mine = payload([_day, _next], 'mine');
    await db.insert('day_result', {
      'day_id': _day,
      'algo_version': 100,
      'computed_at': 1,
      'finalized': 1,
      'payload_json': '{}',
    });
    for (final name in [key, 'floor']) {
      await db.insert('baselines', {
        'key': name,
        'payload_json': name == key ? mine : '{}',
        'updated_at': 1,
      });
    }
    for (final days in [
      [_day, _day],
      [_day, _next, _next],
      [_day, _next, '2026-05-03'],
    ]) {
      final incoming = payload(days, 'incoming');
      final path = await backup(['baselines'], (src) async {
        for (final name in [key, 'floor']) {
          await src.insert('baselines', {
            'key': name,
            'payload_json': incoming,
            'updated_at': 2,
          });
        }
      });
      final counts = await LocalDb.importFromDbFile(path);
      final wins = days.toSet().length > 2;
      expect(counts[LocalDb.kRestoreChangedRowsKey], wins ? 1 : 0);
      expect(
        (await LocalDb.baseline(key))!['payload_json'],
        wins ? incoming : mine,
      );
      expect((await LocalDb.baseline('floor'))!['payload_json'], '{}');
      expect(
        (await LocalDb.importFromDbFile(path))[LocalDb.kRestoreChangedRowsKey],
        0,
      );
    }
  });

  test('losing_activity_leaves_no_nap_workout_or_segment', () async {
    await db.insert('activity_suggestions', _suggestion('nap', 'confirmed'));
    await db.insert(
      'activity_suggestions',
      _suggestion('workout', 'discarded'),
    );
    await db.insert('sleep_nap', _nap(40, 60, 12));
    await db.insert('hyrox_session', _race('keep', 'discarded', 1));
    await db.insert('hyrox_segment', _segment('keep', 'local'));
    final path = await backup(
      [
        'activity_suggestions',
        'sessions',
        'sleep_nap',
        'hyrox_session',
        'hyrox_segment',
      ],
      (src) async {
        for (final kind in ['nap', 'workout']) {
          await src.insert(
            'activity_suggestions',
            _suggestion(kind, 'confirmed'),
          );
        }
        await src.insert('sessions', {
          'id': 'workout-1',
          'start_ts': 10,
          'end_ts': 20,
          'type': 'run',
          'status': 'done',
          'created_at': 1,
        });
        await src.insert('sleep_nap', _nap(10, 20, 20));
        await src.insert('sleep_nap', _nap(45, 65, 10));
        for (final id in ['keep', 'finish']) {
          await src.insert('hyrox_session', _race(id, 'active', 30));
          await src.insert('hyrox_segment', _segment(id, 'restored'));
        }
      },
    );
    final progress = RestoreProgress();
    final stop = StateError('interrupted before the child page');
    LocalDb.debugBeforePageCommit = (txn) async {
      if (progress.phase == 'hyrox_segment') throw stop;
    };
    await expectLater(
      LocalDb.importFromDbFile(path, progress: progress),
      throwsA(same(stop)),
    );
    expect(await db.query('hyrox_session'), hasLength(2));
    expect((await db.query('hyrox_segment')).single['station'], 'local');
    LocalDb.debugBeforePageCommit = null;
    await LocalDb.importFromDbFile(path);
    expect(
      (await db.query(
        'hyrox_segment',
        orderBy: 'session_id',
      )).map((r) => r['station']),
      ['restored', 'local'],
    );
    expect(await db.query('sessions'), isEmpty);
    expect((await db.query('sleep_nap')).single['start_ts'], 40);
    expect(
      (await db.query(
        'activity_suggestions',
        where: "id='workout'",
      )).single['status'],
      'discarded',
    );
    final legacy = await backup(['sleep_nap'], (src) async {
      await src.insert('sleep_nap', _nap(70, 90, 1));
    });
    await LocalDb.importFromDbFile(legacy);
    expect(
      (await db.query(
        'sleep_nap',
        orderBy: 'start_ts',
      )).map((r) => r['start_ts']),
      [40, 70],
    );
  });

  for (final prior in [false, true]) {
    test(
      'failed_reconciliation_rolls_back_the_current_page prior=$prior',
      () async {
        await db.insert('journal_metric', {
          'date': _day,
          'field': 'old',
          'value': 1,
          'updated_at': 1,
        });
        final path = await backup(['journal_metric'], (src) async {
          if (prior) {
            await src.execute("""
            WITH RECURSIVE n(i) AS (VALUES (0) UNION ALL SELECT i+1 FROM n WHERE i<1999)
            INSERT INTO journal_metric(date,field,value,updated_at)
            SELECT '$_next','k'||i,i,20 FROM n
          """);
          }
          for (final field in ['replacement', 'stop']) {
            await src.insert('journal_metric', {
              'date': _day,
              'field': field,
              'value': 2,
              'updated_at': 20,
            });
          }
        });
        await db.execute(
          """CREATE TRIGGER fail_page BEFORE INSERT ON journal_metric
         WHEN NEW.field='stop' BEGIN SELECT RAISE(ABORT,'after set delete'); END""",
        );
        final progress = RestoreProgress();
        final generation = LocalDb.storeGeneration;
        final identity = await LocalDb.storeIdentity();
        await expectLater(
          LocalDb.importFromDbFile(path, progress: progress),
          throwsA(isA<DatabaseException>()),
        );
        expect(progress.phase, 'journal_metric');
        expect(progress.committed, prior);
        expect(
          progress.counts[LocalDb.kRestoreChangedRowsKey],
          prior ? 2000 : 0,
        );
        expect(LocalDb.storeGeneration, generation + (prior ? 1 : 0));
        expect(
          await LocalDb.storeIdentity(),
          prior ? isNot(identity) : equals(identity),
        );
        expect(
          (await db.query(
            'journal_metric',
            where: 'date=?',
            whereArgs: [_day],
          )).single['field'],
          'old',
        );
        expect(
          await db.query('journal_metric', where: 'date=?', whereArgs: [_next]),
          hasLength(prior ? 2000 : 0),
        );
        await db.execute('DROP TRIGGER fail_page');
        final retry = await LocalDb.importFromDbFile(path);
        expect(retry[LocalDb.kRestoreChangedRowsKey], 2);
        expect(
          (await db.query(
            'journal_metric',
            where: 'date=?',
            whereArgs: [_day],
          )).map((r) => r['field']),
          unorderedEquals(['replacement', 'stop']),
        );
      },
    );
  }

  test('failed nap page rolls back the queued review revision', () async {
    await db.insert('activity_suggestions', _suggestion('nap', 'discarded'));
    final path = await backup(['sleep_nap', 'activity_suggestions'], (
      src,
    ) async {
      await src.insert('activity_suggestions', _suggestion('nap', 'confirmed'));
      await src.insert('sleep_nap', _nap(10, 20, 1));
      await src.insert('sleep_nap', _nap(40, 60, 1));
    });
    final revision = await LocalDb.activityReviewRevision();
    await db.execute("""CREATE TRIGGER fail_nap BEFORE INSERT ON sleep_nap
      WHEN EXISTS(SELECT 1 FROM activity_review_days WHERE day_id='$_day')
      BEGIN SELECT RAISE(ABORT,'after review mark'); END""");
    await expectLater(
      LocalDb.importFromDbFile(path),
      throwsA(isA<DatabaseException>()),
    );
    expect(await LocalDb.activityReviewRevision(), revision);
    expect(await db.query('activity_review_days'), isEmpty);
    expect(await db.query('sleep_nap'), isEmpty);
    await db.execute('DROP TRIGGER fail_nap');
    await LocalDb.importFromDbFile(path);
    expect((await db.query('sleep_nap')).single['start_ts'], 40);
    expect(await LocalDb.activityReviewRevision(), greaterThan(revision));
  });
}
