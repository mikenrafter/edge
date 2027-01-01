import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/data/auto_backup.dart';
import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/data/manual_export.dart';
import 'package:openstrap_edge/data/recent_slice.dart';
import 'package:openstrap_edge/store/core/restore_copy.dart';
import 'package:openstrap_edge/store/core/tables.dart' show featureClaimTable, unreadableRowTable;
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'backup_support.dart';

const localTables = [
  'archived_day', 'health_export_redo', 'device_task', 'day_edit',
  'day_shown', 'outcome_reader', 'unreadable_row', 'band_fact',
  'feature_claim', 'sleep_streak_point',
];
const localCursors = [
  'health_export_through', 'health_sleep_export_epoch',
  'health_export_retry_state', 'backup_settings_pending',
  'backup_settings_imported',
  'garmin_range_reconciled:one', LocalDb.alarmSnapshot,
  LocalDb.alarmPendingMirror, 'alarm_deleted:test', 'alarm_deleted_weekdays_mask',
];
const portable = ['bookmark', 'vo2max_pace_guard_v1', 'health_steps_prefix_purged',
  'health_steps_purge_pending', 'health_steps_purged_through',
  'alarmXdeleted:other', LocalDb.kDecodedPrunedBeforeCursor];

Future<void> contaminate(Database db) async {
  for (final name in localTables) {
    if (name == featureClaimTable.name) {
      await db.execute(featureClaimTable.create); // An older file has none.
      await db.insert(name, {'feature': 'private-feature_claim', 'key': 'a',
          'at_ms': 1, 'forget_after_ms': 2});
      continue;
    }
    if (name == unreadableRowTable.name) {
      await db.execute(unreadableRowTable.create);
      await db.insert(name, {'table_name': 'private-unreadable_row', 'row_key': 'a',
          'bytes': 1, 'first_seen_ms': 1, 'why': 'a'});
      continue;
    }
    await db.execute('CREATE TABLE $name (value TEXT)');
    await db.insert(name, {'value': 'private-$name'});
  }
  await db.execute('CREATE TABLE occurrence (id TEXT PRIMARY KEY, state TEXT)');
  for (final state in ['ended', 'planned', 'ringing', 'watching', null]) {
    await db.insert('occurrence', {'id': 'id-$state', 'state': state});
  }
  await db.execute('CREATE TABLE sleep_goal (one INTEGER PRIMARY KEY, goal_min INTEGER)');
  await db.insert('sleep_goal', {'one': 1, 'goal_min': 427});
  for (final key in [...localCursors, ...portable]) {
    await db.insert('sync_cursor', {'name': key, 'value': '42', 'updated_at': 1},
        conflictAlgorithm: ConflictAlgorithm.replace);
  }
}

Future<void> inspect(String path, {bool diagnostic = false}) async {
  final tables = await tablesOf(path);
  expect(tables.intersection({'dev_log', ...localTables}), isEmpty);
  final copy = await openDatabase(path, readOnly: true, singleInstance: false);
  try {
    final keys = (await copy.query('sync_cursor')).map((row) => row['name']);
    expect(keys.toSet().intersection(localCursors.toSet()), isEmpty);
    expect(keys, containsAll(portable));
    if (diagnostic) {
      expect(tables.where((name) => name.startsWith('backup_')), isEmpty);
    }
    expect((await copy.query('occurrence')).map((row) => row['state']), ['ended']);
    expect((await copy.query('sleep_goal')).single['goal_min'], 427);
    expect((await copy.query('day_result')).single['finalized'], 1);
  } finally {
    await copy.close();
  }
  expectNoSecretIn(path, [for (final t in localTables) 'private-$t']);
}

