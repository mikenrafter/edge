import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/store/core/open_file.dart' show markBuildLine;
import 'package:openstrap_edge/store/core/store_state.dart';
import 'package:openstrap_edge/store/store_gate.dart';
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

class _UnavailableFile implements File {
  _UnavailableFile(this.path, this.failure);
  @override
  final String path;
  final FileSystemException failure;
  @override
  Future<bool> exists() async => throw failure;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late Directory dir;
  late String path;
  void Function(SqfliteLoggerInvokeEvent)? observe;
  setUpAll(() {
    sqfliteFfiInit();
    // ignore: experimental_member_use
    databaseFactory = SqfliteDatabaseFactoryLogger(
      databaseFactoryFfi,
      options: SqfliteLoggerOptions(
        type: SqfliteDatabaseFactoryLoggerType.invoke,
        log: (e) {
          if (e is SqfliteLoggerInvokeEvent) observe?.call(e);
        },
      ),
    );
  });
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('judge-');
    await databaseFactoryFfi.setDatabasesPath(dir.path);
    LocalDb.dbName = 'fixture.sqlite';
    path = p.join(dir.path, LocalDb.dbName);
    LocalDb.lastRebuild = null;
  });
  tearDown(() async {
    observe = null;
    await LocalDb.close();
    await dir.delete(recursive: true);
  });

  Future<void> fixture({
    bool wal = false,
    bool shm = false,
    bool large = false,
  }) async {
    final db = await openDatabase(path, singleInstance: false);
    final pages = <String, Uint8List>{};
    try {
      await db.rawQuery('PRAGMA journal_mode=WAL');
      await db.setVersion(LocalDb.schemaVersion);
      if (large) {
        await db.execute('CREATE TABLE payload (bytes BLOB)');
        await db.execute('INSERT INTO payload VALUES (zeroblob(157286400))');
      }
      if (wal) {
        await markBuildLine(db);
        await db.rawQuery('PRAGMA wal_checkpoint(TRUNCATE)');
        await db.setVersion(LocalDb.schemaVersion + 1);
        // Preserve a committed, uncheckpointed WAL across writer close.
        for (final suffix in ['', '-wal', if (shm) '-shm']) {
          pages[suffix] = await File('$path$suffix').readAsBytes();
        }
        expect(ByteData.sublistView(pages['']!).getUint32(60), LocalDb.schemaVersion);
        expect(pages['-wal'], isNotEmpty);
      }
    } finally {
      await db.close();
    }
    for (final entry in pages.entries) {
      await File('$path${entry.key}').writeAsBytes(entry.value);
    }
    expect(File('$path-wal').existsSync(), wal);
    expect(File('$path-shm').existsSync(), shm);
  }

  for (final (wal, shm) in [(true, true), (true, false), (false, false)]) {
    test('judge preserves committed pages with wal=$wal shm=$shm', () async {
      await fixture(wal: wal, shm: shm);
      final main = await File(path).readAsBytes();
      final log = File('$path-wal');
      final before = wal ? await log.readAsBytes() : null;
      // Only the WAL knows this marked file needs a newer build.
      expect(
        await LocalDb.inspectStore(path),
        wal ? isA<StoreNewerThanApp>() : isA<StoreUnknown>(),
      );
      expect(await File(path).readAsBytes(), main);
      if (before != null) {
        expect(await log.readAsBytes(), before);
      } else if (await log.exists()) {
        expect(await log.length(), 0);
      }
      expect(LocalDb.lastRebuild, isNull);
    });
  }

  test('judgment sees only committed versions during a WAL write', () async {
    await fixture();
    final writer = await openDatabase(path, singleInstance: false);
    try {
      await writer.execute('BEGIN IMMEDIATE');
      await writer.execute('PRAGMA user_version=66');
      expect(await LocalDb.inspectStore(path), isA<StoreUnknown>());
      await writer.execute('COMMIT');
      expect(await LocalDb.inspectStore(path), isNull);
    } finally {
      await writer.close();
    }
  });

  test(
    'one read-only deferred snapshot in place, closed after refusal',
    () async {
      await fixture();
      final calls = <SqfliteLoggerInvokeEvent>[];
      observe = calls.add;
      expect(await LocalDb.inspectStore(path), isA<StoreUnknown>());
      final open =
          calls.singleWhere((e) => e.method == 'openDatabase').arguments as Map;
      expect(open['path'], path);
      expect(open['readOnly'], isTrue);
      expect(open['singleInstance'], isFalse);
      expect(
        calls
            .where((e) => ['query', 'execute'].contains(e.method))
            .map((e) => (e.arguments as Map)['sql']),
        [';BEGIN', contains('sqlite_master'), 'PRAGMA user_version', ';COMMIT'],
      );
      expect(calls.last.method, 'closeDatabase');
    },
  );

  for (final code in [5, 6, 10, 13, 14, 10 | (3 << 8), 11, 26]) {
    test('SQLite $code escapes judgment and closes the reader', () async {
      await fixture();
      final error = _Failure(code);
      final calls = <String>[];
      observe = (e) {
        if (e.method == 'query') throw error;
        if (e.method == 'execute') {
          calls.add((e.arguments as Map)['sql'] as String);
        }
        if (e.method == 'closeDatabase') calls.add('close');
      };
      await expectLater(LocalDb.inspectStore(path), throwsA(same(error)));
      expect(LocalDb.isTransientOpenError(error), code != 11 && code != 26);
      expect(calls, [';BEGIN', ';ROLLBACK', 'close']);
    });
  }

  test(
    'open sweeps abandoned snapshots and leaves unrelated files alone',
    () async {
      await fixture();
      final abandoned = await dir.createTemp('store-preflight-');
      await File(p.join(abandoned.path, 'snapshot.sqlite')).create();
      final unrelated = await dir.createTemp('other-');
      final link = await Link(
        p.join(dir.path, 'store-preflight-link'),
      ).create(unrelated.path);
      final state = await IOOverrides.runZoned(
        () => StoreGate().open(),
        getSystemTempDirectory: () => dir,
      );
      expect(state, isA<StoreUnknown>());
      expect(
        dir
            .listSync(followLinks: false)
            .whereType<Directory>()
            .where((d) => p.basename(d.path).startsWith('store-preflight-')),
        isEmpty,
      );
      expect(unrelated.existsSync(), isTrue);
      expect(link.existsSync(), isTrue);
      final later = await dir.createTemp('store-preflight-later-');
      await IOOverrides.runZoned(
        () => StoreGate().open(),
        getSystemTempDirectory: () => dir,
      );
      expect(later.existsSync(), isTrue, reason: 'sweep only once per process');
    },
  );

  test('an inaccessible temp directory cannot block judgment', () async {
    await fixture();
    final state = await IOOverrides.runZoned(
      () => StoreGate().open(),
      getSystemTempDirectory: () => throw const FileSystemException('no cache'),
    );
    expect(state, isA<StoreUnknown>());
  });

  test('transient restore recovery IO escapes without quarantine', () async {
    await fixture();
    final blocked = '$path.restoring-wal';
    final failure = FileSystemException('temporary sidecar IO failure', blocked);
    final outside = Zone.current;
    await expectLater(IOOverrides.runZoned(
      () => LocalDb.instance,
      createFile: (name) => name == blocked
          ? _UnavailableFile(name, failure) : outside.run(() => File(name)),
    ), throwsA(same(failure)));
    expect(LocalDb.lastRebuild, isNull);
  });

  test(
    'judge 150 MiB in under one second',
    () async {
      await fixture(large: true);
      expect(await File(path).length(), greaterThanOrEqualTo(150 << 20));
      final watch = Stopwatch()..start();
      final state = await LocalDb.inspectStore(path);
      watch.stop();
      expect(state, isA<StoreUnknown>());
      expect(watch.elapsed, lessThan(const Duration(seconds: 1)));
    },
    skip: Platform.environment['SKIP_STORE_PREFLIGHT_TIMING'] == '1',
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
