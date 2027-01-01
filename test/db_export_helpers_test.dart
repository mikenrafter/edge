import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/coach/coach_db.dart';
import 'package:openstrap_edge/data/day_label.dart';
import 'package:openstrap_edge/data/db.dart';
import 'package:sqflite_common/sqflite_logger.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'backup/backup_support.dart';
import 'import_bulk_restore_test.dart' show archiveRow, archiveSecond;
import 'support/db_part_dispatch.dart';

void main() {
  late BackupEnv env;
  final log = <String>[];
  Completer<void>? checkpoint;
  int attempts() => log.where((s) => s.contains('wal_checkpoint(TRUNCATE)')).length;

  setUpAll(() async {
    env = await BackupEnv.create('export_helpers.db');
    // Observe the real WAL checkpoint without replacing SQLite.
    // ignore: experimental_member_use
    databaseFactory = SqfliteDatabaseFactoryLogger(
      databaseFactoryFfi,
      options: SqfliteLoggerOptions(
        type: SqfliteDatabaseFactoryLoggerType.invoke,
        log: (event) {
          if (event is! SqfliteLoggerInvokeEvent) return;
          final args = event.arguments;
          if (args is! Map || args['sql'] is! String) return;
          final sql = args['sql'] as String;
          log.add(sql);
          if (sql.contains('wal_checkpoint(TRUNCATE)') && checkpoint?.isCompleted == false) {
            checkpoint!.complete();
          }
        },
      ),
    );
  });
  setUp(() async {
    await env.wipe();
    await LocalDb.instance;
    log.clear();
  });
  tearDown(() async {
    checkpoint = null;
    LocalDb.debugForceAttachExport = LocalDb.debugFailExportStrip = false;
    await CoachDb.close();
  });
  tearDownAll(() async => env.dispose());

  test('localdb_dispatches_export_and_vacuum_to_one_part', () {
    final bodies = checkDbPart('db_export.dart', {
      '_exportCopy': '_ldbExportCopy',
      'exportDaysDb': '_ldbExportDays',
      '_vacuumAndCheckpoint': '_ldbVacuumAndCheckpoint',
      '_vacuumIfBloated': '_ldbVacuumIfBloated',
    });
    expect(bodies['exportCopy'], contains('withStorageOperation'));
    expect(bodies['vacuumAndCheckpoint'], contains('withStorageOperation'));
    expect(bodies['vacuumIfBloated'], contains('tryStorageOperation(-1'));
    expect(bodies['exportDaysDb'], contains('version: schemaVersion'));
    expect(bodies['_ldbExportCopy'], contains('VACUUM INTO'));
    expect(bodies['_ldbExportCopy'], contains('attachCopy'));
    expect(bodies['_ldbExportDays'], contains('copyPaged'));
    for (final name in ['_ldbVacuumAndCheckpoint', '_ldbVacuumIfBloated']) {
      expect(bodies[name], contains('wal_checkpoint(TRUNCATE)'));
    }
  });

  test('exports_leave_no_private_rows_in_free_pages', () async {
    final db = await LocalDb.instance;
    // SQLite stores this integer as the six bytes of Z17C34. Fill enough
    // pages that adding backup preferences cannot reuse all dropped pages.
    final batch = db.batch();
    for (var i = 0; i < 1000; i++) {
      batch.insert('dev_log', {'at_ms': 0x5a3137433334});
    }
    await batch.commit(noResult: true);
    for (final attach in [true, false]) {
      LocalDb.debugForceAttachExport = attach;
      for (final prefs in [true, false]) {
        final path = await LocalDb.exportCopy(includePrefs: prefs);
        try {
          expectNoSecretIn(path, ['Z17C34']);
        } finally {
          await deleteDatabase(path);
        }
      }
    }
  });

  test('export_paths_preserve_rows_and_scope', () async {
    final db = await LocalDb.instance;
    const day = '2026-09-21';
    final lo = localDayStartSec(day)!, hi = localDayEndSec(day)!;
    final seconds = [lo - 1, lo, hi - 1, hi];
    for (final (i, t) in seconds.indexed) {
      await db.insert('decoded_onehz', {
        'device_id': '',
        'ts_ms': t * 1000,
        'rec_ts': t,
        'counter': i + 1,
        'hr': 60 + i,
      });
      await db.insert('decoded_rr', {
        'rec_ts': t,
        'ts_ms': t * 1000,
        'beat_index': 0,
        'rr_ts_ms': t * 1000,
        'rr_ms': 800 + i,
      });
    }
    Map<String, Object> method(String date) => {
      'date': date,
      'key': 'rhr',
      'method': 'overnight',
      'family': 'gen4',
      'class': 'measured',
    };
    for (final d in [day, '2026-09-22']) {
      await db.insert('metric_method', method(d));
      await db.insert('day_result', {
        'day_id': d,
        'algo_version': 100,
        'computed_at': 1,
        'payload_json': '{"date":"$d"}',
      });
    }
    await db.insert('substrate_archive', archiveRow([archiveSecond(1790000000, 61)]));
    await setPrefs({'theme_choice': 'dark'});
    final alarms = [
      LocalDb.alarmSnapshot,
      LocalDb.alarmPendingMirror,
      'alarm_deleted_weekdays_mask',
      'alarm_deleted:test',
    ];
    for (final key in [...alarms, 'bookmark']) {
      await LocalDb.setCursor(key, '42');
    }
    Future<void> verify(String path, {bool strip = false, bool selected = false}) async {
      final copy = await openDatabase(path, readOnly: true, singleInstance: false);
      try {
        expect(await copy.getVersion(), 99);
        expect(await copy.query('build_line'), [
          {'line': 'rebuild', 'main_schema': 67, 'main_algo': 164, 'our_algo': 167},
        ]);
        expect(
          (await copy.query('decoded_onehz', orderBy: 'rec_ts')).map((r) => r['rec_ts']),
          selected ? [lo, hi - 1] : seconds,
        );
        expect(
          (await copy.query('decoded_rr', orderBy: 'rec_ts')).map((r) => r['rr_ms']),
          selected ? [801, 802] : [800, 801, 802, 803],
        );
        expect((await copy.query('day_result', orderBy: 'day_id')).map((r) => r['payload_json']), [
          for (final d in [day, if (!selected) '2026-09-22']) '{"date":"$d"}',
        ]);
        expect(await copy.query('metric_method', orderBy: 'date'), [
          method(day),
          if (!selected) method('2026-09-22'),
        ]);
        if (selected) {
          expect(await copy.rawQuery(
              "SELECT 1 FROM sqlite_master WHERE lower(name) = 'dev_log'"), isEmpty);
          return;
        }
        expect(await copy.query('substrate_archive'), hasLength(strip ? 0 : 1));
        final keys = (await copy.query('sync_cursor')).map((r) => r['name']);
        expect(keys, contains('bookmark'));
        for (final key in alarms) {
          expect(keys.contains(key), isFalse);
        }
        expect(
          (await exportedPrefs(path))?['theme_choice'],
          strip ? isNull : equals(('string', 'dark')),
        );
      } finally {
        await copy.close();
        await deleteDatabase(path);
      }
    }

    for (final attach in [false, true]) {
      LocalDb.debugForceAttachExport = attach;
      await verify(await LocalDb.exportCopy());
      await verify(
        await LocalDb.exportCopy(includePrefs: false, includeSubstrateArchive: false),
        strip: true,
      );
    }
    await db.insert('dev_log', {'at_ms': lo * 1000, 'stage': 83});
    await verify(await LocalDb.exportDaysDb({day}), selected: true);
    expect((await db.query('dev_log')).single['stage'], 83);
    expect(await db.query('decoded_onehz'), hasLength(4));
    for (final key in alarms) {
      expect(await LocalDb.getCursor(key), '42');
    }
  });

  Future<int> freePages(Database db) async {
    await db.execute('CREATE TABLE IF NOT EXISTS pages (v BLOB)');
    await db.execute('INSERT INTO pages VALUES (zeroblob(262144))');
    await db.delete('pages');
    final free = await LocalDb.freelistBytes();
    expect(free, greaterThan(0));
    return free;
  }

  test('busy_checkpoint_retries_once', () async {
    expect(LocalDb.checkpointCompleted([]), isTrue);
    expect(
      LocalDb.checkpointCompleted([
        {'busy': 1},
      ]),
      isFalse,
    );
    expect(
      LocalDb.checkpointCompleted([
        {'busy': 0},
      ]),
      isTrue,
    );
    final db = await LocalDb.instance;
    final reader = await openDatabase(db.path, readOnly: true, singleInstance: false);
    final timeout = (await db.rawQuery('PRAGMA busy_timeout')).single.values.first;
    try {
      await db.rawQuery('PRAGMA busy_timeout=10');
      for (final mode in ['held', 'release', 'opportunistic']) {
        final free = await freePages(db);
        await reader.execute(';BEGIN');
        await reader.rawQuery('SELECT * FROM pages');
        log.clear();
        if (mode == 'opportunistic') {
          expect(await LocalDb.vacuumIfBloated(minFreeBytes: 1), free);
          expect(attempts(), 1);
        } else {
          checkpoint = Completer<void>();
          final result = LocalDb.vacuumAndCheckpoint();
          if (mode == 'release') {
            await checkpoint!.future.timeout(const Duration(seconds: 5));
            await reader.execute(';ROLLBACK');
          }
          expect(await result, mode == 'release');
          expect(attempts(), 2);
        }
        if (mode != 'release') await reader.execute(';ROLLBACK');
      }
      log.clear();
      expect(await LocalDb.vacuumAndCheckpoint(), isTrue);
      expect(attempts(), 1);
    } finally {
      await reader.close();
      await db.rawQuery('PRAGMA busy_timeout=$timeout');
    }
  });

  test('failed_strip_leaves_no_staging_copy', () async {
    await env.seedData();
    for (final attach in [false, true]) {
      LocalDb.debugForceAttachExport = attach;
      LocalDb.debugFailExportStrip = true;
      await expectLater(
        LocalDb.exportCopy(includePrefs: false, into: env.docs),
        throwsA(isA<StateError>().having((e) => e.message, 'message', contains('strip failed'))),
      );
      expect(env.docs.listSync().where((f) => f.path.contains('openstrap_export_')), isEmpty);
      LocalDb.debugFailExportStrip = false;
      final path = await LocalDb.exportCopy(includePrefs: false, into: env.docs);
      final copy = await openDatabase(path, readOnly: true, singleInstance: false);
      try {
        expect(await copy.query('decoded_onehz'), hasLength(30));
      } finally {
        await copy.close();
        await deleteDatabase(path);
      }
    }
  });

  test('both_vacuums_await_registered_readers', () async {
    for (final bloated in [false, true]) {
      Future<Object> run() async => bloated
          ? await LocalDb.vacuumIfBloated(minFreeBytes: 1)
          : await LocalDb.vacuumAndCheckpoint();
      await freePages(await LocalDb.instance);
      final old = await CoachDb.debugReader();
      final entered = Completer<void>(), release = Completer<void>();
      final remove = LocalDb.registerMaintenanceReader(() async {
        entered.complete();
        await release.future;
      });
      log.clear();
      final pending = run();
      try {
        await entered.future.timeout(const Duration(seconds: 5));
        expect(old.isOpen, isFalse);
        expect(log, contains('VACUUM'));
        expect(attempts(), 0);
      } finally {
        release.complete();
        remove();
        await pending;
      }
      expect(attempts(), 1);
      final reopened = await CoachDb.debugReader();
      expect(reopened, isNot(same(old)));
      expect(await reopened.rawQuery('SELECT 1 AS alive'), [
        {'alive': 1},
      ]);
      final error = StateError('closer');
      final unregister = LocalDb.registerMaintenanceReader(() async => throw error);
      await freePages(await LocalDb.instance);
      log.clear();
      try {
        await expectLater(run(), throwsA(same(error)));
        expect(attempts(), 0);
      } finally {
        unregister();
        unregister();
      }
      await freePages(await LocalDb.instance);
      await run();
      expect(attempts(), 1);
    }
  });
}
