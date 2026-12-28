import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/store/core/store_state.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common/sqflite_logger.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _Failure extends DatabaseException {
  _Failure(this.code) : super('injected');
  final int code;
  @override
  int getResultCode() => code;
  @override
  Object? get result => null;
}

void main() {
  late Directory dir;
  late String path;
  void Function(SqfliteLoggerInvokeEvent)? observe;
  setUpAll(() {
    sqfliteFfiInit();
    // ignore: experimental_member_use
    databaseFactory = SqfliteDatabaseFactoryLogger(
      databaseFactoryFfiNoIsolate,
      options: SqfliteLoggerOptions(
        type: SqfliteDatabaseFactoryLoggerType.invoke,
        log: (event) {
          if (event is SqfliteLoggerInvokeEvent) observe?.call(event);
        },
      ),
    );
  });
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('hot-journal-');
    await databaseFactoryFfiNoIsolate.setDatabasesPath(dir.path);
    LocalDb.dbName = 'fixture.sqlite';
    path = p.join(dir.path, LocalDb.dbName);
    LocalDb.lastRebuild = null;
  });
  tearDown(() async {
    observe = null;
    await LocalDb.close();
    await dir.delete(recursive: true);
  });

  Future<void> fixture({int version = 97, bool hot = false}) async {
    final db = await LocalDb.instance;
    await db.execute(
      'CREATE TABLE evidence (id INTEGER PRIMARY KEY, value TEXT)',
    );
    for (var id = 0; id < 24; id++) {
      await db.insert('evidence', {'id': id, 'value': 'committed-$id'});
    }
    await db.setVersion(version);
    await LocalDb.close();
    if (!hot) return;
    // Spill an uncommitted transaction, then die without closing SQLite.
    // This leaves a real hot rollback journal, not an injected error code.
    final child = await Process.run('python3', [
      '-c',
      r'''
import os, sqlite3, sys
db = sqlite3.connect(sys.argv[1])
db.execute('PRAGMA journal_mode=DELETE')
db.execute('PRAGMA synchronous=FULL')
db.execute('PRAGMA cache_size=3')
db.execute('BEGIN IMMEDIATE')
db.execute('PRAGMA user_version=999')
db.execute('UPDATE evidence SET value=zeroblob(8192)')
os._exit(0)
''',
      path,
    ]);
    expect(child.exitCode, 0, reason: '${child.stderr}');
    expect(await File('$path-journal').length(), greaterThan(512));
    final reader = await openDatabase(
      path,
      readOnly: true,
      singleInstance: false,
    );
    try {
      await expectLater(
        reader.rawQuery('PRAGMA user_version'),
        throwsA(
          isA<DatabaseException>().having(
            (e) => e.getResultCode(),
            'code',
            776,
          ),
        ),
      );
    } finally {
      await reader.close();
    }
  }

  Future<void> committedRows(Database db, int version) async {
    expect(await db.getVersion(), version);
    expect(await db.query('evidence', orderBy: 'id'), [
      for (var id = 0; id < 24; id++) {'id': id, 'value': 'committed-$id'},
    ]);
    expect(
      (await db.rawQuery('PRAGMA integrity_check')).single.values.single,
      'ok',
    );
  }

  test('real hot journal on our store recovers before normal open', () async {
    await fixture(hot: true);
    final calls = <SqfliteLoggerInvokeEvent>[];
    observe = calls.add;
    expect(await LocalDb.inspectStore(path), isNull);
    final opens = calls
        .where((e) => e.method == 'openDatabase')
        .map((e) => e.arguments as Map)
        .toList();
    expect(opens.map((o) => o['readOnly'] == true), [true, false, true]);
    expect(opens[1]['singleInstance'], isFalse);
    expect(opens[1]['version'], isNull);
    expect(calls.where((e) => e.method == 'closeDatabase'), hasLength(3));
    observe = null;
    await committedRows(await LocalDb.instance, 97);
    expect(LocalDb.lastRebuild, isNull);
  });

  test(
    'real hot journal on newer store recovers then refuses with rows intact',
    () async {
      await fixture(version: 98, hot: true);
      expect(await LocalDb.inspectStore(path), isA<StoreNewerThanApp>());
      await expectLater(
        LocalDb.instance,
        throwsA(
          isA<StoreRefused>().having(
            (e) => e.state,
            'state',
            isA<StoreNewerThanApp>(),
          ),
        ),
      );
      final reader = await openDatabase(
        path,
        readOnly: true,
        singleInstance: false,
      );
      try {
        await committedRows(reader, 98);
      } finally {
        await reader.close();
      }
      expect(LocalDb.lastRebuild, isNull);
    },
  );

  test(
    'a second 776 escapes transiently after exactly one recovery open',
    () async {
      await fixture();
      final failure = _Failure(776);
      final opens = <Map>[];
      var closes = 0;
      observe = (e) {
        if (e.method == 'openDatabase') opens.add(e.arguments as Map);
        if (e.method == 'closeDatabase') closes++;
        if (e.method == 'query' &&
            '${(e.arguments as Map)['sql']}'.contains('sqlite_master')) {
          throw failure;
        }
      };
      await expectLater(LocalDb.inspectStore(path), throwsA(same(failure)));
      expect(LocalDb.isTransientOpenError(failure), isTrue);
      expect(opens.map((o) => o['readOnly'] == true), [true, false, true]);
      expect(closes, 3);
    },
  );

  for (final code in [8, 264, 11, 26]) {
    test('code $code never opens a private recovery writer', () async {
      await fixture();
      final failure = _Failure(code);
      final opens = <Map>[];
      observe = (e) {
        if (e.method == 'openDatabase') opens.add(e.arguments as Map);
        if (e.method == 'query') throw failure;
      };
      if (code == 11 || code == 26) {
        await expectLater(LocalDb.inspectStore(path), throwsA(same(failure)));
      } else {
        expect(await LocalDb.inspectStore(path), isA<StoreUnknown>());
      }
      expect(opens, hasLength(1));
      expect(opens.single['readOnly'], isTrue);
    });
  }
}
