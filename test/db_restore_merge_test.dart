import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/data/backup_extras.dart' show RestoreProgress;
import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/store/core/numbers.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'backup/backup_support.dart';

void main() {
  late BackupEnv env;
  late Database db;
  var serial = 0;

  setUpAll(() async => env = await BackupEnv.create('merge_pages_test.sqlite'));
  setUp(() async {
    await env.wipe();
    db = await LocalDb.instance;
  });
  tearDown(() {
    LocalDb.debugRowByRowMerge = false;
    LocalDb.debugBeforePageCommit = null;
    LocalDb.debugBeforeSourceReads = null;
    LocalDb.debugBeforeDetach = null;
  });
  tearDownAll(() => env.dispose());

  Future<String> backup(
    List<String> tables,
    Future<void> Function(Database) seed,
  ) async {
    final path = '${env.docs.path}/fixture-${serial++}.sqlite';
    final src = await openDatabase(path, singleInstance: false);
    try {
      await src.rawQuery('PRAGMA journal_mode=DELETE');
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

  Future<int> journalCount(DatabaseExecutor x) async =>
      (await x.rawQuery('SELECT COUNT(*) AS n FROM journal')).single['n']
          as int;

  // The cursor must advance to the actual last row even when the next row
  // lies far outside a page-sized rowid interval.
  Future<void> journal(Database src) => src.execute("""
    WITH RECURSIVE n(i) AS (VALUES (0) UNION ALL SELECT i+1 FROM n WHERE i<2000)
    INSERT INTO journal(rowid,date,note,tags_json,updated_at)
    SELECT CASE WHEN i=2000 THEN 9000000000 ELSE i*17-17 END,
      date('2010-01-01','+'||i||' days'), 'row-'||i, '[]', 1 FROM n
  """);

  for (final failed in [1, 2]) {
    test(
      'interrupted_page_invalidates_only_after_commit page $failed',
      () async {
        final path = await backup(['journal'], journal);
        final generation = LocalDb.storeGeneration;
        final identity = await LocalDb.storeIdentity();
        await db.insert('day_checkpoint', {
          'day_id': '2026-01-01',
          'algo_version': 100,
          'fmt': 1,
          'ctx_sig': 'fixture',
          'cp_rec_ts': 900,
          'rev_vec': Uint8List(8),
          'state': Uint8List(3),
          'computed_at': 1,
        });
        expect(await LocalDb.withReadExecutor(journalCount), 0);
        final release = Completer<void>();
        final pending = release.future.then(
          (_) => LocalDb.storeWrite(
            (txn) => txn.insert('compute_freshness', {
              'key': 'pending',
              'updated_at': 1,
              'payload_json': '{}',
            }),
            generation: generation,
          ),
        );
        var pages = 0;
        final stop = StateError('injected page failure');
        LocalDb.debugBeforePageCommit = (txn) async {
          expect(await LocalDb.storeIdentity(executor: txn), isNot(identity));
          expect(await txn.query('day_checkpoint'), isEmpty);
          if (++pages == failed) throw stop;
        };
        final progress = RestoreProgress();
        await expectLater(
          LocalDb.importFromDbFile(path, progress: progress),
          throwsA(same(stop)),
        );
        LocalDb.debugBeforePageCommit = null;
        final committed = failed == 2;
        final landed = committed ? 2000 : 0;
        expect(progress.committed, committed);
        expect(progress.counts[LocalDb.kRestoreChangedRowsKey], landed);
        expect(await LocalDb.withReadExecutor(journalCount), landed);
        expect(LocalDb.storeGeneration, generation + (committed ? 1 : 0));
        expect(
          await LocalDb.storeIdentity(),
          committed ? isNot(identity) : equals(identity),
        );
        expect(await db.query('day_checkpoint'), hasLength(committed ? 0 : 1));
        release.complete();
        if (committed) {
          await expectLater(pending, throwsStateError);
        } else {
          await pending;
        }
        expect(
          await db.query('compute_freshness', where: "key='pending'"),
          hasLength(committed ? 0 : 1),
        );
        final retry = await LocalDb.importFromDbFile(path);
        expect(retry[LocalDb.kRestoreChangedRowsKey], 2001 - landed);
        expect(await LocalDb.withReadExecutor(journalCount), 2001);
        expect(await db.query('day_checkpoint'), isEmpty);
      },
    );
  }

  test('rowid_zero_and_sparse_pages_survive', () async {
    final path = await backup(['journal', 'alarm_schedule'], (src) async {
      await journal(src);
      await LocalDb.setAlarmScheduleDay(
        weekday: 0,
        hour: 6,
        minute: 15,
        enabled: true,
        smartWindowMinutes: 10,
      );
      await src.insert(
        'alarm_schedule',
        (await db.query('alarm_schedule')).single,
      );
      await db.delete('alarm_schedule');
      await src.execute(
        'CREATE TABLE raw_archive (hex TEXT PRIMARY KEY, counter INTEGER, '
        'packet_type INTEGER, rec_ts INTEGER, captured_at INTEGER, reason TEXT)',
      );
      await src.execute("""
        WITH RECURSIVE n(i) AS (VALUES (0) UNION ALL SELECT i+1 FROM n WHERE i<500)
        INSERT INTO raw_archive(rowid,hex,counter,packet_type,rec_ts,captured_at,reason)
        SELECT CASE WHEN i=500 THEN 7000000000 ELSE i*11-11 END,
          printf('%08x',i),i,1,1234,5678,'archive' FROM n
      """);
    });
    final counts = await LocalDb.importFromDbFile(path);
    expect(counts['journal'], 2001);
    expect(await journalCount(db), 2001);
    expect((await db.query('journal', orderBy: 'date')).map((r) => r['note']), [
      for (var i = 0; i <= 2000; i++) 'row-$i',
    ]);
    expect((await LocalDb.alarmScheduleRows()).single['weekday'], 0);
    expect(counts['raw_archive'], 501);
    expect(
      (await db.query(
        LocalDb.rawArchiveTable,
        orderBy: 'counter',
      )).map((r) => r['counter']),
      [for (var i = 0; i <= 500; i++) i],
    );
    expect(
      (await LocalDb.importFromDbFile(path))[LocalDb.kRestoreChangedRowsKey],
      0,
    );
  });

  for (final rows in [false, true]) {
    test('same_keys_and_bytes_change_zero_on_replay rows=$rows', () async {
      LocalDb.debugRowByRowMerge = rows;
      final path = await backup(
        ['decoded_rr', 'ecg_reading_packet', 'observation'],
        (src) async {
          await src.insert('ecg_reading_packet', {
            'reading_id': 'r',
            'ordinal': 0,
            'sequence': 4,
            'sample_count': 2,
            'samples': Uint8List.fromList([0, 255, 127, 1]),
            'inner_hex': '00ff7f01',
          });
          await src.insert('observation', {
            'device_id': 'a',
            'ts_ms': 1000,
            'date': '2026-09-01',
            'source_kind': 'wearable',
            'vendor_key': 'steps',
            'key': null,
            'value': 10.0,
            'unit': 'count',
            'attribution': 'fixture',
          });
          await src.insert('decoded_rr', {
            'device_id': 'a',
            'ts_ms': 1000,
            'rec_ts': 1,
            'beat_index': 0,
            'rr_ts_ms': 1000,
            'rr_ms': 700,
          });
        },
      );
      Future<int> changed() async => (await LocalDb.importFromDbFile(
        path,
      ))[LocalDb.kRestoreChangedRowsKey]!;
      expect(await changed(), 3);
      expect(await changed(), 0);
      await db.update('ecg_reading_packet', {
        'samples': Uint8List.fromList([0, 255, 127, 2]),
      });
      expect(await changed(), 1);
      expect((await db.query('ecg_reading_packet')).single['samples'], [
        0,
        255,
        127,
        1,
      ]);
      final beat = (await db.query('decoded_rr')).single;
      for (final device in ['a', 'b']) {
        await db.insert('decoded_rr', {
          ...beat,
          'device_id': device,
          'beat_index': 1,
        });
      }
      expect(await changed(), 1);
      expect(
        (await db.query(
          'decoded_rr',
          where: 'beat_index=1',
        )).single['device_id'],
        'b',
      );
      expect(await changed(), 0);
      expect(await db.query('observation'), hasLength(1));
    });

    test(
      'mapped_conflict_keeps_newer_phone_day_and_series rows=$rows',
      () async {
        LocalDb.debugRowByRowMerge = rows;
        const fold = MainNumbers(
          mergeBase: 'synthetic',
          sharedSchema: 66,
          sharedAlgo: 158,
          schema: [NumberMapping(67, 98)],
          algo: [NumberMapping(159, 165)],
        );
        const days = ['2026-07-01', '2026-07-02', '2026-07-03'];
        Future<void> seed(Database x, bool local) async {
          for (final day in days) {
            final version = local ? 165 : 159;
            await x.insert('day_result', {
              'day_id': day,
              'algo_version': version,
              'computed_at': local
                  ? 20
                  : day == days.first
                  ? 10
                  : 30,
              'payload_json': local ? '{"local":true}' : '{"local":false}',
              'finalized': local && day == days[1] ? 1 : 0,
            });
            await x.insert('metric_series', {
              'date': day,
              'key': 'rhr',
              'value': local ? 61.0 : 58.0,
            });
            await x.insert('metric_series_version', {
              'date': day,
              'algo_version': version,
              'source': 'band',
            });
          }
        }

        await seed(db, true);
        final path = await backup(
          ['day_result', 'metric_series', 'metric_series_version'],
          (src) async {
            await src.setVersion(66);
            await seed(src, false);
          },
        );
        final counts = await LocalDb.debugMergeMainBackup(path, fold);
        expect(counts[LocalDb.kRestoreChangedRowsKey], 2);
        final stored = await db.query('day_result', orderBy: 'day_id');
        expect(stored.map((r) => r['algo_version']), [165, 165, 165]);
        expect(stored.map((r) => r['computed_at']), [20, 20, 30]);
        expect(stored.map((r) => r['finalized']), [0, 1, 0]);
        expect(
          (await db.query(
            'metric_series',
            orderBy: 'date',
          )).map((r) => r['value']),
          [61, 61, 58],
        );
        expect(
          (await db.query(
            'metric_series_version',
          )).map((r) => r['algo_version']),
          [165, 165, 165],
        );
        expect(
          (await LocalDb.debugMergeMainBackup(
            path,
            fold,
          ))[LocalDb.kRestoreChangedRowsKey],
          0,
        );
      },
    );
  }

  test('detach_failure_retries_before_source_and_releases_lock', () async {
    final path = await backup(['samples', 'compute_freshness'], (src) async {
      await src.insert('samples', {
        'device_id': 'a',
        'ts_ms': 1000,
        'ts': 1,
        'hr': 65,
      });
      await src.insert('compute_freshness', {
        'key': 'marker',
        'updated_at': 1,
        'payload_json': '{}',
      });
    });
    var detaches = 0;
    var read = false;
    LocalDb.debugBeforeSourceReads = (src) async {
      await db.transaction((txn) async {
        expect(await src.query('compute_freshness'), hasLength(1));
        read = true;
      }, exclusive: true);
    };
    final progress = RestoreProgress();
    LocalDb.debugBeforeDetach = () async {
      if (++detaches == 2) throw StateError('after samples');
      if (detaches == 3) {
        expect(progress.counts['samples'], 1);
        expect(await db.query('samples'), hasLength(1));
      }
    };
    final counts = await LocalDb.importFromDbFile(path, progress: progress);
    expect(counts['samples'], 1);
    expect(read, isTrue);
    expect(detaches, greaterThanOrEqualTo(3));
    expect(
      (await db.rawQuery('PRAGMA database_list')).map((r) => r['name']),
      isNot(contains('imp')),
    );
    LocalDb.debugBeforeDetach = null;
    expect(
      (await LocalDb.importFromDbFile(path))[LocalDb.kRestoreChangedRowsKey],
      0,
    );
  });
}
