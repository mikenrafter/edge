import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/compute/derivation_engine.dart';
import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/data/export_retention.dart';
import 'package:openstrap_edge/data/models.dart' show kGateDroppedReason;
import 'package:openstrap_edge/data/storage_operation.dart';
import 'package:openstrap_edge/state/app_state.dart';
import 'package:openstrap_edge/store/core/tables.dart';
import 'package:openstrap_edge/store/store_gate.dart';
import 'package:openstrap_edge/sync/reset_gate.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../import_bulk_restore_test.dart' show archiveRow, archiveSecond;
import 'backup_support.dart';
import 'description_merge_test.dart' show sample;

class _InterruptedListing extends Fake implements Directory {
  _InterruptedListing(this.files);
  final Iterable<File> files;

  @override
  List<File> listSync({bool recursive = false, bool followLinks = true}) =>
      files.toList();

  @override
  Stream<FileSystemEntity> list({
    bool recursive = false,
    bool followLinks = true,
  }) async* {
    expect(followLinks, isFalse);
    yield* Stream.fromIterable(files);
    throw const FileSystemException('directory interrupted');
  }
}

class _UndeletableFile extends Fake implements File {
  _UndeletableFile(this.path);

  @override
  final String path;

  @override
  Future<File> delete({bool recursive = false}) async {
    throw const FileSystemException('cannot delete quarantine');
  }
}

/// The restore copies use the real asynchronous listing. Fail just the
/// quarantine scan or one file in it, even when the test runs as root.
class _QuarantineFailure extends Fake implements Directory {
  _QuarantineFailure(this.root, this.blocked);
  final Directory root;
  final String? blocked;

  @override
  Stream<FileSystemEntity> list({
    bool recursive = false,
    bool followLinks = true,
  }) => root.list(recursive: recursive, followLinks: followLinks);

  @override
  List<FileSystemEntity> listSync({
    bool recursive = false,
    bool followLinks = true,
  }) {
    if (blocked == null) {
      throw const FileSystemException('cannot list quarantine');
    }
    return [
      for (final file in root.listSync(
        recursive: recursive,
        followLinks: followLinks,
      ))
        if (file.path == blocked) _UndeletableFile(file.path) else file,
    ];
  }
}

