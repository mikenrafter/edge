import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/data/backup_extras.dart';
import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/data/manual_export.dart';
import 'package:openstrap_edge/store/core/tables.dart';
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

final class FixtureOwner implements EraseOwner {
  FixtureOwner(this.kind);
  @override
  final EraseKind kind;

  Future<List<Map<String, Object?>>> _find(DatabaseExecutor db, String id) =>
      db.query('fixture_${kind.name}', columns: ['id', 'edited'],
          where: 'id COLLATE BINARY = ?', whereArgs: [id], limit: 2);

  @override
  Future<List<Map<String, Object?>>> inspect(Database stage, String id) =>
      _find(stage, id);

  @override
  Future<List<Map<String, Object?>>> read(Transaction txn, String id) =>
      _find(txn, id);

  @override
  Future<int> remove(Transaction txn, String id) =>
      txn.delete('fixture_${kind.name}',
          where: 'id COLLATE BINARY = ?', whereArgs: [id]);
}

final fixtures = FeatureStore('fixtures', tables: [
  for (final kind in [EraseKind.alarm, EraseKind.note])
    StoredTable('fixture_${kind.name}', StoredKind.record,
      create: 'CREATE TABLE IF NOT EXISTS fixture_${kind.name} ('
          'id TEXT PRIMARY KEY, edited INTEGER, words TEXT, sound TEXT)',
      mergeKey: const ['id'], editStamp: 'edited', eraseOwner: FixtureOwner(kind),
      selectedBy: ['selected_${kind.name}'],
      growth: const BoundedRows(1000), privateWords: true),
  // A final page after the two note pages, independent of real owner order.
  const StoredTable('fixture_sentinel', StoredKind.record,
      create: 'CREATE TABLE IF NOT EXISTS fixture_sentinel ('
          'id TEXT PRIMARY KEY, edited INTEGER, words TEXT, sound TEXT)',
      mergeKey: ['id'], editStamp: 'edited',
      growth: BoundedRows(1), privateWords: true),
]);

Future<void> createOwners(Database db) async {
  for (final t in fixtures.tables) {
    await db.execute(t.create);
  }
}

Future<Database> live() async {
  final db = await LocalDb.instance;
  await createOwners(db);
  return db;
}

Map<String, Object?> item(String id, Object? stamp) =>
    {'id': id, 'edited': stamp, 'words': 'private-$id', 'sound': '$id.wav'};

Future<Set<String>> ids(Database db, String kind) async =>
    {for (final row in await db.query('fixture_$kind')) row['id'] as String};

