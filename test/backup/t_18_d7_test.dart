import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/data/backup_extras.dart';
import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/store/store_gate.dart';
import 'package:sqflite_common/sqflite_logger.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'backup_support.dart';

void main() {
  late BackupEnv env;
  late Database db;
  late String path;
  setUpAll(() async => env = await BackupEnv.create('t_18_d7.sqlite'));
  tearDownAll(() => env.dispose());
  setUp(() async {
    await env.wipe();
    db = await LocalDb.instance;
    path = '${env.root.path}/incoming.sqlite';
    await deleteDatabase(path);
  });
  tearDown(() {
    LocalDb.debugBeforePageCommit = null;
    LocalDb.debugRowByRowMerge = false;
  });

  Future<String> source(String mode) async {
    final src = await openDatabase(path, singleInstance: false);
    try {
      if (mode == 'archive') {
        await src.execute(
          'CREATE TABLE raw_archive (hex TEXT PRIMARY KEY, '
          'counter INTEGER, packet_type INTEGER, rec_ts INTEGER, '
          'captured_at INTEGER, reason TEXT)',
        );
        await src.insert('raw_archive', {
          'hex': 'cafe',
          'packet_type': 1,
          'captured_at': 2,
          'reason': 'test',
        });
      } else {
        await src.execute(
          'CREATE TABLE events (hex TEXT, captured_at INTEGER)',
        );
        await src.insert('events', {'hex': 'cafe', 'captured_at': 2});
      }
      await src.execute(
        'CREATE TABLE metric_series '
        '(date TEXT, key TEXT, value REAL, PRIMARY KEY(date,key))',
      );
      await src.insert('metric_series', {
        'date': '2026-01-01',
        'key': 'rhr',
        'value': 55,
      });
    } finally {
      await src.close();
    }
    LocalDb.debugRowByRowMerge = mode == 'row';
    return mode == 'archive' ? LocalDb.rawArchiveTable : 'events';
  }

  Future<void> refused(int generation) async {
    var entered = false;
    await expectLater(
      StoreGate().write((tx) async {
        entered = true;
        await tx.insert('samples', {'ts': 1, 'ts_ms': 1000});
      }, generation: generation),
      throwsStateError,
    );
    expect(entered, isFalse);
  }

  group('t_18_d7', () {
    for (final mode in ['attached', 'row', 'archive']) {
      test('failed_paged_merge_invalidates_generation $mode', () async {
        // Catches: without the barrier, a foreground WAL reader can see page
        // one while page two holds the writer. A writer-only read always waits.
        await LocalDb.setForeground(true);
        addTearDown(() => LocalDb.setForeground(false));
        final table = await source(mode);
        final before = LocalDb.storeGeneration;
        final identity = await LocalDb.storeIdentity();
        final progress = RestoreProgress();
        final atSecond = Completer<void>(), release = Completer<void>();
        final finished = Completer<void>();
        Future<int> read() => LocalDb.withReadExecutor(
          (x) async {
            expect(x, isNot(same(db)), reason: 'must use the WAL reader');
            return (await x.query(table, limit: 1)).length;
          },
        );
        // Delay delivery, never the read lease. A held lease would block
        // retirement before the first page could start.
        final old = await read();
        final delivered = finished.future.then(
          (_) => before == LocalDb.storeGeneration ? Future.value(old) : read(),
        );
        final stamp = finished.future.then((_) => refused(before));
        var pages = 0;
        LocalDb.debugBeforePageCommit = (txn) async {
          if (++pages == 2) {
            atSecond.complete();
            await release.future;
            throw StateError('page two');
          }
        };
        final merge = LocalDb.importFromDbFile(path, progress: progress);
        final failed = expectLater(
          merge,
          throwsA(
            isA<StateError>().having((e) => e.message, 'error', 'page two'),
          ),
        );
        await Future.any([atSecond.future, failed]);
        final mid = LocalDb.storeGeneration;
        final committed = progress.committed;
        final queued = read();
        final bool blocked;
        try {
          blocked = await queued.then((_) => false).timeout(
            const Duration(milliseconds: 500),
            onTimeout: () => true,
          );
        } finally {
          release.complete();
        }
        await failed;
        finished.complete();
        await stamp;
        expect(await delivered, 1);
        expect(await queued, 1);
        expect(blocked, isTrue);
        expect(old, 0);
        expect(committed, isTrue);
        expect(LocalDb.storeGeneration, before + 1);
        expect(await LocalDb.storeIdentity(), isNot(identity));
        expect(await db.query('metric_series'), isEmpty);
        expect(mid, before + 1, reason: 'page one already committed');

        LocalDb.debugBeforePageCommit = null;
        await LocalDb.close();
        db = await LocalDb.instance;
        expect(await read(), 1);
        final retry = LocalDb.storeGeneration;
        await LocalDb.importFromDbFile(path);
        expect(LocalDb.storeGeneration, retry + 1);
        expect(await db.query('metric_series'), hasLength(1));
        await refused(before);
      });

      test('first rollback keeps generation and identity $mode', () async {
        final table = await source(mode);
        final before = LocalDb.storeGeneration;
        final identity = await LocalDb.storeIdentity();
        final progress = RestoreProgress();
        LocalDb.debugBeforePageCommit = (_) async =>
            throw StateError('rollback');
        await expectLater(
          LocalDb.importFromDbFile(path, progress: progress),
          throwsStateError,
        );
        expect(await db.query(table), isEmpty);
        expect(progress.committed, isFalse);
        expect(LocalDb.storeGeneration, before);
        expect(await LocalDb.storeIdentity(), identity);
        await StoreGate().write(
          (tx) => tx.insert('samples', {'ts': 1, 'ts_ms': 1000}),
          generation: before,
        );
      });
    }

    test(
      'source close observes the new generation even when it fails',
      () async {
        final table = await source('row');
        final before = LocalDb.storeGeneration;
        final progress = RestoreProgress();
        int? observed;
        final original = databaseFactory;
        // Report failure immediately after the real source connection closes.
        // ignore: experimental_member_use
        databaseFactory = SqfliteDatabaseFactoryLogger(
          databaseFactoryFfi,
          options: SqfliteLoggerOptions(
            type: SqfliteDatabaseFactoryLoggerType.all,
            log: (e) {
              if (e is SqfliteLoggerDatabaseCloseEvent &&
                  progress.committed &&
                  observed == null) {
                observed = LocalDb.storeGeneration;
                throw StateError('source close');
              }
            },
          ),
        );
        try {
          await expectLater(
            LocalDb.importFromDbFile(path, progress: progress),
            throwsA(
              isA<StateError>().having(
                (e) => e.message,
                'error',
                'source close',
              ),
            ),
          );
        } finally {
          databaseFactory = original;
        }
        await refused(before);
        expect(
          await LocalDb.withReadExecutor((x) => x.query(table)),
          hasLength(1),
        );
        expect(observed, before + 1);
        expect(LocalDb.storeGeneration, before + 1);
      },
    );

    test('checkpoint failure after commit cannot undo publication', () async {
      await source('attached');
      await db.execute(
        'CREATE TRIGGER reject_cleanup BEFORE DELETE ON day_checkpoint '
        "BEGIN SELECT RAISE(ABORT, 'checkpoint'); END",
      );
      final before = LocalDb.storeGeneration;
      final generations = <int>[];
      LocalDb.debugBeforePageCommit = (tx) async {
        generations.add(LocalDb.storeGeneration);
        // Rotation already cleared old checkpoints in this transaction.
        // Fail only the final cleanup of a checkpoint written during merge.
        if (generations.length == 1) {
          await tx.execute(
            "INSERT INTO day_checkpoint VALUES "
            "('2026-01-01', 1, 1, '', 1, X'00', X'00', NULL, 1)",
          );
        }
      };
      await expectLater(
        LocalDb.importFromDbFile(path),
        throwsA(isA<DatabaseException>()),
      );
      expect(await db.query('metric_series'), hasLength(1));
      await refused(before);
      expect(LocalDb.storeGeneration, before + 1);
      expect(generations, [before, before + 1]);
    });
  });
}
