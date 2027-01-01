import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/data/main_upgrade.dart';
import 'package:openstrap_edge/store/core/numbers.dart';
import 'package:openstrap_edge/store/core/schema_upgrade.dart';
import 'package:openstrap_edge/store/core/store_state.dart';
import 'package:openstrap_edge/store/store_gate.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const _future = MainNumbers(
  mergeBase: 'synthetic', sharedSchema: 66, sharedAlgo: 158,
  schema: [NumberMapping(67, 98), NumberMapping(68, 100)],
  algo: [NumberMapping(159, 165), NumberMapping(160, 166), NumberMapping(161, 167)],
);
const _steps = [SchemaStep(97), SchemaStep(98, main: 67),
  SchemaStep(99), SchemaStep(100, main: 68)];
const _tables = ['day_result', 'metric_series_version', 'day_checkpoint',
  'sleep_session_candidates', 'wake_day_features', 'compute_jobs'];

class _StopUpdate implements DatabaseExecutor {
  _StopUpdate(this.delegate);
  final DatabaseExecutor delegate;
  @override
  Future<List<Map<String, Object?>>> rawQuery(String sql, [List<Object?>? args]) =>
      delegate.rawQuery(sql, args);
  @override
  Future<int> rawUpdate(String sql, [List<Object?>? args]) async {
    await delegate.rawUpdate(sql, args);
    throw StateError('stopped after first remap write');
  }
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late Directory dir;
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
  });
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('main-upgrade-');
    await databaseFactory.setDatabasesPath(dir.path);
    LocalDb.dbName = 'sparse.sqlite';
    LocalDb.lastRebuild = null;
  });
  tearDown(() async {
    await LocalDb.close();
    await dir.delete(recursive: true);
  });

  Future<Database> seed(String name, {List<int> versions = const [158,159,160,161]}) async {
    await LocalDb.close();
    LocalDb.dbName = name;
    final db = await LocalDb.instance;
    await db.execute('DROP TABLE build_line');
    for (final version in versions) {
      final artifact = {'day_id':'same', 'algo_version':version,
        'payload_json':'opaque-$version', 'computed_at':version};
      await db.insert('day_result',artifact);
      await db.insert('metric_series_version',{'date':'day-$version',
        'algo_version':version,'source':'source-$version'});
      await db.insert('day_checkpoint',{'day_id':'same','algo_version':version,
        'fmt':1,'ctx_sig':'ctx-$version','cp_rec_ts':version,
        'rev_vec':Uint8List.fromList([version & 255,0,255]),
        'state':Uint8List.fromList([0,version & 255,255]),
        'night_ref':'night-$version','computed_at':version});
      for (final table in ['sleep_session_candidates','wake_day_features']) {
        await db.insert(table,artifact);
      }
      await db.insert('compute_jobs',{'id':'job-$version','type':'derive',
        'scope':'same','state':'queued','created_at':version,'updated_at':version,
        'algo_version':version,'reason':'original-$version'});
    }
    await db.insert('compute_jobs',{'id':'pending','type':'derive','scope':'same',
      'state':'queued','created_at':1,'updated_at':1,'algo_version':null});
    await db.setVersion(68);
    return db;
  }

  Future<List<List<Map<String,Object?>>>> rows(Database db) async => [
    for (final table in _tables)
      await db.query(table,orderBy:switch(table) {
        'metric_series_version' => 'date', 'compute_jobs' => 'id',
        _ => 'day_id,algo_version',
      }),
  ];

  Future<void> publish(DatabaseExecutor db) async {
    await db.execute('CREATE TABLE IF NOT EXISTS build_line (line TEXT PRIMARY KEY, '
        'main_schema INTEGER, main_algo INTEGER, our_algo INTEGER)');
    await db.insert('build_line', {'line':'rebuild','main_schema':68,
      'main_algo':161,'our_algo':168}, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<void> takeover(Database db, {String? stop, MainNumbers numbers = _future}) async {
    final stored = await db.getVersion();
    await db.transaction((txn) async {
        final plan = await SchemaUpgrade.prepare(txn, stored: stored,
            steps:_steps, numbers:numbers);
        await txn.execute('CREATE TABLE IF NOT EXISTS own_steps (version INTEGER PRIMARY KEY)');
        for (final version in plan.pending) {
          await txn.insert('own_steps', {'version':version});
        }
        if (stop == 'steps') throw StateError('stopped after schema steps');
        await plan.remap(stop == 'remap' ? _StopUpdate(txn) : txn);
        await publish(txn);
        await txn.execute('PRAGMA user_version=100');
      });
  }

  test('main 68 selects only 97 and 99; owned 97 uses our axis', () {
    expect(schemaStepsToRun(stored:68, fromMain:true, steps:_steps), [97,99]);
    expect(schemaStepsToRun(stored:97, fromMain:false, steps:_steps), [98,99,100]);
  });

  test('both relative step orders reach identical additive tables', () async {
    Future<List<Object?>> order(bool mainFirst) async {
      final db = await openDatabase(p.join(dir.path, '$mainFirst.sqlite'), singleInstance:false);
      await db.execute('CREATE TABLE evidence (id INTEGER)');
      Future<void> step(int n) => db.execute(switch(n) {
        97 => 'ALTER TABLE evidence ADD COLUMN own_a TEXT',
        98 => 'ALTER TABLE evidence ADD COLUMN main_a TEXT',
        99 => 'CREATE TABLE own_aux (id INTEGER)',
        _ => 'CREATE TABLE main_aux (id INTEGER)',
      });
      for (final n in mainFirst ? [98,100] : [97]) { await step(n); }
      for (final n in schemaStepsToRun(stored:mainFirst?68:97,
          fromMain:mainFirst, steps:_steps)) { await step(n); }
      final columns = (await db.rawQuery('PRAGMA table_info(evidence)'))
          .map((r) => r['name']).toList()..sort((a,b) => '$a'.compareTo('$b'));
      final names = await db.rawQuery("SELECT name FROM sqlite_master WHERE type='table' ORDER BY name");
      await db.close();
      return [columns,names];
    }
    expect(await order(true), await order(false));
  });

  test('all six algorithm columns remap once and preserve opaque payloads', () async {
    final db = await seed('all.sqlite');
    addTearDown(db.close);
    final original = await rows(db);
    await takeover(db);
    expect(await rows(db), [for (final table in original)
      [for (final row in table) {...row, 'algo_version': switch(row['algo_version']) {
        159 => 165, 160 => 166, 161 => 167, _ => row['algo_version'],
      }}]]);
    expect((await db.query('compute_jobs',where:'id=?',whereArgs:['pending'])).single['algo_version'],isNull);
    final before = await rows(db);
    await takeover(db);
    expect(await rows(db),before);
    expect(await db.getVersion(),100);
  });

  test('highest-first mapping preserves adjacent same-day identities', () async {
    const collision = MainNumbers(mergeBase:'synthetic',sharedSchema:66,sharedAlgo:158,
      schema:[],algo:[NumberMapping(159,160),NumberMapping(160,161)]);
    final db = await seed('collision.sqlite',versions:[159,160]);
    addTearDown(db.close);
    // Schema folded at66 in this synthetic mapping.
    await db.setVersion(66);
    await takeover(db,numbers:collision);
    expect(await db.rawQuery('SELECT algo_version,payload_json FROM day_result ORDER BY algo_version'),
      [{'algo_version':160,'payload_json':'opaque-159'},{'algo_version':161,'payload_json':'opaque-160'}]);
  });

  test('stopping after steps or during remap rolls back lineage and version', () async {
    for (final stop in ['steps','remap']) {
      final db = await seed('$stop.sqlite');
      final before = await rows(db);
      await expectLater(takeover(db,stop:stop),throwsStateError);
      final path = db.path;
      await db.close();
      final reopened = await openDatabase(path,singleInstance:false);
      expect(await reopened.getVersion(),68);
      expect(await rows(reopened),before);
      expect(await reopened.rawQuery("SELECT name FROM sqlite_master WHERE name IN ('build_line','own_steps')"),isEmpty);
      await takeover(reopened);
      expect(await reopened.getVersion(),100);
      await reopened.close();
    }
  });

  test('an unfolded main identity refuses before any schema write', () async {
    final db = await seed('unknown.sqlite',versions:[162]);
    addTearDown(db.close);
    final before = await rows(db);
    await expectLater(takeover(db),throwsA(isA<StoreRefused>()));
    expect(await rows(db),before);
    expect(await db.getVersion(),68);
    expect(await db.rawQuery("SELECT name FROM sqlite_master WHERE name IN ('build_line','own_steps')"),isEmpty);
  });

  // A newer main build can persist a feature before it publishes day_result.
  // DELETE mode makes even a premature writer configuration visible on disk.
  Future<File> mainFile(String name, {String? newerTable}) async {
    final db = await seed(name, versions: [158]);
    final file = File(db.path);
    await db.setVersion(kFoldedMainSchema);
    if (newerTable != null) {
      expect(await db.update(newerTable, {'algo_version': kFoldedMainAlgo + 1},
          where: 'algo_version = 158'), 1);
    }
    await db.rawQuery('PRAGMA journal_mode=DELETE');
    await LocalDb.close();
    return file;
  }

  // Main's own numbers 159 to 164, where ours 159 and 164 mean something else.
  for (final (version, stored, opened) in [
    (66, [158, 159, 160, 161, 162], [158, 160, 161, 162, 163]),
    (67, [158, 159, 160, 161, 162, 163, 164], [158, 160, 161, 162, 163, 165, 166]),
    (97, [158, 159, 164], [158, 159, 164]),
  ]) {
    final main = version != 97;
    test('fold opens ${main ? "main" : "S11"} $version twice without aliasing 159', () async {
      final db = await seed('fold.sqlite', versions: stored);
      await db.insert('sessions', {'id': 'kept', 'start_ts': 1, 'end_ts': 2,
        'type': 'run', 'status': 'done', 'created_at': 1,
        if (version == 67) 'pauses_json': '[[1,2]]'});
      // The column came with main's step 67.
      if (version != 67) await db.execute('ALTER TABLE sessions DROP COLUMN pauses_json');
      await db.setVersion(version);
      if (!main) {
        await db.execute('CREATE TABLE build_line (line TEXT PRIMARY KEY, '
            'main_schema INTEGER, main_algo INTEGER, our_algo INTEGER)');
        await db.execute("INSERT INTO build_line VALUES ('rebuild',66,162,164)");
      }
      for (var pass = 0; pass < 2; pass++) {
        await LocalDb.close();
        expect(await StoreGate().open(), isA<StoreOpen>());
        final live = await LocalDb.instance;
        expect(await live.getVersion(), 99);
        expect((await live.query('build_line')).single, {
          'line': 'rebuild', 'main_schema': 67, 'main_algo': 164, 'our_algo': 167,
        });
        for (final table in _tables) {
          final rows = await live.query(table, where: 'algo_version IS NOT NULL',
              orderBy: 'algo_version');
          expect(rows.map((row) => row['algo_version']), opened, reason: table);
        }
        expect((await live.query('sessions')).single['pauses_json'],
            version == 67 ? '[[1,2]]' : isNull);
        expect((await live.query('day_result', where: 'algo_version = ?',
            whereArgs: [main ? 160 : 159])).single['payload_json'], 'opaque-159');
        expect(LocalDb.lastRebuild, isNull);
      }
    });
  }

  test('main 66 with shared identities and an unassigned job opens', () async {
    await mainFile('known.sqlite');
    expect(await StoreGate().open(), isA<StoreOpen>());
    final db = await LocalDb.instance;
    expect((await db.query('day_result')).single['algo_version'], 158);
    expect(await db.getVersion(), LocalDb.schemaVersion);
    expect(LocalDb.lastRebuild, isNull);
  });

  for (final table in _tables) {
    test('unfolded $table alone refuses before WAL configuration', () async {
      final live = await mainFile('live.sqlite', newerTable: table);
      final before = await live.readAsBytes();
      expect(before.sublist(18, 20), [1, 1]);
      expect(await StoreGate().open(), isA<StoreUnknown>());
      expect(LocalDb.lastRebuild, isNull);
      final after = await live.readAsBytes();
      expect(after.sublist(18, 20), [1, 1]);
      expect(after, before);
    });

    test('unfolded $table alone refuses before a restore note or move', () async {
      final copy = await mainFile('copy.sqlite', newerTable: table);
      LocalDb.dbName = 'live.sqlite';
      final live = File((await LocalDb.instance).path);
      await LocalDb.close();
      final before = await live.readAsBytes();
      final steps = <String>[];
      await expectLater(
        StoreGate().restoreCopy(copy.path,
            freeBytes: () async => 1 << 30,
            afterStep: (step) async { steps.add(step); }),
        throwsA(isA<StoreRefused>().having((e) => e.state, 'state', isA<StoreUnknown>())),
      );
      expect(steps, ['room', 'staged']);
      expect(await live.readAsBytes(), before);
      expect(File('${live.path}.restore-note').existsSync(), isFalse);
      expect(dir.listSync().where((f) => f.path.contains('.newer-')), isEmpty);
      expect(LocalDb.lastRebuild, isNull);
    });
  }

  test('t_15_d3 same_number_sparse_shape repairs twice without loss', () async {
    await LocalDb.instance;
    await LocalDb.close();
    final raw = await openDatabase(p.join(dir.path,LocalDb.dbName));
    await raw.execute('DROP TABLE sync_cursor');
    await raw.execute('CREATE TABLE sync_cursor (name TEXT PRIMARY KEY,value TEXT)');
    await raw.insert('sync_cursor',{'name':'preserve','value':'legacy'});
    await raw.close();
    for (var i=0;i<2;i++) {
      expect(await LocalDb.getCursor('preserve'),'legacy');
      final db = await LocalDb.instance;
      final cursor = (await db.query('sync_cursor', where: 'name = ?',
          whereArgs: ['preserve'])).single;
      expect(cursor['updated_at'], isA<int>());
      expect(await db.getVersion(),LocalDb.schemaVersion);
      expect(LocalDb.lastRebuild,isNull);
      await LocalDb.close();
    }
  });
}
