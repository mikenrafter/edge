import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/data/db.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'backup_support.dart';

Map<String, Object?> marker(String kind, Object? id, Object? stamp) =>
    {'kind': kind, 'id': id, 'at_ms': stamp};

Future<String> sourceFile(BackupEnv env, List<Map<String, Object?>> rows) async {
  final path = '${env.root.path}/incoming.sqlite';
  await deleteDatabase(path);
  final db = await openDatabase(path, singleInstance: false);
  try {
    // A foreign file need not enforce the key or even the column types.
    await db.execute('CREATE TABLE erased (kind, id, at_ms)');
    final batch = db.batch();
    for (final row in rows) {
      batch.insert('erased', row);
    }
    await batch.commit(noResult: true);
  } finally {
    await db.close();
  }
  return path;
}

void main() {
  late BackupEnv env;
  setUpAll(() async => env = await BackupEnv.create('d7b_live.sqlite'));
  tearDownAll(() => env.dispose());
  setUp(() async {
    await env.wipe();
    await setPrefs({});
  });
  tearDown(() {
    LocalDb.debugBeforePageCommit = null;
    LocalDb.debugAdditionalStore = null;
    LocalDb.debugForceAttachExport = false;
    LocalDb.debugRowByRowMerge = false;
  });

  test('only verified single-item markers travel and malformed rows are counted', () async {
    final valid = marker('moment', 'a', 20);
    final path = await sourceFile(env, [
      valid, marker('moment', 'a', 10), marker('moment', 'a', 20),
      marker('journal', 'a', 40), marker('all', '*', 50),
      marker('note', null, 50), marker('note', '', 50),
      marker('note', '   ', 50), marker('note', 1, 50),
      marker('note', 'a', 'bad'), marker('note', 'a', -4),
      marker('note', 'a', null), marker('alarm', 'a', 1 << 62),
    ]);
    final before = await File(path).readAsBytes();
    final summary = await LocalDb.importFromDbFile(path);
    expect(summary.report.unreadable, 10);
    expect(summary.report.erasedAgain, 0);
    expect(summary['erased'], 1);
    final db = await LocalDb.instance;
    expect(await db.query('erased'), [valid]);
    expect((await LocalDb.importFromDbFile(path)).report.restored, isEmpty);
    expect(await File(path).readAsBytes(), before);
    expect(await tablesOf(await LocalDb.exportCopy(includePrefs: false)),
        isNot(contains('erased')));
    await LocalDb.close();
    expect(await (await LocalDb.instance).query('erased'), [valid]);
  });

  test('reset_has_no_marker_and_legacy_alarm_rules_survive', () async {
    final db = await LocalDb.instance;
    await LocalDb.upsertAlarm({
      'id': 'early', 'hour': 6, 'minute': 15, 'weekdays_mask': 31,
      'label': 'Morning', 'enabled': 1, 'smart_window_minutes': 15, 'updated_at': 10,
    });
    final path = await LocalDb.exportCopy();
    await LocalDb.importFromDbFile(await sourceFile(env, [marker('alarm', 'early', 50)]));
    expect(await LocalDb.alarmRow('early'), isNotNull);
    await LocalDb.deleteAlarm('early', deletedAtMs: 20);
    await LocalDb.importFromDbFile(path);
    expect(await LocalDb.alarmRow('early'), isNull);
    expect(await db.query('erased'), [marker('alarm', 'early', 50)]);
    await LocalDb.wipeAll();
    expect(await db.query('erased'), isEmpty);
    await setPrefs({'onboard.completed': true, 'alarm_schedule_cleared': true});
    await LocalDb.importFromDbFile(path);
    expect(await LocalDb.alarmRows(), isEmpty);
    expect(await db.query('erased'), isEmpty);
  });

  test('same-install salvage retains markers when the upgrade rolls back', () async {
    final path = await sourceFile(env, [marker('note', 'lost', 15)]);
    final seed = await openDatabase(path, singleInstance: false);
    await seed.setVersion(2);
    await seed.execute('CREATE TABLE metric_series (bogus INTEGER)');
    await seed.close();
    final live = '${env.dbDir}/${LocalDb.dbName}';
    await File(path).copy(live);
    LocalDb.lastRebuild = null;
    final db = await LocalDb.instance;
    final rebuild = LocalDb.lastRebuild!;
    addTearDown(() => deleteDatabase(rebuild.quarantinePath));
    expect(rebuild.salvaged['erased'], 1);
    expect(await db.query('erased'), [marker('note', 'lost', 15)]);
  });
}
