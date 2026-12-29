import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/coach/coach_db.dart';
import 'package:openstrap_edge/data/db.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late String path;
  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    LocalDb.dbName = 'u15_features.sqlite';
    path = p.join(await databaseFactory.getDatabasesPath(), LocalDb.dbName);
    await databaseFactory.deleteDatabase(path);
  });
  tearDown(() async {
    await CoachDb.close();
    await LocalDb.close();
    await databaseFactory.deleteDatabase(path);
  });

  Future<Database> reopen() async {
    await LocalDb.close();
    LocalDb.lastRebuild = null;
    final db = await LocalDb.instance;
    expect(LocalDb.lastRebuild, isNull);
    expect(await db.getVersion(), LocalDb.schemaVersion);
    return db;
  }

  test('alarm_upgrade_keeps_weekdays_and_defaults', () async {
    final seed = await databaseFactory.openDatabase(path,
        options: OpenDatabaseOptions(version: 49, onCreate: (db, _) async {}));
    await seed.close();
    final db = await reopen();
    expect(await db.query('alarms'), isEmpty);
    await db.insert('alarm_schedule', {'weekday': 2, 'hour': 6, 'minute': 15});
    await expectLater(db.insert('alarm_schedule',
        {'weekday': 2, 'hour': 7, 'minute': 10}), throwsA(isA<DatabaseException>()));
    final saved = await (await reopen()).query('alarm_schedule');
    expect(saved.single, {
      'weekday': 2, 'hour': 6, 'minute': 15, 'enabled': 1,
      'smart_window_minutes': 0,
    });
  });

  test('same_version_feature_repair_is_repeatable', () async {
    final db = await reopen();
    await db.execute('DROP TABLE breathing_session');
    await db.execute('DROP TABLE strength_set');
    await db.execute('CREATE TABLE breathing_session (started_at INTEGER PRIMARY KEY, '
        'ended_at INTEGER NOT NULL, pattern TEXT NOT NULL, seconds INTEGER NOT NULL, '
        'coherence REAL, confidence REAL)');
    await db.execute("INSERT INTO breathing_session VALUES (1,61,'slow',60,0.5,NULL)");
    for (var i = 0; i < 2; i++) {
      final repaired = await reopen();
      expect(await repaired.query('strength_set'), isEmpty);
      expect((await repaired.query('breathing_session')).single, {
        'started_at': 1, 'ended_at': 61, 'pattern': 'slow', 'seconds': 60,
        'coherence': 0.5, 'confidence': null, 'pre_rmssd': null, 'post_rmssd': null,
      });
    }
  });

  test('journal_metric_keeps_order_and_nullability', () async {
    final db = await reopen();
    final columns = await db.rawQuery('PRAGMA table_info(journal_metric)');
    expect(columns.map((c) => (c['name'], c['pk'], c['notnull'])), [
      ('date', 1, 1), ('field', 2, 1), ('value', 0, 1),
      ('at_min', 0, 0), ('updated_at', 0, 1),
    ]);
    final index = await db.rawQuery('PRAGMA index_info(idx_journal_metric_field)');
    expect(index.map((c) => c['name']), ['field', 'date']);
    await db.insert('journal', {'date': '2026-12-01', 'updated_at': 1});
    final row = (await db.query('journal')).single;
    expect([row['tags_json'], row['note']], ['[]', '']);
  });

  test('coach_views_keep_the_derived_allowlist', () async {
    final db = await reopen();
    final views = await db.rawQuery(
        "SELECT name FROM sqlite_master WHERE type='view' AND name GLOB 'v_*'");
    expect(views.map((v) => v['name']), unorderedEquals([
      'v_metric', 'v_daily', 'v_series', 'v_hypnogram', 'v_sessions',
      'v_baselines', 'v_insights', 'v_ecg_readings',
    ]));
    await db.insert('metric_series', {'date': '2026-12-01', 'key': 'rhr', 'value': 51.0});
    Future<Map> query(String sql) async =>
        jsonDecode(await CoachDb.runCoachSql(sql, scores: true)) as Map;
    final result = await query('SELECT resting_hr, hrv FROM v_daily');
    expect((result['rows'] as List).single, {'resting_hr': 51.0, 'hrv': null});
    for (final table in ['decoded_onehz', 'raw_records', 'journal']) {
      expect((await query('SELECT * FROM $table'))['error'], isNotNull);
    }
  });
}
