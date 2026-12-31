import 'dart:async';
import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/data/backup_extras.dart';
import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/data/transfer_types.dart';
// ignore: implementation_imports
import 'package:sqflite_common/src/factory.dart' show SqfliteDatabaseFactory;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'backup/backup_support.dart';
import 'support/db_part_dispatch.dart';

// The order decides what a restore interrupted between tables keeps.
const _tables = [
  'alarm_schedule',
  'alarms',
  'journal',
  'journal_metric',
  'journal_field_def',
  'lab_result',
  'lab_marker_def',
  'strength_set',
  'exercise_def',
  'food_entry',
  'food_def',
  'med_def',
  'med_dose',
  'cycle_log',
  'cycle_symptom',
  'breathing_session',
  'observation',
  'workout_route',
  'workout_split',
  'sleep_override',
  'sleep_nap',
  'vendor_sleep_epoch',
  'workout_suggestions',
  'sessions',
  'session_sensor',
  'hyrox_session',
  'hyrox_segment',
  'triathlon_session',
  'triathlon_segment',
  'activity_suggestions',
  'activity_review_meta',
  'activity_review_days',
  'samples',
  'events',
  'decoded_onehz',
  'decoded_rr',
  'external_hr',
  'imported_measurement',
  'imported_workout',
  'raw_archive',
  'band_events',
  'band_battery',
  'metric_series',
  'metric_series_version',
  'metric_method',
  'day_result',
  'live_coverage',
  'notifications',
  'baselines',
  'step_calibration',
  'step_calibration_day',
  'live_step_calibration',
  'live_step_calibration_run',
  'device',
  'device_coverage',
  'signal_priority',
  'ecg_reading',
  'ecg_reading_packet',
  'ecg_raw_packet',
  'sync_cursor',
  'substrate_archive',
];
const _edited = """=> const {
'alarm_schedule': (['weekday'], null),
'alarms': (['id'], 'updated_at'),
'journal': (['date'], 'updated_at'),
'journal_metric': (['date'], 'updated_at'),
'journal_field_def': (['key'], null),
'lab_result': (['marker', 'taken_on'], 'updated_at'),
'cycle_symptom': (['date'], 'updated_at'),
'sleep_override': (['day_id'], 'created_at'),
'med_dose': (['med_key', 'date', 'slot_min'], 'updated_at'),
'med_def': (['key'], null),
'signal_priority': (['signal'], null),
'food_entry': (['id'], 'updated_at'),
'step_calibration': (['device_family', 'wearing'], 'updated_ts'),
'cycle_log': (['date'], null),
'sessions': (['id'], null),
'strength_set': (['session_id'], null),
};""";

// The failed inspection never reaches the merge's debugBeforeSourceReads hook.
class _InspectionFactory implements SqfliteDatabaseFactory {
  _InspectionFactory(this.delegate);

  final DatabaseFactory delegate;
  final opened = <Database>[];

