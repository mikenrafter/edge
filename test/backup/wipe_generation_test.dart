import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/compute/derivation_engine.dart';
import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/data/storage_operation.dart';
import 'package:openstrap_edge/store/core/tables.dart';
import 'package:openstrap_edge/store/store_gate.dart';
import 'package:openstrap_edge/sync/reset_gate.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'backup_support.dart';
import 'description_merge_test.dart' show sample;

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

  test('wipe_clears_every_kind_and_exact_set_aside_family', () async {
    expect(sample.tables.map((t) => t.kind).toSet(), StoredKind.values.toSet());
    for (final table in sample.tables) {
      await db.execute(table.create);
      await db.insert(table.name, table.kind == StoredKind.choice
          ? {'group_id': 'a', 'field': 'b', 'value': 'private'}
          : {'id': 1});
    }
    await env.seedData();
    await db.insert('dev_log', {'id': 3, 'at_ms': 21});
    await db.insert('erased', {'kind': 'note', 'id': 'n', 'at_ms': 42});
    await db.insert('sessions', {'id': 'one', 'start_ts': 1, 'end_ts': 2,
      'type': 'run', 'status': 'done', 'created_at': 1});
    final oldId = await LocalDb.storeIdentity();
    final oldGeneration = LocalDb.storeGeneration;
    final names = [
      for (final suffix in ['', '-wal', '-shm', '-journal'])
        '$live.newer-108-2332$suffix',
      '$live.newer-0-0', '$live.newer-001-099-journal', '$live.newer-2-22-shm',
    ];
    final controls = [
      '$live.newer-42', '$live.newer-a-2', '$live.newer-2--3',
      '$live.newer-2-2-wal.bak', '$live.newer-2-3-journal\n',
      '$live.newer-2-3.tmp', '$live.newer-2-3-staging', '$live.restoring',
      '$live.restore-note.tmp', '$live.other.newer-2-3',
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
      expect(await db.query(table, limit: 2),
          ['build_line', 'store_identity'].contains(table) ? hasLength(1) : isEmpty,
          reason: table);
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

  test('wipe preserves archive storage and undescribed tables', () async {
    await db.insert(LocalDb.rawArchiveTable, LocalDb.rawArchiveRow(
      deviceId: 'band', hex: 'cafe', counter: 1, packetType: 12, recTs: 2,
      capturedAt: 3, reason: 'test',
    ));
    for (final name in ['other_owner', 'raw_archive_legacy', 'raw_archive']) {
      await db.execute('CREATE TABLE $name (value TEXT)');
      await db.insert(name, {'value': 'preserved'});
    }
    await LocalDb.wipeAll();
    expect(await db.query(LocalDb.rawArchiveTable), hasLength(1));
    for (final name in ['other_owner', 'raw_archive_legacy', 'raw_archive']) {
      expect((await db.query(name)).single['value'], 'preserved');
    }
  });

  test('rollback leaves set-asides available until a committed retry', () async {
    final saved = await File('$live.newer-3-21').writeAsString('original');
    await db.execute('CREATE TRIGGER fail_wipe BEFORE DELETE ON build_line '
        "BEGIN SELECT RAISE(ABORT, 'stop'); END");
    final before = LocalDb.storeGeneration;
    await expectLater(LocalDb.wipeAll(), throwsA(isA<DatabaseException>()));
    expect(await saved.readAsString(), 'original');
    expect(LocalDb.storeGeneration, before);
    await db.execute('DROP TRIGGER fail_wipe');
    await LocalDb.wipeAll();
    expect(await saved.exists(), isFalse);
  });

  test('pre_wipe_store_write_and_calculation_cannot_repopulate', () async {
    await env.seedData();
    final generation = LocalDb.storeGeneration;
    final reset = ResetGate.generation;
    final path = await LocalDb.exportCopy(includePrefs: false);
    final go = Completer<void>();
    var entered = false;
    final writer = go.future.then((_) => StoreGate().write((tx) async {
      entered = true;
      await tx.insert('samples', {'ts': 7, 'ts_ms': 7000});
    }, generation: generation));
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
    final queued = expectLater(LocalDb.importFromDbFile(path, resetGeneration: reset),
        throwsStateError);
    await wiping;
    go.complete();
    await failure;
    await queued;
    expect(entered, isFalse);
    expect(await db.query('day_result'), isEmpty);
    expect(await db.query('decoded_onehz'), isEmpty);
    expect(await db.query('samples'), isEmpty);
    await StoreGate().write((tx) => tx.insert('samples', {'ts': 7, 'ts_ms': 7000}),
        generation: LocalDb.storeGeneration);
    expect(await db.query('samples'), hasLength(1));
  });
}
