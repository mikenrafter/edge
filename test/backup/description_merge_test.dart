import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/data/backup_extras.dart';
import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/data/manual_export.dart';
import 'package:openstrap_edge/store/core/tables.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'backup_support.dart';

const sample = FeatureStore('sample', tables: [
  StoredTable('sample_choice', StoredKind.choice,
    create: 'CREATE TABLE IF NOT EXISTS sample_choice ('
        'group_id TEXT, field TEXT, value TEXT NOT NULL, edited INTEGER, '
        'PRIMARY KEY(group_id, field))',
    mergeKey: ['group_id', 'field'], editStamp: 'edited',
    growth: BoundedRows(500), privateWords: true),
  StoredTable('sample_record', StoredKind.record,
    create: 'CREATE TABLE IF NOT EXISTS sample_record (id INTEGER PRIMARY KEY, value TEXT)',
    mergeKey: ['id'], growth: BoundedRows(500)),
  StoredTable('occurrence', StoredKind.record,
    create: 'CREATE TABLE IF NOT EXISTS occurrence (id TEXT PRIMARY KEY, state TEXT)',
    mergeKey: ['id'], growth: BoundedRows(500)),
  StoredTable('sample_claim', StoredKind.claim,
    create: 'CREATE TABLE IF NOT EXISTS sample_claim (id INTEGER PRIMARY KEY)',
    mergeKey: ['id'], growth: KeptFor(Duration(days: 1))),
  StoredTable('sample_running', StoredKind.running,
    create: 'CREATE TABLE IF NOT EXISTS sample_running (id INTEGER PRIMARY KEY)',
    mergeKey: ['id'], growth: BoundedRows(1)),
  StoredTable('sample_rebuilt', StoredKind.rebuilt,
    create: 'CREATE TABLE IF NOT EXISTS sample_rebuilt (id INTEGER PRIMARY KEY)',
    mergeKey: ['id'], growth: BoundedRows(1)),
]);

