import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/store/core/store_state.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'backup_support.dart';

void main() {
  late BackupEnv env;
  setUpAll(() async => env = await BackupEnv.create('restore_scrub.sqlite'));
  tearDownAll(() => env.dispose());
  setUp(() async {
    await env.wipe();
    FlutterSecureStorage.setMockInitialValues({});
    await env.seedData();
  });

  final unknownStore = isA<StoreRefused>().having(
      (e) => e.state, 'state', isA<StoreUnknown>());

  Future<String> dirty({bool badOccurrence = false}) async {
    final src = await LocalDb.exportCopy();
    final db = await openDatabase(src, singleInstance: false);
    try {
      await db.execute('CREATE TABLE victim (v TEXT)');
      await db.insert('victim', {'v': 'keep'});
      await db.insert('sync_cursor', {'name': 'alarm_deleted:x', 'value': '1', 'updated_at': 1});
      await db.insert('sync_cursor', {'name': 'bookmark', 'value': '7', 'updated_at': 1});
      await db.execute('CREATE TRIGGER evil AFTER DELETE ON sync_cursor BEGIN DELETE FROM victim; END');
      if (badOccurrence) await db.execute('CREATE TABLE occurrence (id TEXT)');
      await db.rawQuery('PRAGMA journal_mode=WAL');
    } finally {
      await db.close();
    }
    return src;
  }

  Future<File> sealedLive() async {
    final path = (await LocalDb.instance).path;
    await LocalDb.close();
    return File(path);
  }

  test('a partial stage and journal are discarded before scrubbing a WAL copy', () async {
    final src = await dirty();
    final before = await File(src).readAsBytes();
    final live = await sealedLive();
    final original = await live.readAsBytes();
    // What a kill during DELETE/VACUUM leaves: a half stage, a journal, no note.
    await File('${live.path}.restoring').writeAsBytes(before.sublist(0, 8192));
    await File('${live.path}.restoring-journal').writeAsString('half');
    await LocalDb.restoreStoreCopy(src, freeBytes: () async => 1 << 30);
    expect(await File(src).readAsBytes(), before);
    final saved = live.parent.listSync().whereType<File>()
        .singleWhere((f) => f.path.startsWith('${live.path}.newer-') && !f.path.endsWith('-wal') && !f.path.endsWith('-shm'));
    addTearDown(saved.delete);
    expect(await saved.readAsBytes(), original);
    expect(await File('${live.path}.restoring-journal').exists(), isFalse);
    final db = await LocalDb.instance;
    expect(await db.query('victim'), hasLength(1));
    expect(await LocalDb.getCursor('bookmark'), '7');
    expect(await LocalDb.getCursor('alarm_deleted:x'), isNull);
  });

  for (final attach in [false, true]) {
    test('export refuses occurrence without state attach=$attach', () async {
      LocalDb.debugForceAttachExport = attach;
      addTearDown(() => LocalDb.debugForceAttachExport = false);
      final db = await LocalDb.instance;
      await db.execute('CREATE TABLE occurrence (id TEXT)');
      await expectLater(LocalDb.exportCopy(), throwsA(unknownStore));
    });
  }

  test('occurrence without state is refused before the recovery note', () async {
    final src = await dirty(badOccurrence: true);
    final before = await File(src).readAsBytes();
    final live = await sealedLive();
    final original = await live.readAsBytes();
    addTearDown(() async {
      final stage = File('${live.path}.restoring');
      if (await stage.exists()) await stage.delete();
    });
    await expectLater(
      LocalDb.restoreStoreCopy(src, freeBytes: () async => 1 << 30),
      throwsA(unknownStore),
    );
    expect(await live.readAsBytes(), original);
    expect(await File(src).readAsBytes(), before);
    expect(await File('${live.path}.restore-note').exists(), isFalse);
  });
}