  @override
  Future<Database> openDatabase(String path, {OpenDatabaseOptions? options}) async {
    final db = await delegate.openDatabase(path, options: options);
    if (options?.readOnly == true && options?.singleInstance == false) opened.add(db);
    return db;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late BackupEnv env;
  setUpAll(() async => env = await BackupEnv.create('restore_open.db'));
  setUp(() async {
    await env.wipe();
    await LocalDb.instance;
  });
  tearDown(() => LocalDb.debugBeforeSourceReads = null);
  tearDownAll(() async => env.dispose());

  Future<String> zipped(String path) async {
    final result = File('$path.gz');
    await result.writeAsBytes(gzip.encode(await File(path).readAsBytes()));
    return result.path;
  }

  Future<String> source(String alarm) async {
    final path = '${env.docs.path}/$alarm.db';
    final db = await openDatabase(path, singleInstance: false);
    try {
      await db.execute('PRAGMA user_version=66');
      await db.execute(
        'CREATE TABLE day_result(day_id TEXT,algo_version INTEGER,'
        'payload_json TEXT, computed_at INTEGER, finalized INTEGER)',
      );
      await db.insert('day_result', {
        'day_id': '2026-09-21',
        'algo_version': 100,
        'payload_json': '{"saved":true}',
        'computed_at': 1,
        'finalized': 1,
      });
      if (alarm == 'broken') {
        await db.execute('CREATE TABLE sync_cursor(other TEXT)');
        return path;
      }
      await db.execute(
        'CREATE TABLE sync_cursor(name TEXT PRIMARY KEY,value TEXT,updated_at INTEGER)',
      );
      for (final name in [
        'bookmark',
        'baseline_sig',
        'health_export_through',
        if (alarm == 'cleared') 'alarms_migrated_v1',
      ]) {
        await db.insert('sync_cursor', {'name': name, 'value': '42', 'updated_at': 1});
      }
      await db.execute(
        'CREATE TABLE alarm_schedule(weekday INTEGER,hour INTEGER,'
        'minute INTEGER,enabled INTEGER,smart_window_minutes INTEGER)',
      );
      await db.execute('INSERT INTO alarm_schedule VALUES(2,6,30,1,0)');
      if (alarm != 'legacy') {
        await db.execute(
          'CREATE TABLE alarms(id TEXT PRIMARY KEY,hour INTEGER,'
          'minute INTEGER,weekdays_mask INTEGER,updated_at INTEGER)',
        );
        if (alarm == 'unified') {
          await db.execute("INSERT INTO alarms VALUES('own',8,5,1,10)");
        }
      }
      return path;
    } finally {
      await db.close();
    }
  }

  test('restore_open_part_preserves_order_and_edit_keys', () {
    final bodies = checkDbPart('db_restore_open.dart', {
      '_importFromDbFile': '_ldbWithRestoreSource',
      '_backupPrefsFreshInstall': '_ldbBackupPrefsFreshInstall',
      '_restoreFromDbFile': '_ldbInspectRestore',
    });
    expect(bodies['importFromDbFile'], contains('withStorageOperation'));
    expect(bodies['importFromDbFile'], contains('ResetGate.changedSince'));
    expect(bodies['_mergeFromDbFile'], contains('_withReaderInvalidated'));
    expect(LocalDb.restoreTablesForTest, _tables);
    final swapped = [..._tables]..setRange(0, 2, _tables.take(2).toList().reversed);
    expect(swapped, isNot(equals(_tables)));
    // Compare the full record literals, including composite edit keys and null timestamps.
    List<String> tokens(String body) {
      final unit = parseString(content: 'dynamic probe() $body').unit;
      final result = <String>[];
      for (var token = unit.beginToken; !token.isEof; token = token.next!) {
        if (token.lexeme != ',') result.add(token.lexeme);
      }
      return result;
    }

    final body = bodies['_ldbRestoreEditedKeys']!;
    expect(tokens(body), tokens(_edited));
    expect(tokens(body.replaceAll("'session_id'", "'wrong'")), isNot(equals(tokens(_edited))));
    expect(bodies['_mergeFromDbFileBody'], contains('_ldbRestoreEditedKeys()'));
  });

  test('raw_and_gzip_restore_the_same_tables', () async {
    for (final mode in ['legacy', 'cleared', 'unified']) {
      final raw = await source(mode);
      Map<String, int>? first;
      for (final path in [raw, await zipped(raw)]) {
        await env.wipe();
        final live = await LocalDb.instance;
        await LocalDb.setCursor('baseline_sig', 'local');
        await LocalDb.setCursor('health_export_through', 'before');
        final progress = RestoreProgress();
        final result = await LocalDb.importFromDbFile(path, progress: progress);
        first ??= Map.of(result);
        expect(result, equals(first));
        expect(progress.days, 1);
        final row = (await live.query('day_result')).single;
        expect(row['payload_json'], '{"saved":true}');
        expect(row['algo_version'], 100);
        expect(await LocalDb.getCursor('bookmark'), '42');
        expect(await LocalDb.getCursor('baseline_sig'), 'local');
        expect(await LocalDb.getCursor('health_export_through'), isNull);
        if (mode == 'cleared') {
          expect(await live.query('alarm_schedule'), isEmpty);
        }
        final alarms = await live.query(
          'alarms',
          columns: ['id', 'hour', 'minute', 'weekdays_mask'],
        );
        expect(alarms, [
          if (mode == 'legacy')
            {'id': 'migrated_rec_4_0630_s0', 'hour': 6, 'minute': 30, 'weekdays_mask': 4},
          if (mode == 'unified') {'id': 'own', 'hour': 8, 'minute': 5, 'weekdays_mask': 1},
        ]);
      }
    }
  });

  test('malformed_inputs_preserve_current_errors', () async {
    await LocalDb.setCursor('health_export_through', 'before');
    final bad = File('${env.docs.path}/bad.db');
    await bad.writeAsString('not a database');
    final broken = File('${bad.path}.truncated');
    await broken.writeAsBytes(gzip.encode([1, 2, 3]).sublist(0, 12));
    final prefs = await allPrefs();
    for (final pair in [
      (
        '${bad.path}.missing',
        isA<FileSystemException>().having((e) => e.message, 'message', 'Backup file not found'),
      ),
      (bad.path, isA<DatabaseException>()),
      (broken.path, allOf(isA<ImportFormatException>(), isNot(isA<ImportStorageException>()))),
      (
        await zipped(bad.path),
        isA<ImportFormatException>().having(
          (e) => e.message,
          'message',
          'That file unpacked to something that is not an OpenStrap database.',
        ),
      ),
    ]) {
      final progress = RestoreProgress();
      await expectLater(LocalDb.importFromDbFile(pair.$1, progress: progress), throwsA(pair.$2));
      expect(progress.phase, 'opening backup');
      expect(progress.committed, isFalse);
      expect(progress.counts, isEmpty);
      expect(progress.days, 0);
      expect(progress.keysWritten, isEmpty);
      expect(progress.refusedPrefs, isEmpty);
      expect(progress.settings, isNull);
      expect(progress.settingsError, isNull);
      expect(await LocalDb.getCursor('health_export_through'), 'before');
      expect(await allPrefs(), prefs);
    }
  });

  test('fresh_pending_and_existing_settings_keep_precedence', () async {
    await setPrefs({'notif_water_interval': 90, 'gesture_double_tap': 'mark_moment'});
    final path = await LocalDb.exportCopy();
    for (final mode in ['fresh', 'existing', 'pending', 'onboarded', 'imported']) {
      await env.wipe();
      await LocalDb.instance;
      if (mode != 'fresh') await env.seedData();
      if (['pending', 'onboarded', 'imported'].contains(mode)) {
        await LocalDb.setCursor('backup_settings_pending', '1');
      }
      if (mode == 'imported') await LocalDb.setCursor('backup_settings_imported', '1');
      await setPrefs({
        'notif_water_interval': 60,
        'install_device_id': 'B',
        if (mode == 'onboarded') 'onboard.completed': true,
      });
      final result = await LocalDb.importFromDbFile(path);
      final prefs = await allPrefs();
      final replace = mode == 'fresh' || mode == 'pending';
      expect(prefs['notif_water_interval'], replace ? 90 : 60, reason: mode);
      expect(prefs['gesture_double_tap'], 'mark_moment');
      expect(prefs['install_device_id'], 'B');
      expect(result.keysWritten.contains('notif_water_interval'), replace);
      expect(await LocalDb.getCursor('backup_settings_imported'), '1');
      expect(await LocalDb.getCursor('backup_settings_pending'), isNull);
      await LocalDb.importFromDbFile(path);
      expect(await allPrefs(), prefs);
    }
  });

  test('failed_source_probe_releases_handles_and_scratch', () async {
    final broken = await zipped(await source('broken'));
    final path = await zipped(await source('valid'));
    final progress = RestoreProgress();
    final inspection = _InspectionFactory(databaseFactory);
    databaseFactoryOrNull = inspection;
    try {
      await expectLater(
        LocalDb.importFromDbFile(broken, progress: progress),
        throwsA(isA<DatabaseException>()),
      );
      final probe = inspection.opened.single;
      expect(probe.isOpen, isFalse, reason: 'the failed inspection must close its source');
      expect(await File(probe.path).parent.exists(), isFalse);
    } finally {
      databaseFactoryOrNull = inspection.delegate;
      for (final db in inspection.opened) {
        if (db.isOpen) await db.close();
      }
    }
    expect(progress.committed, isFalse);
    expect(progress.keysWritten, isEmpty);
    final entered = Completer<Database>(), release = Completer<void>();
    final error = StateError('failed merge');
    LocalDb.debugBeforeSourceReads = (db) async {
      entered.complete(db);
      await release.future;
      throw error;
    };
    final done = expectLater(
      LocalDb.importFromDbFile(path, progress: progress),
      throwsA(same(error)),
    );
    final src = await entered.future.timeout(const Duration(seconds: 10));
    final dir = File(src.path).parent;
    try {
      expect(dir.path, contains('openstrap_restore_'));
      expect(await dir.exists(), isTrue);
      expect(src.isOpen, isTrue);
    } finally {
      release.complete();
      await done;
      LocalDb.debugBeforeSourceReads = null;
    }
    expect(src.isOpen, isFalse);
    expect(await dir.exists(), isFalse);
    expect(progress.committed, isFalse);
    expect(progress.keysWritten, isEmpty);
    final db = await LocalDb.instance;
    expect(
      (await db.rawQuery('PRAGMA database_list')).map((r) => r['name']),
      isNot(contains('imp')),
    );
    expect((await LocalDb.importFromDbFile(path))['_days'], 1);
  });
}