void main() {
  late BackupEnv env;
  setUpAll(() async => env = await BackupEnv.create('d7a_live.sqlite'));
  tearDownAll(() => env.dispose());
  setUp(() async {
    await env.wipe();
    FlutterSecureStorage.setMockInitialValues({});
    await setPrefs({'theme_choice': 'dark', 'gesture_double_tap.capture': 'old'});
    await env.seedData();
  });
  tearDown(() => LocalDb.debugForceAttachExport = false);

  for (final attach in [false, true]) {
    for (final prefs in [false, true]) {
      test('only_travelling_kinds_cross_every_copy_path attach=$attach prefs=$prefs', () async {
        LocalDb.debugForceAttachExport = attach;
        final live = await LocalDb.instance;
        await contaminate(live);
        final path = await LocalDb.exportCopy(includePrefs: prefs);
        await inspect(path, diagnostic: !prefs);
        expect((await exportedPrefs(path))?.keys, prefs ? ['theme_choice'] : null);
        expect(await live.query('occurrence'), hasLength(5));
        for (final name in localTables) {
          expect(await live.query(name), hasLength(1));
        }
      });
    }

    test('lineage_round_trips_without_importing_install_state attach=$attach', () async {
      LocalDb.debugForceAttachExport = attach;
      final db = await LocalDb.instance;
      final marker = await db.query('build_line');
      await db.update('build_line', {'our_algo': 158});
      await db.insert('build_line', {...marker.single, 'line': 'stale'});
      final path = await LocalDb.exportCopy();
      final copy = await openDatabase(path, readOnly: true, singleInstance: false);
      try {
        expect(await copy.query('build_line'), marker);
      } finally {
        await copy.close();
      }
      expect(await db.query('build_line'), hasLength(2));
      final before = await File(path).readAsBytes();
      await env.wipe();
      await LocalDb.importFromDbFile(path);
      expect(await (await LocalDb.instance).query('build_line'), marker);
      expect(await File(path).readAsBytes(), before);
    });
  }

  test('automatic gzip uses the same exclusions and remains importable', () async {
    await contaminate(await LocalDb.instance);
    final backup = await runBackup(now: DateTime(2026, 9, 21));
    expect(backup.succeeded, isTrue, reason: backup.error);
    final file = File(p.join(env.root.path, 'automatic.sqlite'));
    await file.writeAsBytes(gzip.decode(await File(backup.path!).readAsBytes()));
    await inspect(file.path);
    await env.wipe();
    await LocalDb.importFromDbFile(backup.path!);
    expect((await allPrefs())['theme_choice'], 'dark');
    expect(await LocalDb.getCursor('bookmark'), '42');
  });

  test('recent diagnostics, selected days and settings have separate scopes', () async {
    await contaminate(await LocalDb.instance);
    final recent = await exportRecentSlice();
    final selected = await LocalDb.exportDaysDb({'2026-09-21'});
    for (final path in [recent, selected]) {
      final names = await tablesOf(path);
      expect(names.intersection({'dev_log', ...localTables}), isEmpty);
      expect(names.where((name) => name.startsWith('backup_')), isEmpty);
    }
    final settings = await exportSettingsCopy(into: env.root);
    final db = await openDatabase(settings, readOnly: true, singleInstance: false);
    try {
      expect(await db.getVersion(), 0);
      expect(await tablesOf(settings), isNot(contains('build_line')));
      expect((await tablesOf(settings)), contains('backup_snapshot'));
    } finally {
      await db.close();
    }
  });

  for (final stop in [false, true]) {
    test('replacement cleans only the admitted stage, interrupted=$stop', () async {
      final source = await LocalDb.exportCopy();
      final incoming = await openDatabase(source, singleInstance: false);
      await contaminate(incoming);
      await incoming.execute('CREATE TABLE dev_log(id INTEGER PRIMARY KEY)');
      await incoming.insert('dev_log', {'id': 1});
      await incoming.close();
      final before = await File(source).readAsBytes();
      final db = await LocalDb.instance;
      final live = File(db.path);
      await db.setVersion(LocalDb.schemaVersion + 1);
      await LocalDb.close();
      final original = await live.readAsBytes();
      final operation = LocalDb.restoreStoreCopy(source,
          freeBytes: () async => 1 << 30, afterStep: (step) async {
        if (stop && step == 'move-main') throw StateError('interrupt');
      });
      if (stop) {
        await expectLater(operation, throwsStateError);
        await recoverStoreCopy(live.path);
      } else {
        await operation;
      }
      final saved = live.parent.listSync().whereType<File>()
          .singleWhere((file) => file.path.startsWith('${live.path}.newer-'));
      addTearDown(saved.delete);
      expect(await saved.readAsBytes(), original);
      expect(await File(source).readAsBytes(), before);
      await inspect(live.path, diagnostic: true);
      expect(await File('${live.path}.restore-note').exists(), isFalse);
    });
  }
}