void main() {
  late BackupEnv env;
  setUpAll(() async => env = await BackupEnv.create('d7a_merge.sqlite'));
  tearDownAll(() => env.dispose());
  setUp(() async {
    await env.wipe();
    LocalDb.debugAdditionalStore = sample;
  });
  tearDown(() {
    LocalDb.debugAdditionalStore = null;
    LocalDb.debugBeforePageCommit = null;
    LocalDb.debugRowByRowMerge = false;
  });

  Future<Database> live() async {
    final db = await LocalDb.instance;
    for (final t in sample.tables) {
      await db.execute(t.create);
    }
    return db;
  }

  for (final byRow in [true, false]) {
    test('merge_uses_described_keys_and_reports_only_commits rows=$byRow', () async {
      LocalDb.debugRowByRowMerge = byRow;
      final db = await live();
      await env.seedData();
      await setPrefs({'gesture_double_tap': 'mark_moment', 'theme_choice': 'dark'});
      for (final table in sample.tables.skip(3)) {
        await db.insert(table.name, {'id': 1});
      }
      for (final (field, stamp) in <(String, Object?)>[
        ('tie', 5), ('older', 4), ('newer', 6), ('broken', 'oops'),
        ('absent', null), ('new', 2), ('badLocal', 9),
      ]) {
        await db.insert('sample_choice', {'group_id': 'a', 'field': field,
          'edited': stamp, 'value': 'incoming'});
      }
      await db.insert('sample_record', {'id': 7, 'value': 'incoming'});
      await db.insert('occurrence', {'id': 'done', 'state': 'ended'});
      await LocalDb.setCursor(LocalDb.kDecodedPrunedBeforeCursor, '60');
      final path = await LocalDb.exportCopy();
      final diagnostic = await LocalDb.exportCopy(includePrefs: false);
      expect(await tablesOf(diagnostic), isNot(contains('sample_choice')));
      final source = await openDatabase(path, singleInstance: false);
      for (final table in sample.tables.skip(3)) {
        expect(await tablesOf(path), isNot(contains(table.name)));
        await source.execute(table.create);
        await source.insert(table.name, {'id': 4});
      }
      await source.insert('occurrence', {'id': 'open', 'state': 'ringing'});
      await source.insert('sync_cursor', {'name': 'alarm_deleted:foreign', 'value': '1', 'updated_at': 1});
      await source.insert('backup_prefs', {'key': 'notif_water_interval', 'type': 'int', 'value': 'bad'});
      await source.execute('ALTER TABLE sample_choice ADD COLUMN future TEXT');
      await source.execute('CREATE TABLE unregistered (value TEXT)');
      await source.close();
      final bytes = await File(path).readAsBytes();
      await env.wipe();
      final dest = await live();
      await LocalDb.setCursor(LocalDb.kDecodedPrunedBeforeCursor, '50');
      for (final table in sample.tables.skip(3)) {
        await dest.insert(table.name, {'id': 8});
      }
      for (final field in ['tie', 'older', 'newer', 'broken', 'absent', 'badLocal']) {
        await dest.insert('sample_choice', {'group_id': 'a', 'field': field,
          'edited': field == 'badLocal' ? 'invalid' : 5, 'value': 'local'});
      }
      await dest.insert('sample_record', {'id': 7, 'value': 'local'});
      final progress = RestoreProgress();
      final result = await LocalDb.importFromDbFile(path, progress: progress);
      expect(await LocalDb.getCursor(LocalDb.kDecodedPrunedBeforeCursor), '60');
      expect(await LocalDb.getCursor('alarm_deleted:foreign'), isNull);
      expect(result['decoded_onehz'], 30);
      expect(result['sample_choice'], 2);
      expect(result.report.restored['sample'], 3);
      expect(result.report.restored['gestures'], 1);
      expect(result.report.restored['settings'], 1);
      expect(result.report.restored, progress.report.restored);
      expect(result.report.restored.toString(), isNot(contains('incoming')));
      expect(result.report.unreadable, 3);
      expect(result.refusedPrefs, ['notif_water_interval']);
      expect(result.report.erasedAgain, 0);
      expect(result.report.missingFiles, isEmpty);
      expect(result.report.filesOmitted, isNull);
      expect(await dest.query('occurrence'), [{'id': 'done', 'state': 'ended'}]);
      expect((await dest.query('sample_record')).single['value'], 'local');
      expect((await dest.query('sample_choice', where: "value='incoming'"))
          .map((r) => r['field']), unorderedEquals(['new', 'newer']));
      for (final table in sample.tables.skip(3)) {
        expect(await dest.query(table.name), [{'id': 8}]);
      }
      final retry = await LocalDb.importFromDbFile(path);
      expect(retry.report.restored['sample'] ?? 0, 0);
      expect(await File(path).readAsBytes(), bytes);
    });
  }

  test('committed page is visible on interruption, failed page is absent', () async {
    final db = await live();
    final rows = db.batch();
    for (var i = 0; i < 401; i++) {
      rows.insert('sample_record', {'id': i});
    }
    await rows.commit(noResult: true);
    final path = await LocalDb.exportCopy();
    await env.wipe();
    final dest = await live();
    final progress = RestoreProgress();
    var page = 0;
    LocalDb.debugBeforePageCommit = (_) async {
      if (progress.phase == 'sample_record' && ++page == 2) throw StateError('stop');
    };
    await expectLater(LocalDb.importFromDbFile(path, progress: progress), throwsStateError);
    expect(progress.counts['sample_record'], 400);
    expect(progress.counts[LocalDb.kRestoreChangedRowsKey], 400);
    expect(progress.report.restored['sample'], 400);
    expect(progress.settings!.report.restored['sample'], 400);
    expect(await dest.query('sample_record'), hasLength(400));
    LocalDb.debugBeforePageCommit = null;
    expect((await LocalDb.importFromDbFile(path)).report.restored['sample'], 1);
    expect(await dest.query('sample_record'), hasLength(401));
  });

  test('bad prune edge is reported without disturbing a valid local edge', () async {
    final incoming = await live();
    await LocalDb.setCursor(LocalDb.kDecodedPrunedBeforeCursor, 'not-a-cutoff');
    await LocalDb.setCursor('bookmark', '42');
    await incoming.insert('sample_choice', {
      'group_id': 'g', 'field': 'keep', 'edited': 5, 'value': 'valid',
    });
    final path = await LocalDb.exportCopy();
    await env.wipe();
    await live();
    await LocalDb.setCursor(LocalDb.kDecodedPrunedBeforeCursor, '75');
    final summary = await LocalDb.importFromDbFile(path);
    expect(await LocalDb.getCursor(LocalDb.kDecodedPrunedBeforeCursor), '75');
    expect(await LocalDb.getCursor('bookmark'), '42');
    expect(summary.report.restored['sample'], 1);
    expect(summary.report.unreadable, 1);
  });

  test('snapshot age uses export time, with unknown status for old or invalid metadata', () async {
    final now = DateTime.now().subtract(const Duration(days: 4));
    await setPrefs({'theme_choice': 'dark'});
    final path = await exportSettingsCopy(into: env.root, now: now);
    await File(path).setLastModified(DateTime.now());
    final report = (await LocalDb.importFromDbFile(path)).report;
    final stamp = now.millisecondsSinceEpoch;
    expect(report.snapshotMs, stamp);
    expect(report.olderThanLastDelete(stamp + 1), isTrue);
    expect(report.olderThanLastDelete(stamp - 1), isFalse);
    expect(report.mayShowPrivateWords(stamp), isFalse);
    for (final sql in ["UPDATE backup_snapshot SET at_ms='bad'", 'DROP TABLE backup_snapshot']) {
      final db = await openDatabase(path, singleInstance: false);
      await db.execute(sql);
      await db.close();
      final result = await LocalDb.importFromDbFile(path);
      expect(result.report.snapshotMs, isNull);
      expect(result.report.olderThanLastDelete(stamp), isNull);
      expect(result.report.mayShowPrivateWords(stamp), isFalse);
    }
  });
}
