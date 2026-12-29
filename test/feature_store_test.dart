import 'dart:convert';
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/coach/coach_db.dart';
import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/data/recent_slice.dart';
import 'package:openstrap_edge/data/restore_classification.dart';
import 'package:openstrap_edge/store/core/tables.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'backup/backup_support.dart';

Future<Set<String>> _tables(Database db) async => {
  for (final r in await db.rawQuery(
      "SELECT name FROM sqlite_master WHERE type='table' AND name NOT LIKE 'sqlite_%' "
      "AND name != 'android_metadata'"))
    r['name'] as String,
};

void main() {
  late BackupEnv env;
  setUpAll(() async => env = await BackupEnv.create('feature_store.sqlite'));
  tearDownAll(() async => env.dispose());
  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    await env.wipe();
  });
  tearDown(() async {
    LocalDb.debugForceAttachExport = false;
    await CoachDb.close();
  });

  test('fresh_tables_have_one_creator', () async {
    final db = await LocalDb.instance;
    final old = Process.runSync('git', [
      'show', 'ef89f0d4c78ffc1306750c0b24c7630986c4c522:lib/data/restore_classification.dart',
    ]);
    expect(old.exitCode, 0);
    final legacy = RegExp("'(\\w+)': RestoreClass[.]")
        .allMatches(old.stdout as String).map((m) => m[1]!).toSet()
      ..remove('build_line');
    expect(legacy, containsAll(['journal', 'alarm_schedule', 'decoded_onehz']));
    final names = await _tables(db);
    expect(names, containsAll(['dev_log', 'build_line']));
    expect(names, everyElement(isIn(kRestoreClassification.keys)));
    expect(names, everyElement(isIn(kSliceTables.keys)));
    void check(List<FeatureStore> stores) => validateStores(stores, legacy, names);
    check(kFeatureStores);
    names.add('surprise');
    expect(() => check(kFeatureStores), throwsStateError);
    names.remove('surprise');
    expect(() => check([...kFeatureStores, kFeatureStores.first]), throwsStateError);
    legacy.add('dev_log');
    expect(() => check(kFeatureStores), throwsStateError);
  });

  test('growth_requires_expiry_or_yearly_bytes', () {
    void check(Growth growth) => validateStores([
      FeatureStore('example', tables: [
        StoredTable('example', StoredKind.record, create: 'CREATE TABLE IF NOT EXISTS example (id INTEGER PRIMARY KEY)',
            mergeKey: ['id'], growth: growth),
      ]),
    ], {}, {'example'});
    check(const KeptForever(bytesPerYear: 1024));
    expect(() => check(const KeptForever(bytesPerYear: 0)), throwsStateError);
    expect(() => check(const KeptFor(Duration.zero)), throwsStateError);
  });

  test('missing_feature_columns_repair_twice', () async {
    final db = await LocalDb.instance;
    final marker = await db.query('build_line');
    await db.execute('DROP TABLE dev_log');
    await db.execute('CREATE TABLE dev_log (id INTEGER PRIMARY KEY, at_ms INTEGER NOT NULL)');
    await db.insert('dev_log', {'at_ms': 1234});
    for (var pass = 0; pass < 2; pass++) {
      await LocalDb.close();
      LocalDb.lastRebuild = null;
      final next = await LocalDb.instance;
      expect(LocalDb.lastRebuild, isNull);
      expect(await next.getVersion(), 97);
      expect(await next.query('build_line'), marker);
      expect((await next.query('dev_log')).single, {
        'id': 1, 'at_ms': 1234, 'stage': null, 'outcome': null,
      });
    }
  });

  test('private_tables_stay_out_of_coach_and_reports', () async {
    final db = await LocalDb.instance;
    await db.insert('dev_log', {'at_ms': 173, 'stage': 83, 'outcome': 7});
    final refused = jsonDecode(await CoachDb.runCoachSql('SELECT * FROM dev_log'));
    expect(refused['error'], isNotNull);
    await db.execute('DROP VIEW v_insights');
    await db.execute('CREATE VIEW v_insights AS SELECT * FROM dev_log');
    await CoachDb.close();
    await expectLater(CoachDb.debugAssertAllowedBtrees('SELECT * FROM v_insights'),
        throwsA(isA<SqlGuardError>()));
    await CoachDb.close();
    await db.execute('DROP VIEW v_insights');
    await db.execute('CREATE VIEW v_insights AS SELECT * FROM notifications');
    Future<void> empty(String path) async {
      final copy = await databaseFactory.openDatabase(path,
          options: OpenDatabaseOptions(readOnly: true, singleInstance: false));
      try {
        expect(await _tables(copy), isNot(contains('dev_log')));
      } finally {
        await copy.close();
      }
    }
    await empty(await exportRecentSlice());
    for (final attach in [true, false]) {
      LocalDb.debugForceAttachExport = attach;
      for (final preferences in [true, false]) {
        await empty(await LocalDb.exportCopy(includePrefs: preferences));
      }
    }
    expect((await db.query('dev_log')).single['stage'], 83);
  });

  test('dev_log_is_private_running_state', () async {
    final log = storedTables.singleWhere((t) => t.name == 'dev_log');
    expect(log.privateWords, isTrue);
    expect(log.kind, StoredKind.running);
    expect((log.growth as KeptFor).age, const Duration(days: 30));
    final db = await databaseFactory.openDatabase(inMemoryDatabasePath);
    addTearDown(db.close);
    await db.transaction((txn) => repairFeatureTables(txn, dev: false));
    expect(await _tables(db), isNot(contains('dev_log')));
    await db.transaction((txn) => repairFeatureTables(txn, dev: true));
    expect(await _tables(db), contains('dev_log'));
  });
}