void main() {
  late BackupEnv env;
  setUpAll(() async => env = await BackupEnv.create('d7b_live.sqlite'));
  tearDownAll(() => env.dispose());
  setUp(() async {
    await env.wipe();
    await setPrefs({});
    LocalDb.debugAdditionalStore = fixtures;
  });
  tearDown(() {
    LocalDb.debugBeforeSourceReads = null;
    LocalDb.debugBeforePageCommit = null;
    LocalDb.debugAdditionalStore = null;
    LocalDb.debugForceAttachExport = false;
    LocalDb.debugRowByRowMerge = false;
  });

  // Advance beyond the millisecond in which the import read its first clock.
  Future<int> nextStamp() async {
    final start = DateTime.now().millisecondsSinceEpoch;
    while (DateTime.now().millisecondsSinceEpoch == start) {
      await Future<void>.delayed(const Duration(milliseconds: 1));
    }
    return DateTime.now().millisecondsSinceEpoch;
  }

  test('a deletion during restore blocks the older incoming note', () async {
    final db = await live();
    await db.insert('fixture_note', item('gone', 100));
    final path = await LocalDb.exportCopy();
    late int deleted;
    LocalDb.debugBeforeSourceReads = (_) async {
      deleted = await nextStamp();
      await db.transaction((txn) async {
        await txn.insert('erased', marker('note', 'gone', deleted));
        await txn.delete('fixture_note', where: "id = 'gone'");
      });
    };
    final result = await LocalDb.importFromDbFile(path);
    expect(await ids(db, 'note'), isEmpty);
    // A final sweep alone would still expose the note between page commits.
    expect(result['fixture_note'], 0);
    expect(result.report.latestDeleteMs, deleted);
    expect(result.report.unreadable, 0);
    expect(result.report.mayShowPrivateWords(), isFalse);
  });

  test('an edit during restore survives an older incoming marker', () async {
    final db = await live();
    await db.insert('fixture_alarm', item('edited', 10));
    final path = await sourceFile(env, [marker('alarm', 'edited', 50)]);
    late int edited;
    LocalDb.debugBeforeSourceReads = (_) async {
      edited = await nextStamp();
      await db.update('fixture_alarm', {'edited': edited}, where: "id = 'edited'");
    };
    final result = await LocalDb.importFromDbFile(path);
    expect(await db.query('fixture_alarm'), [item('edited', edited)]);
    expect(result.report.erasedAgain, 0);
  });

  test('NUL in kind or ID is masked by SQLite before the driver reads text', () async {
    final db = await live();
    await db.insert('fixture_note', item('keep', 10));
    final path = await sourceFile(env, []);
    final src = await openDatabase(path, singleInstance: false);
    try {
      await src.execute("INSERT INTO erased VALUES "
          "('note' || char(0) || 'x', 'keep', 50), "
          "('note', 'keep' || char(0) || 'x', 55)");
      final rows = await EraseMarker.pages(src).single;
      expect(rows, hasLength(2));
      expect(rows.first['kind'], isNull);
      expect(rows.last['id'], isNull);
    } finally {
      await src.close();
    }
    await writeBackupPrefs(path);
    final result = await LocalDb.importFromDbFile(path);
    expect(result.report.unreadable, 2);
    expect(result.report.mayShowPrivateWords(), isFalse);
    expect(await ids(db, 'note'), {'keep'});
    expect(await db.query('erased'), isEmpty);
  });

  test('a clock-ahead local marker withholds private words after a clock correction', () async {
    final db = await live();
    await db.insert('fixture_note', item('gone', 10));
    final path = await LocalDb.exportCopy();
    await db.delete('fixture_note');
    final ahead = DateTime.now().add(const Duration(hours: 1)).millisecondsSinceEpoch;
    await db.insert('erased', marker('note', 'gone', ahead));
    final result = await LocalDb.importFromDbFile(path);
    expect(result.report.snapshotMs, isNotNull);
    expect(result.report.unreadable, 1);
    expect(result.report.mayShowPrivateWords(), isFalse);
    expect(await db.query('erased'), [marker('note', 'gone', ahead)]);
  });

  test('a marker unreadable only on final replay still withholds private words', () async {
    await live();
    final path = await sourceFile(env, [marker('alarm', 'ok', 20)]);
    await writeBackupPrefs(path);
    LocalDb.debugBeforePageCommit = (txn) async {
      await txn.insert('erased', marker('note', 'late', 1 << 62));
    };
    final result = await LocalDb.importFromDbFile(path);
    expect(result.report.latestDeleteMs, 20);
    expect(result.report.mayShowPrivateWords(), isFalse);
  });

  Future<void> seedTwoMarkerPages() async {
    await Directory(env.dbDir).create(recursive: true);
    final path = await sourceFile(env, [
      for (var i = 0; i < 401; i++) marker('note', 'n$i', 30),
    ]);
    final seed = await openDatabase(path, singleInstance: false);
    await seed.setVersion(2);
    await seed.execute('CREATE TABLE metric_series (bogus INTEGER)');
    await seed.close();
    await File(path).copy('${env.dbDir}/${LocalDb.dbName}');
    LocalDb.lastRebuild = null;
  }

  // Why: an older backup must not revive deletions beyond the first page.
  // Catches: salvage stops after 400 even when the final marker is readable.
  test('salvage retains and reports all 401 markers across pages', () async {
    await seedTwoMarkerPages();
    final db = await LocalDb.instance;
    final rebuild = LocalDb.lastRebuild!;
    addTearDown(() => deleteDatabase(rebuild.quarantinePath));
    expect(await db.query('erased'), hasLength(401));
    expect(rebuild.salvaged['erased'], 401);
  });

  test('salvage reports the first durable marker page when the second fails', () async {
    await seedTwoMarkerPages();
    var page = 0;
    LocalDb.debugBeforePageCommit = (_) async {
      if (++page == 2) throw StateError('second page failed');
    };
    final db = await LocalDb.instance;
    final rebuild = LocalDb.lastRebuild!;
    addTearDown(() => deleteDatabase(rebuild.quarantinePath));
    expect(await db.query('erased'), hasLength(400));
    expect(rebuild.salvaged['erased'], 400);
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

  for (final rows in [true, false]) {
    test('delete_survives_older_backup_and_second_phone rows=$rows', () async {
      LocalDb.debugRowByRowMerge = rows;
      LocalDb.debugForceAttachExport = rows;
      final source = await live();
      await setPrefs({'selected_note': 'tie', 'selected_alarm': 'keep'});
      for (final (id, stamp) in <(String, Object?)>[
        ('tie', 20), ('older', 10), ('new', 21), ('undated', null),
        ('unknown', 'bad'), ('future', 1 << 62), ('elsewhere', 5),
      ]) {
        await source.insert('fixture_note', item(id, stamp));
      }
      await source.insert('fixture_alarm', item('tie', 1));
      await source.insert('fixture_alarm', item('keep', 1));
      final old = await LocalDb.exportCopy();
      await env.wipe();
      final db = await live();
      for (final id in ['tie', 'older', 'new', 'undated', 'unknown', 'future']) {
        await db.insert('erased', marker('note', id, 20));
      }
      final r = await LocalDb.importFromDbFile(old);
      expect(r.report.erasedAgain, 5);
      expect(r.report.restored['fixtures'], 4);
      expect(await ids(db, 'note'), {'new', 'elsewhere'});
      expect(await ids(db, 'alarm'), {'tie', 'keep'});
      expect((await allPrefs())['selected_note'], isNull);
      expect((await allPrefs())['selected_alarm'], 'keep');
      expect((await db.query('fixture_note', where: "id = 'new'")).single, item('new', 21));

      final next = await LocalDb.exportCopy();
      await env.wipe();
      final second = await live();
      await second.insert('erased', marker('note', 'older', 30));
      await second.insert('erased', marker('note', 'tie', 5));
      for (final (id, stamp) in <(String, Object?)>[
        ('tie', 20), ('older', 25), ('new', 22), ('undated', null),
        ('unknown', 'bad'), ('future', 1 << 62),
      ]) {
        await second.insert('fixture_note', item(id, stamp));
      }
      final gz = File('$next.gz');
      await gz.writeAsBytes(gzip.encode(await File(next).readAsBytes()));
      final restored = await LocalDb.importFromDbFile(gz.path);
      expect(restored.report.erasedAgain, 5);
      expect(await ids(second, 'note'), {'new', 'elsewhere'});
      expect((await second.query('fixture_note', where: "id = 'new'")).single, item('new', 22));
      final marks = await second.query('erased');
      expect(marks, hasLength(6));
      expect(marks, contains(equals(marker('note', 'older', 30))));
      expect(marks, contains(equals(marker('note', 'tie', 20))));
      expect((await LocalDb.importFromDbFile(next)).report.erasedAgain, 0);
      expect((await LocalDb.importFromDbFile(old)).report.erasedAgain, 5);
      expect(await ids(second, 'note'), {'new', 'elsewhere'});
    });
  }

  test('marker and suppression roll back together and replay on retry', () async {
    final db = await live();
    await db.insert('moment', {
      'id': 'one', 'at_ms': 10, 'day_id': '1970-01-01',
      'updated_ms': 10, 'source': 'screen',
    });
    Future<Set<String>> moments() async =>
        {for (final row in await db.query('moment')) row['id'] as String};
    await db.execute("CREATE TRIGGER block BEFORE DELETE ON moment "
        "BEGIN SELECT RAISE(ABORT,'cannot suppress'); END");
    final path = await sourceFile(env, [marker('moment', 'one', 20)]);
    final progress = RestoreProgress();
    await expectLater(LocalDb.importFromDbFile(path, progress: progress),
        throwsA(isA<DatabaseException>()));
    expect(progress.report.erasedAgain, 0);
    expect(progress.committed, isFalse);
    expect(await db.query('erased'), isEmpty);
    expect(await moments(), {'one'});
    await db.execute('DROP TRIGGER block');
    expect((await LocalDb.importFromDbFile(path)).report.erasedAgain, 1);
    expect(await moments(), isEmpty);
  });

  test('a marker never targets an ambiguous key or a different spelling', () async {
    final db = await live();
    await db.execute('DROP TABLE fixture_alarm');
    await db.execute('CREATE TABLE fixture_alarm (id TEXT COLLATE NOCASE, edited INTEGER)');
    for (final id in ['dup', 'dup', 'UPPER', 'other']) {
      await db.insert('fixture_alarm', {'id': id, 'edited': 1});
    }
    final path = await sourceFile(env, [
      marker('alarm', 'lower', 25), marker('alarm', 'upper', 25),
      marker('alarm', 'dup', 25),
    ]);
    await expectLater(LocalDb.importFromDbFile(path), throwsStateError);
    expect(await db.query('fixture_alarm'), hasLength(4));
    expect(await db.query('erased'), isEmpty);
  });

  test('settings-only import gates private selection and uses local deletion time', () async {
    final db = await live();
    final before = DateTime.now().subtract(const Duration(days: 2));
    final deleted = before.millisecondsSinceEpoch + 10;
    await setPrefs({'selected_alarm': 'gone', 'theme_choice': 'dark'});
    final path = await exportSettingsCopy(into: env.root, now: before);
    await setPrefs({});
    await db.insert('erased', marker('alarm', 'gone', deleted));
    final result = await LocalDb.importFromDbFile(path);
    expect(result.report.latestDeleteMs, deleted);
    expect(result.refusedPrefs, ['selected_alarm']);
    expect(result.report.unreadable, 1);
    expect(result.report.olderThanLastDelete(), isTrue);
    expect(result.report.mayShowPrivateWords(), isFalse);
    expect(await allPrefs(), {'theme_choice': 'dark'});
    final backup = await openDatabase(path, singleInstance: false);
    await backup.execute('DROP TABLE backup_snapshot');
    await backup.close();
    await setPrefs({});
    final unknown = await LocalDb.importFromDbFile(path);
    expect(unknown.report.olderThanLastDelete(), isNull);
    expect(unknown.report.mayShowPrivateWords(), isFalse);
    expect(await allPrefs(), {'theme_choice': 'dark'});
  });

  test('interrupted_replay_never_resurrects_private_rows', () async {
    final path = await sourceFile(env, [
      marker('note', 'first', 30),
      for (var i = 1; i < 400; i++) marker('moment', 'item-$i', 5),
      marker('note', 'last', 45),
    ]);
    final source = await openDatabase(path, singleInstance: false);
    await createOwners(source);
    final batch = source.batch();
    batch.insert('fixture_note', item('first', 10));
    for (var i = 1; i < 400; i++) {
      batch.insert('fixture_note', item('item-$i', 5));
    }
    batch.insert('fixture_note', item('last', 45));
    batch.insert('fixture_sentinel', item('sentinel', 5));
    await batch.commit(noResult: true);
    await source.close();
    await setPrefs({'selected_note': 'last', 'theme_choice': 'dark'});
    await writeBackupPrefs(path, snapshotMs: 5);
    for (var stop = 1; stop <= 5; stop++) {
      await env.wipe();
      final db = await live();
      await db.insert('fixture_note', item('first', 20));
      final progress = RestoreProgress();
      var page = 0;
      LocalDb.debugBeforePageCommit = (_) async {
        if (++page == stop) throw StateError('stop');
      };
      await expectLater(LocalDb.importFromDbFile(path, progress: progress),
          throwsA(isA<StateError>().having((e) => e.message, 'cause', 'stop')));
      LocalDb.debugBeforePageCommit = null;
      await LocalDb.close();
      final reopened = await live();
      final seen = await ids(reopened, 'note');
      expect(seen.contains('first'), stop == 1);
      expect(seen, isNot(contains('last')));
      expect(seen.length, stop == 1 ? 1 : stop >= 4 ? 399 : 0);
      expect((await reopened.query('erased')).length, [0, 400, 401, 401, 401][stop - 1]);
      expect(progress.report.erasedAgain, [0, 1, 1, 1, 2][stop - 1]);
      expect(progress.report.restored['fixtures'] ?? 0, stop >= 4 ? 399 : 0);
      expect((await allPrefs())['selected_note'], isNull);
      if (stop > 1) {
        expect(progress.settings!.report.mayShowPrivateWords(), isFalse);
        expect((await allPrefs())['theme_choice'], 'dark');
      }
      final retry = await LocalDb.importFromDbFile(path);
      expect(retry.report.erasedAgain, 2);
      expect(retry.report.latestDeleteMs, 45);
      expect((await ids(reopened, 'note')).length, 399);
      expect(await ids(reopened, 'sentinel'), {'sentinel'});
      expect(await reopened.query('erased'), hasLength(401));
      expect((await allPrefs())['selected_note'], isNull);
    }
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('replacement sanitizes only the staged file before publishing its note', () async {
    final path = await sourceFile(env, [marker('note', 'old', 20)]);
    final src = await openDatabase(path, singleInstance: false);
    await createOwners(src);
    await src.insert('fixture_note', item('old', 10));
    await src.insert('fixture_note', item('new', 10));
    await src.execute("CREATE TRIGGER foreign_delete AFTER DELETE ON fixture_note "
        "BEGIN DELETE FROM fixture_note; END");
    await src.close();
    final bytes = await File(path).readAsBytes();
    await live();
    await LocalDb.close();
    await expectLater(LocalDb.restoreStoreCopy(path, freeBytes: () async => 1 << 30,
        afterStep: (step) async {
          if (step == 'note') throw StateError('stop');
        }), throwsStateError);
    final restored = await LocalDb.instance;
    expect(await ids(restored, 'note'), {'new'});
    expect(await restored.query('erased'), [marker('note', 'old', 20)]);
    expect(await File(path).readAsBytes(), bytes);
    await for (final f in Directory(env.dbDir).list()) {
      if (f.path.startsWith('${env.dbDir}/${LocalDb.dbName}.newer-')) await f.delete();
    }
  });

  test('partial marker import with a recent snapshot still withholds private words', () async {
    final path = await sourceFile(env, [
      for (var i = 0; i < 401; i++) marker('note', 'id-$i', 5),
    ]);
    await writeBackupPrefs(path);
    await live();
    final progress = RestoreProgress();
    var page = 0;
    LocalDb.debugBeforePageCommit = (_) async {
      if (++page == 2) throw StateError('stop');
    };
    await expectLater(LocalDb.importFromDbFile(path, progress: progress), throwsStateError);
    expect(progress.report.snapshotMs, isNotNull);
    expect(progress.report.mayShowPrivateWords(), isFalse);
    expect(progress.settings!.report.mayShowPrivateWords(), isFalse);
    LocalDb.debugBeforePageCommit = null;
    expect((await LocalDb.importFromDbFile(path)).report.mayShowPrivateWords(), isTrue);
  });

  test('SQLite name casing and minimum rowid cannot hide a marker', () async {
    final path = await sourceFile(env, []);
    final src = await openDatabase(path, singleInstance: false);
    await src.execute('ALTER TABLE erased RENAME TO marker_rows');
    await src.execute('ALTER TABLE marker_rows RENAME TO ERASED');
    await src.insert('erased', {'rowid': -0x8000000000000000, ...marker('note', 'gone', 99)});
    await createOwners(src);
    await src.insert('fixture_note', item('gone', 55));
    await src.close();
    final db = await live();
    final result = await LocalDb.importFromDbFile(path);
    expect(await ids(db, 'note'), isEmpty);
    expect(result.report.erasedAgain, 1);
    expect(await db.query('erased'), [marker('note', 'gone', 99)]);
  });
}
