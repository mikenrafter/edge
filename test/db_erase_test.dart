import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/data/db.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'backup/backup_support.dart';

void main() {
  late BackupEnv env;
  late Database db;
  setUpAll(() async => env = await BackupEnv.create('erase_test.sqlite'));
  setUp(() async {
    await env.wipe();
    db = await LocalDb.instance;
  });
  tearDownAll(() => env.dispose());

  Future<void> session(String id, int at) async {
    await db.insert('sessions', {
      'id': id,
      'start_ts': at,
      'end_ts': at + 1,
      'type': 'run',
      'status': 'done',
      'created_at': 1,
    });
    await db.insert('workout_route', {
      'session_id': id,
      'seq': 0,
      'ts_ms': at * 1000,
      'lat': 1,
      'lng': 2,
    });
  }

  test('erase_keeps_neighboring_coverage_and_drops_only_owned_rows', () async {
    const day = '2026-03-08', next = '2026-03-09';
    final lo = DateTime.parse(day).millisecondsSinceEpoch ~/ 1000;
    final hi = DateTime.parse(next).millisecondsSinceEpoch ~/ 1000;
    for (final at in [lo - 1, lo, hi - 1, hi]) {
      await db.insert('samples', {'ts': at, 'ts_ms': at * 1000});
      await session('workout-$at', at);
    }
    await db.insert('device_coverage', {
      'device_id': 'band',
      'signal': 'hr',
      'start_ts': lo - 60,
      'end_ts': hi + 60,
    });
    for (final (date, key, ts) in [
      (day, 'steps', lo),
      (day, 'other', lo + 1),
      (next, 'steps', hi),
    ]) {
      await db.insert('observation', {
        'device_id': 'band',
        'date': date,
        'ts_ms': ts * 1000,
        'source_kind': 'wearable',
        'key': key,
        'value': 100,
        'attribution': 'fixture',
      });
    }
    for (final date in [day, next]) {
      await db.insert('day_result', {
        'day_id': date,
        'algo_version': 100,
        'computed_at': 1,
        'finalized': 1,
        'payload_json': '{}',
      });
      await db.insert('journal', {
        'date': date,
        'updated_at': 1,
        'note': 'local',
        'tags_json': '[]',
      });
    }
    final identity = await LocalDb.storeIdentity();
    final pin = jsonEncode({'day': next, 'value': 42});
    await LocalDb.setCursor(LocalDb.kFrozenHeadlineCursor, pin);
    await LocalDb.clearDerivedDays({day});
    expect((await db.query('day_result')).single['day_id'], next);
    expect(await db.query('journal'), hasLength(2));
    expect(await db.query('samples'), hasLength(4));
    expect(await LocalDb.storeIdentity(), identity);
    final count = await LocalDb.deleteDays({day});
    expect(count, greaterThan(0));
    expect(await LocalDb.storeIdentity(), isNot(identity));
    expect((await db.query('samples', orderBy: 'ts')).map((r) => r['ts']), [
      lo - 1,
      hi,
    ]);
    expect((await db.query('journal')).single['date'], next);
    expect(
      (await db.query(
        'device_coverage',
        orderBy: 'start_ts',
      )).map((r) => (r['start_ts'], r['end_ts'])),
      [(lo - 60, lo), (hi, hi + 60)],
    );
    expect(
      (await db.query('workout_route')).map((r) => r['session_id']),
      unorderedEquals(['workout-${lo - 1}', 'workout-$hi']),
    );
    expect(
      (await db.query(
        'observation',
        orderBy: 'ts_ms',
      )).map((r) => (r['date'], r['key'])),
      [(day, 'other'), (next, 'steps')],
    );
    final windows = await db.query(
      'compute_freshness',
      where: 'key=?',
      whereArgs: [LocalDb.kRedriveExcludedKey],
    );
    expect(jsonDecode(windows.single['payload_json'] as String), [
      [lo, hi],
    ]);
    expect(await LocalDb.getCursor(LocalDb.kFrozenHeadlineCursor), pin);
    await LocalDb.deleteDays({next});
    expect(await LocalDb.getCursor(LocalDb.kFrozenHeadlineCursor), isNull);
  });

  for (final fail in [false, true]) {
    test(
      'wipe_waits_for_reader_and_commit_then_releases_both fail=$fail',
      () async {
        await session('old', 10000);
        await db.insert('decoded_onehz', {
          'device_id': '',
          'ts_ms': 10000000,
          'rec_ts': 10000,
          'counter': 1,
          'hr': 70,
        });
        expect(await db.query('input_rev'), isNotEmpty);
        expect(await db.query('session_ceiling_rev'), isNotEmpty);
        if (fail) {
          await db.execute(
            """CREATE TRIGGER abort_wipe BEFORE DELETE ON sessions
          BEGIN SELECT RAISE(ABORT, 'injected failure'); END""",
          );
        }
        final generation = LocalDb.storeGeneration;
        final id = await LocalDb.storeIdentity();
        final hasReader = Completer<void>(), hasWriter = Completer<void>();
        final releaseReader = Completer<void>(),
            releaseWriter = Completer<void>();
        final reader = LocalDb.withReadExecutor((x) async {
          hasReader.complete();
          await releaseReader.future;
        });
        await hasReader.future;
        final writer = LocalDb.storeWrite((txn) async {
          hasWriter.complete();
          await releaseWriter.future;
          await txn.insert('journal', {
            'date': '2026-01-02',
            'tags_json': '[]',
            'note': 'writer',
            'updated_at': 1,
          });
        }, generation: generation);
        await hasWriter.future;
        var finished = false;
        final wiping = LocalDb.wipeAll().whenComplete(() => finished = true);
        final check = expectLater(
          wiping,
          fail ? throwsA(isA<DatabaseException>()) : completion(greaterThan(0)),
        );
        var readAgain = false;
        final after = LocalDb.withReadExecutor((x) async {
          readAgain = true;
          return x.query('journal');
        });
        try {
          await Future<void>.delayed(Duration.zero);
          expect((finished, readAgain), (false, false));
          releaseReader.complete();
          await reader;
          await Future<void>.delayed(Duration.zero);
          expect((finished, readAgain), (false, false));
          expect(LocalDb.storeGeneration, generation);
        } finally {
          if (!releaseReader.isCompleted) releaseReader.complete();
          releaseWriter.complete();
        }
        await writer;
        await check;
        expect(await after, hasLength(fail ? 1 : 0));
        expect(LocalDb.storeGeneration, generation + (fail ? 0 : 1));
        expect(await LocalDb.storeIdentity(), fail ? equals(id) : isNot(id));
        expect((await db.query('build_line')).single['line'], 'rebuild');
        for (final t in [
          'sessions',
          'input_rev',
          'session_ceiling_rev',
          'decoded_onehz',
        ]) {
          expect(await db.query(t), fail ? isNotEmpty : isEmpty, reason: t);
        }
        await LocalDb.storeWrite(
          (txn) => txn.insert('samples', {'ts': 1, 'ts_ms': 1000}),
          generation: LocalDb.storeGeneration,
        );
        expect(
          await LocalDb.withReadExecutor((x) => x.query('samples')),
          hasLength(1),
        );
        if (fail) {
          await db.execute('DROP TRIGGER abort_wipe');
          await LocalDb.wipeAll();
          expect(LocalDb.storeGeneration, generation + 1);
        }
      },
    );
  }
}
