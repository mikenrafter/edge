import 'dart:async';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:openstrap_edge/app_owners.dart';
import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/data/transaction_hooks.dart';
import 'package:openstrap_edge/store/store_gate.dart';
import 'package:openstrap_edge/store/core/numbers.dart';
import 'package:openstrap_edge/store/core/store_state.dart';
import 'package:openstrap_edge/store/core/transaction_scope.dart';
import 'package:openstrap_edge/sync/reset_gate.dart';
import 'support/reserve_before_first_await.dart';

void main() {
  late Directory dir;
  late String path;
  late AppOwners owners;
  final gate = StoreGate();
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('store-gate-');
    await databaseFactory.setDatabasesPath(dir.path);
    LocalDb.dbName = 'fixture.sqlite';
    path = p.join(dir.path, LocalDb.dbName);
    owners = buildOwners();
    LocalDb.lastRebuild = null;
  });
  tearDown(() async {
    await LocalDb.close();
    await owners.close();
    await dir.delete(recursive: true);
  });

  Future<void> fixture(
    int version, {
    String? line,
    int algo = 0,
    bool pilot = false,
  }) async {
    final db = await openDatabase(path, singleInstance: false);
    await db.setVersion(version);
    if (pilot) await db.execute('CREATE TABLE wake_meta (id INTEGER)');
    if (line != null) {
      await db.execute(
        'CREATE TABLE build_line (line TEXT, main_schema INTEGER, main_algo INTEGER, our_algo INTEGER)',
      );
      await db.insert('build_line', {
        'line': line,
        'main_schema': 66,
        'main_algo': 158,
        'our_algo': algo,
      });
    }
    await db.close();
  }

  for (final shape in ['pilot', 'unknown', 'unknown-current', 'newer', 'newer-algo']) {
    test(
      'D2 $shape refusal preserves file and siblings without quarantine',
      () async {
        await fixture(
          shape == 'pilot'
              ? 96
              : shape == 'unknown'
              ? 67
              : 97,
          line: shape.startsWith('newer') ? 'rebuild' : null,
          algo: shape == 'newer-algo' ? 160 : 159,
          pilot: shape == 'pilot',
        );
        if (shape == 'newer') {
          final db = await openDatabase(path, singleInstance: false);
          await db.setVersion(98);
          await db.close();
        }
        final before = File(path).readAsBytesSync();
        final state = await gate.open();
        expect(state, isNot(isA<StoreOpen>()));
        await expectLater(LocalDb.instance, throwsA(isA<StoreRefused>()));
        expect(
          await gate.run((_) async => 1, generation: LocalDb.storeGeneration),
          isA<StoreWriteRefused>(),
        );
        expect(File(path).readAsBytesSync(), before);
        expect(LocalDb.lastRebuild, isNull);
        expect(
          dir.listSync().where((f) => f.path.contains('unopenable')),
          isEmpty,
        );
      },
    );
  }
  test('D2 newer own build takes priority over its newer main metadata', () async {
    await fixture(98,line:'rebuild',algo:160);
    final db=await openDatabase(path,singleInstance:false);
    await db.update('build_line',{'main_schema':67,'main_algo':161});
    await db.close();
    expect(await gate.open(),isA<StoreNewerThanApp>());
    expect(LocalDb.lastRebuild,isNull);
  });
  for (final reset in [false,true]) {
    test('S1 cold reopen after reset=$reset preserves fresh writes', () async {
      expect(await gate.open(),isA<StoreOpen>());
      final db=await LocalDb.instance;
      if(reset) await LocalDb.wipeAll();
      await db.insert('sync_cursor',{'name':'after-reset','value':'42','updated_at':1});
      await LocalDb.close();
      expect(await gate.open(),isA<StoreOpen>());
      expect(await LocalDb.getCursorInt('after-reset'),42);
      expect(await (await LocalDb.instance).query('build_line'),hasLength(1));
    });
  }
  for(final (version,changed) in [(66,false),(66,true),(67,false),(67,true)]) {
    test('S3 unmarked schema$version changed day_result=$changed stays untouched', () async {
      final db=await openDatabase(path,singleInstance:false);
      await db.setVersion(version);
      await db.execute('CREATE TABLE day_result (day_id TEXT, ${changed?"algorithm":"algo_version"} INTEGER)');
      await db.execute("INSERT INTO day_result VALUES ('2026-12-27',159)");
      await db.close();
      final before=File(path).readAsBytesSync();
      expect(await gate.open(),isA<StoreUnknown>());
      expect(LocalDb.lastRebuild,isNull);
      expect(File(path).readAsBytesSync(),before);
    });
  }
  test('S3 incompatible day metadata types refuse without quarantine', () async {
    final db=await openDatabase(path,singleInstance:false);
    await db.setVersion(66);
    await db.execute('CREATE TABLE day_result (algo_version TEXT)');
    await db.insert('day_result',{'algo_version':'future-layout'});
    await db.close();
    final before=File(path).readAsBytesSync();
    expect(await gate.open(),isA<StoreUnknown>());
    expect(LocalDb.lastRebuild,isNull);
    expect(File(path).readAsBytesSync(),before);
  });
  test('D2 a new file gets our schema and build-line marker', () async {
    expect(await gate.open(), isA<StoreOpen>());
    final db = await LocalDb.instance;
    expect(await db.getVersion(), kStoreSchemaVersion);
    expect(await db.query('build_line'), [
      {'line': 'rebuild', 'main_schema': 66, 'main_algo': 158, 'our_algo': 159},
    ]);
  });
  test(
    'D2 nested own write fails before its first await and rolls back',
    () async {
      await gate.open();
      final generation = LocalDb.storeGeneration;
      await expectLater(
        gate.write((txn) async {
          await txn.insert('sync_cursor', {
            'name': 'nested',
            'value': 'bad',
            'updated_at': 1,
          });
          return gate.write((_) async => 1, generation: generation);
        }, generation: generation),
        throwsStateError,
      );
      expect(
        await (await LocalDb.instance).query(
          'sync_cursor',
          where: 'name = ?',
          whereArgs: ['nested'],
        ),
        isEmpty,
      );
    },
  );
  test('D2 main transaction rejects StoreGate reentry immediately', () async {
    final db = await LocalDb.instance;
    await expectLater(
      db
          .scopedTransaction((txn) async {
            return gate.write(
              (_) async => 1,
              generation: LocalDb.storeGeneration,
            );
          })
          .timeout(const Duration(seconds: 1)),
      throwsStateError,
    );
  });
  test('t_19_d2 reserve_before_first_await', () async {
    await gate.open();
    final generation = LocalDb.storeGeneration;
    await reserveBeforeFirstAwait(
      <T>(body) => gate.write((_) => body(), generation: generation),
    );
  });
  test('D2 reset refuses an old generation without executing body', () async {
    await gate.open();
    final generation = LocalDb.storeGeneration;
    ResetGate.enter();
    try {
      await expectLater(
        gate.write((_) async => fail('stale body'), generation: generation),
        throwsStateError,
      );
    } finally {
      ResetGate.leave();
    }
  });
  test(
    'D2 sealed adapter distinguishes failures and missing named hooks',
    () async {
      await gate.open();
      final generation = LocalDb.storeGeneration;
      expect(
        await gate.run((_) async => 42, generation: generation),
        isA<StoreWriteDone<int>>(),
      );
      expect(
        await gate.run(
          (_) async => throw StateError('bad'),
          generation: generation,
        ),
        isA<StoreWriteFailed>(),
      );
      expect(
        await gate.run(
          (_) async => throw const MissingTransactionHook('dayStored'),
          generation: generation,
        ),
        isA<StoreWriteMissingHook>(),
      );
    },
  );
  test('D2 preflight waits for a concurrent main writer', () async {
    await gate.open();
    final entered = Completer<void>(), release = Completer<void>();
    final writer = gate.write((txn) async {
      await txn.insert('sync_cursor', {
        'name': 'concurrent',
        'value': 'committed',
        'updated_at': 1,
      });
      entered.complete();
      await release.future;
    }, generation: LocalDb.storeGeneration);
    await entered.future;
    var copied = false;
    final check = LocalDb.inspectStore(
      path,
      afterCopy: (_) async {
        copied = true;
      },
    );
    await Future<void>.delayed(const Duration(milliseconds: 5));
    expect(copied, isFalse);
    release.complete();
    await writer;
    expect(await check, isNull);
    expect(copied, isTrue);
    expect(
      (await (await LocalDb.instance).query(
        'sync_cursor',
        where: 'name = ?',
        whereArgs: ['concurrent'],
      )).single['value'],
      'committed',
    );
  });
  test('D2 a source changed while copying is refused', () async {
    await fixture(97, line: 'rebuild', algo: 159);
    final external = await openDatabase(path, singleInstance: false);
    var changed = false;
    try {
      await expectLater(
        LocalDb.inspectStore(
          path,
          afterCopy: (_) async {
            if (!changed) {
              changed = true;
              await external.update('build_line', {'our_algo': 160});
            }
          },
        ),
        throwsA(isA<StoreRefused>()),
      );
    } finally {
      await external.close();
    }
    expect(LocalDb.lastRebuild, isNull);
  });
  test('D2 refused download commit cannot acknowledge', () async {
    await fixture(96, pilot: true);
    var ack = false;
    Future<void> download() async {
      await LocalDb.commitSyncBatch([], []);
      ack = true;
    }

    await expectLater(download(), throwsA(isA<StoreRefused>()));
    expect(ack, isFalse);
  });
}