void main() {
  late BackupEnv env;
  late Database db;
  late String live;
  setUpAll(() async {
    env = await BackupEnv.create('wipe+[x].sqlite');
    await databaseFactory.setDatabasesPath(env.root.path);
  });
  tearDownAll(() => env.dispose());
  setUp(() async {
    LocalDb.debugAdditionalStore = sample;
    await LocalDb.close();
    live = '${env.root.path}/${LocalDb.dbName}';
    await deleteDatabase(live);
    db = await LocalDb.instance;
    expect(db.path, live);
  });
  tearDown(() async {
    LocalDb.debugAdditionalStore = null;
    ResetGate.resetForTest();
    DerivationEngine.debugRunning = false;
    await LocalDb.close();
    await for (final f in env.root.list(followLinks: false)) {
      if (f is! Directory) await f.delete();
    }
  });

  Future<void> archiveDroppedFrame() async {
    await db.insert(
      LocalDb.rawArchiveTable,
      LocalDb.rawArchiveRow(
        deviceId: LocalDb.kPrimaryDeviceId,
        hex: 'cafe',
        counter: 1,
        packetType: 12,
        recTs: 2,
        capturedAt: 3,
        reason: kGateDroppedReason,
      ),
    );
    expect(await LocalDb.hasGateDroppedArchive(), isTrue);
  }

  test('wipe_clears_every_kind_and_exact_set_aside_family', () async {
    expect(sample.tables.map((t) => t.kind).toSet(), StoredKind.values.toSet());
    for (final table in sample.tables) {
      await db.execute(table.create);
      await db.insert(
        table.name,
        table.kind == StoredKind.choice
            ? {'group_id': 'a', 'field': 'b', 'value': 'private'}
            : {'id': 1},
      );
    }
    await env.seedData();
    await archiveDroppedFrame();
    // Catches: reset deletes live samples but skips the compressed history.
    await db.insert(
      'substrate_archive',
      archiveRow([archiveSecond(1790000000, 65)]),
    );
    await db.insert('dev_log', {'id': 3, 'at_ms': 21});
    await db.insert('erased', {'kind': 'note', 'id': 'n', 'at_ms': 42});
    await db.insert('sessions', {
      'id': 'one',
      'start_ts': 1,
      'end_ts': 2,
      'type': 'run',
      'status': 'done',
      'created_at': 1,
    });
    final oldId = await LocalDb.storeIdentity();
    final oldGeneration = LocalDb.storeGeneration;
    final names = [
      for (final suffix in ['', '-wal', '-shm', '-journal'])
        '$live.newer-108-2332$suffix',
      '$live.newer-0-0',
      '$live.newer-001-099-journal',
      '$live.newer-2-22-shm',
    ];
    final controls = [
      '$live.newer-42',
      '$live.newer-a-2',
      '$live.newer-2--3',
      '$live.newer-2-2-wal.bak',
      '$live.newer-2-3-journal\n',
      '$live.newer-2-3.tmp',
      '$live.newer-2-3-staging',
      '$live.restoring',
      '$live.restore-note.tmp',
      '$live.other.newer-2-3',
      '${env.root.path}/other.sqlite.newer-2-3',
      '${env.root.path}/copy-${LocalDb.dbName}.newer-2-3',
    ];
    for (final name in [...names, ...controls]) {
      await File(name).writeAsString('fixture');
    }
    final link = await Link('$live.newer-12-34').create(controls.first);
    final dir = await Directory('$live.newer-123-34').create();
    await LocalDb.wipeAll();
    expect(LocalDb.storeGeneration, oldGeneration + 1);
    expect(await LocalDb.storeIdentity(), isNot(oldId));
    for (final table in await LocalDb.tableNames()) {
      expect(
        await db.query(table, limit: 2),
        ['build_line', 'store_identity'].contains(table)
            ? hasLength(1)
            : isEmpty,
        reason: table,
      );
    }
    for (final name in controls) {
      expect(await File(name).readAsString(), 'fixture');
    }
    expect(await link.exists(), isTrue);
    expect(await dir.exists(), isTrue);
    for (final name in names) {
      expect(await File(name).exists(), isFalse, reason: name);
    }
  });

  test('wipe clears legacy archives and preserves undescribed tables', () async {
    for (final name in ['other_owner', 'raw_archive_legacy', 'raw_archive']) {
      await db.execute('CREATE TABLE $name (value TEXT)');
      await db.insert(name, {'value': 'preserved'});
    }
    await LocalDb.wipeAll();
    expect((await db.query('other_owner')).single['value'], 'preserved');
    for (final name in ['raw_archive_legacy', 'raw_archive']) {
      expect(await db.query(name), isEmpty, reason: name);
    }
  });

  test('wipe leaves no ring frames or untimed archive warning on reopen', () async {
    await archiveDroppedFrame();
    await db.insert(
      LocalDb.rawArchiveTable,
      LocalDb.rawArchiveRow(
        deviceId: 'AA:BB',
        hex: 'cafe01',
        counter: 1,
        packetType: 0,
        recTs: 1751000000,
        capturedAt: 1751000000000,
        reason: 'ultrahuman_record',
      ),
    );
    expect(await db.query(LocalDb.rawArchiveView), hasLength(2));
    await LocalDb.wipeAll();
    await LocalDb.close();
    expect(await LocalDb.hasGateDroppedArchive(), isFalse);
    expect(await (await LocalDb.instance).query(LocalDb.rawArchiveView), isEmpty);
  });

  test(
    'rollback leaves set-asides available until a committed retry',
    () async {
      await archiveDroppedFrame();
      final saved = await File('$live.newer-3-21').writeAsString('original');
      await db.execute(
        'CREATE TRIGGER fail_wipe BEFORE INSERT ON build_line '
        "BEGIN SELECT RAISE(ABORT, 'stop'); END",
      );
      final before = LocalDb.storeGeneration;
      await expectLater(LocalDb.wipeAll(), throwsA(isA<DatabaseException>()));
      expect(await saved.readAsString(), 'original');
      expect(await LocalDb.hasGateDroppedArchive(), isTrue);
      expect(LocalDb.storeGeneration, before);
      await db.execute('DROP TRIGGER fail_wipe');
      await LocalDb.wipeAll();
      expect(await saved.exists(), isFalse);
      expect(await LocalDb.hasGateDroppedArchive(), isFalse);
    },
  );

  test(
    'cold reset completes a pending replacement before matching files',
    () async {
      await env.seedData();
      final incoming = await LocalDb.exportCopy(includePrefs: false);
      await LocalDb.close();
      final saved = '$live.newer-103-123';
      await File(incoming).copy('$live.restoring');
      await File(
        '$live.restore-note',
      ).writeAsString(jsonEncode({'newer': saved}));
      await LocalDb.wipeAll();
      expect(await File(saved).exists(), isFalse);
      expect(await File('$live.restore-note').exists(), isFalse);
      expect(await File('$live.restoring').exists(), isFalse);
      expect(await (await LocalDb.instance).query('decoded_onehz'), isEmpty);
    },
  );

  test(
    'delete everything removes quarantine and restore copies with their sidecars',
    () async {
      final app = AppState.forTesting();
      addTearDown(app.dispose);
      final saved = [
        for (final stem in ['unopenable-1749876543210', 'newer-103-123'])
          for (final suffix in ['', '-wal', '-shm', '-journal'])
            File('$live.$stem$suffix'),
        File('$live.unopenable-123-wal'),
        File('$live.newer-101-122-shm'),
      ];
      for (final f in saved) {
        await f.writeAsString('private');
      }
      final other = await File(
        '$live.other.unopenable-123',
      ).writeAsString('other');
      await app.resetAllData();
      expect(saved.where((f) => f.existsSync()), isEmpty);
      expect(await other.readAsString(), 'other');
    },
  );

  for (final listing in [false, true]) {
    test(
      'delete everything logs a quarantine ${listing ? 'listing' : 'deletion'} failure and continues',
      () async {
        final app = AppState.forTesting()..phoneStepsEnabled = true;
        addTearDown(app.dispose);
        final copy = await File('$live.newer-100-2').writeAsString('copy');
        final old = await File('$live.unopenable-123').writeAsString('private');
        final wal = await File('${old.path}-wal').writeAsString('private');
        LocalDb.lastRebuild = (
          cause: 'test',
          quarantinePath: old.path,
          salvaged: {},
        );
        addTearDown(() => LocalDb.lastRebuild = null);
        final before = LocalDb.storeGeneration;
        final expected = listing
            ? '[reset] old database delete failed: FileSystemException: cannot list quarantine'
            : '[reset] 1 old database files not deleted';
        // The reset clears its log. Observe the failure as it happens, after
        // the committed wipe and restore-copy cleanup but before phone steps.
        final atFailure = <({bool committed, bool copyGone, bool stepsOn})>[];
        final prior = debugPrint;
        addTearDown(() => debugPrint = prior);
        debugPrint = (message, {wrapWidth}) {
          if (message?.contains(expected) == true) {
            atFailure.add((
              committed: LocalDb.storeGeneration > before,
              copyGone: !copy.existsSync(),
              stepsOn: app.phoneStepsEnabled,
            ));
          }
        };
        final result = await IOOverrides.runZoned(
          app.resetAllData,
          createDirectory: (path) => path == env.root.path
              ? _QuarantineFailure(env.root, listing ? null : old.path)
              : Zone.root.run(() => Directory(path)),
        );
        expect(atFailure, [(committed: true, copyGone: true, stepsOn: true)]);
        expect(result, isNull);
        expect(LocalDb.storeGeneration, greaterThan(before));
        expect(copy.existsSync(), isFalse);
        expect(old.existsSync(), isTrue);
        expect(wal.existsSync(), listing);
        expect(LocalDb.lastRebuild?.quarantinePath, old.path);
        expect(app.phoneStepsEnabled, isFalse);
        expect(ResetGate.active, isFalse);
        await app.resetAllData();
        expect(old.existsSync() || wal.existsSync(), isFalse);
        expect(LocalDb.lastRebuild, isNull);
      },
    );
  }

  // Why: a successful row wipe can leave a private copy on disk.
  // Catches: resetAllData logs the listing failure but returns success.
  test('AppState reports a set-aside left behind by reset', () async {
    final saved = await File('$live.newer-1-2').writeAsString('private');
    final old = await File('$live.unopenable-123').writeAsString('old');
    final app = AppState.forTesting();
    addTearDown(app.dispose);
    final result = await IOOverrides.runZoned(
      app.resetAllData,
      createDirectory: (path) => path == env.root.path
          ? _InterruptedListing([old])
          : Zone.root.run(() => Directory(path)),
    );
    expect(await saved.readAsString(), 'private');
    expect(result, contains('set-aside'));
    // A failed restore-copy listing must not skip the separate quarantine.
    expect(old.existsSync(), isFalse);
  });

  test(
    'interrupted cleanup reports leftovers and retries orphan sidecars',
    () async {
      final files = [
        for (final suffix in ['', '-wal', '-journal', '-shm'])
          File('$live.newer-97-7$suffix'),
      ];
      for (var stop = 0; stop < files.length; stop++) {
        for (final f in files) {
          await f.writeAsString('saved');
        }
        await db.insert('samples', {'ts': 1, 'ts_ms': 1000});
        final old = LocalDb.storeGeneration;
        final wipe = IOOverrides.runZoned(
          LocalDb.wipeAll,
          createDirectory: (path) {
            expect(path, env.root.path);
            return _InterruptedListing(files.take(stop));
          },
        );
        await expectLater(wipe, throwsA(isA<WipeCleanupIncomplete>()));
        expect(LocalDb.storeGeneration, old + 1);
        await LocalDb.close();
        db = await LocalDb.instance;
        expect(await db.query('samples'), isEmpty);
        expect(files.where((f) => f.existsSync()), files.skip(stop));
        await LocalDb.wipeAll();
        expect(files.where((f) => f.existsSync()), isEmpty);
      }
    },
  );

  test(
    'reset clears described caches without touching namesakes or links',
    () async {
      final cache = await env.root.createTemp('cache');
      final scratch = await env.root.createTemp('scratch');
      final owned = [
        for (final name in [
          'osm_tiles',
          'db_share',
          'openstrap_csv',
          'backup_A12B34',
        ])
          Directory('${cache.path}/$name'),
        for (final kind in ['gz', 'restore', 'import', 'noopbak', 'noopfix'])
          Directory('${scratch.path}/openstrap_${kind}_AA11BB'),
      ];
      final keep = [
        Directory('${cache.path}/backup_personal'),
        Directory('${cache.path}/openstrap_import_AA11BB'),
        Directory('${scratch.path}/openstrap_import_AA11BB.more'),
        Directory('${scratch.path}/osm_tiles'),
        Directory('${scratch.path}/openstrap_other_AA11BB'),
      ];
      for (final dir in [...owned, ...keep]) {
        await dir.create();
        await File('${dir.path}/item').writeAsString('test');
      }
      final link = await Link(
        '${cache.path}/backup_ABCDEF',
      ).create(keep.first.path);
      await purgeResetFiles(cache: cache, scratch: scratch);
      for (final dir in owned) {
        expect(await dir.exists(), isFalse, reason: dir.path);
      }
      expect(await link.exists(), isTrue);
      for (final dir in keep) {
        expect(await File('${dir.path}/item').readAsString(), 'test');
      }
    },
  );

  test('pre_wipe_store_write_and_calculation_cannot_repopulate', () async {
    await env.seedData();
    final generation = LocalDb.storeGeneration;
    final reset = ResetGate.generation;
    final path = await LocalDb.exportCopy(includePrefs: false);
    final go = Completer<void>();
    var entered = false;
    final writer = go.future.then(
      (_) => StoreGate().write((tx) async {
        entered = true;
        await tx.insert('samples', {'ts': 7, 'ts_ms': 7000});
      }, generation: generation),
    );
    final failure = expectLater(writer, throwsStateError);
    final wiping = withStorageOperation(() async {
      expect(await DerivationEngine.acquireForReset(), isTrue);
      ResetGate.enter();
      try {
        await LocalDb.wipeAll();
      } finally {
        ResetGate.leave();
        DerivationEngine.releaseForReset();
      }
    });
    final queued = expectLater(
      LocalDb.importFromDbFile(path, resetGeneration: reset),
      throwsStateError,
    );
    await wiping;
    go.complete();
    await failure;
    await queued;
    expect(entered, isFalse);
    expect(await db.query('day_result'), isEmpty);
    expect(await db.query('decoded_onehz'), isEmpty);
    expect(await db.query('samples'), isEmpty);
    await StoreGate().write(
      (tx) => tx.insert('samples', {'ts': 7, 'ts_ms': 7000}),
      generation: LocalDb.storeGeneration,
    );
    expect(await db.query('samples'), hasLength(1));
  });
}
