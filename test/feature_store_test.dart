import 'dart:convert';
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/coach/coach_db.dart';
import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/data/recent_slice.dart';
import 'package:openstrap_edge/data/restore_classification.dart';
import 'package:openstrap_edge/store/core/derivation_identity.dart' show kAlgoVersion;
import 'package:openstrap_edge/store/core/open_file.dart';
import 'package:openstrap_edge/store/core/tables.dart';
import 'package:sqflite_common/sqflite_logger.dart';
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
    // The original restore inventory blob survives rebases of its parent.
    final old = Process.runSync('git', [
      'cat-file', 'blob', '97bb3984dafe1ada8f23935ac08e63aa86c41966',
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

  test('failed_build_line_stamp_rolls_back_dev_log_repair', () async {
    final db = await databaseFactory.openDatabase(inMemoryDatabasePath);
    addTearDown(db.close);
    await db.execute(buildLineTable.create);
    await db.execute("CREATE TRIGGER reject_stamp BEFORE INSERT ON build_line "
        "BEGIN SELECT RAISE(ABORT, 'stamp rejected'); END");
    await expectLater(
      db.transaction((txn) => repairStoreOnOpen(txn, dev: true)),
      throwsA(isA<DatabaseException>().having(
          (e) => e.toString(), 'message', contains('stamp rejected'))),
    );
    expect(await _tables(db), isNot(contains('dev_log')));
  });

  test('same_version_reopen_refreshes_stale_algorithm', () async {
    final db = await LocalDb.instance;
    final marker = (await db.query('build_line')).single;
    expect(marker['our_algo'], kAlgoVersion);
    expect(await db.update('build_line', {'our_algo': kAlgoVersion - 1}), 1);
    await LocalDb.close();
    LocalDb.lastRebuild = null;
    final reopened = await LocalDb.instance;
    expect(LocalDb.lastRebuild, isNull);
    expect(await reopened.getVersion(), LocalDb.schemaVersion);
    expect(await reopened.query('build_line'), [marker]);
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
      expect(await next.getVersion(), LocalDb.schemaVersion);
      expect(await next.query('build_line'), marker);
      expect((await next.query('dev_log')).single, {
        'id': 1, 'at_ms': 1234, 'stage': null, 'outcome': null,
      });
    }
  });

  test('private_tables_stay_out_of_coach_and_reports', () async {
    final routes = <String>[];
    final previous = databaseFactory;
    // ignore: experimental_member_use
    databaseFactory = SqfliteDatabaseFactoryLogger(
      previous,
      options: SqfliteLoggerOptions(
        type: SqfliteDatabaseFactoryLoggerType.invoke,
        log: (event) {
          if (event is! SqfliteLoggerInvokeEvent) return;
          final args = event.arguments;
          if (args is! Map || args['sql'] is! String) return;
          final sql = args['sql'] as String;
          if (sql.startsWith('VACUUM INTO')) routes.add('vacuum');
          if (sql.startsWith('ATTACH DATABASE')) routes.add('attach');
        },
      ),
    );
    addTearDown(() async {
      await LocalDb.close();
      databaseFactory = previous;
    });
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
        routes.clear();
        await empty(await LocalDb.exportCopy(includePrefs: preferences));
        expect(routes, [attach ? 'attach' : 'vacuum'],
            reason: 'includePrefs=$preferences, forceAttach=$attach');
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

  // why: zone history travels with a full copy and nothing else does; a claim
  //      from another phone would suppress this one's action (data spec, D7/D8).
  // catches: a claim described as a record; either table in a report, a slice
  //      or the coach; zone history lost when a damaged file is rebuilt.
  test('claims_stay_here_and_zones_travel_in_full_copies', () async {
    final db = await LocalDb.instance;
    const span = {'start_ms': 1790000000000, 'zone_id': 'Asia/Tokyo', 'offset_min': 540};
    const claim = {'feature': 'journal', 'key': 'a', 'at_ms': 1,
        'forget_after_ms': 1790000000000};
    await db.insert('zone_span', span);
    await db.insert('feature_claim', claim);
    for (final name in ['zone_span', 'feature_claim']) {
      final table = storedTables.singleWhere((t) => t.name == name);
      expect(table.kind, name == 'zone_span' ? StoredKind.record : StoredKind.claim);
      expect(table.privateWords, isTrue, reason: name);
      expect(jsonDecode(await CoachDb.runCoachSql('SELECT * FROM $name'))['error'],
          isNotNull, reason: name);
      expect(kSliceTables[name]!.$1, SliceKeep.none);
    }
    expect((storedTables.singleWhere((t) => t.name == 'feature_claim').growth
        as KeptFor).age, const Duration(days: 14));
    expect(LocalDb.salvageTablesForTest, contains('zone_span'));
    expect(LocalDb.salvageTablesForTest, isNot(contains('feature_claim')));

    Future<Set<String>> tablesIn(String path) async {
      final copy = await databaseFactory.openDatabase(path,
          options: OpenDatabaseOptions(readOnly: true, singleInstance: false));
      try {
        return await _tables(copy);
      } finally {
        await copy.close();
      }
    }
    expect((await tablesIn(await exportRecentSlice()))
        .intersection({'zone_span', 'feature_claim'}), isEmpty);
    final backup = await LocalDb.exportCopy(includePrefs: true);
    expect((await tablesIn(backup)).intersection({'zone_span', 'feature_claim'}),
        {'zone_span'});

    // An older or edited file may still carry claims. They are refused.
    final edited = await databaseFactory.openDatabase(backup,
        options: OpenDatabaseOptions(singleInstance: false));
    await edited.execute('CREATE TABLE feature_claim (feature TEXT, key TEXT, '
        'at_ms INTEGER, forget_after_ms INTEGER)');
    await edited.insert('feature_claim', claim);
    await edited.close();
    await LocalDb.wipeAll();
    expect(await (await LocalDb.instance).query('zone_span'), isEmpty);
    await LocalDb.importFromDbFile(backup);
    expect(await (await LocalDb.instance).query('zone_span'), [span]);
    expect(await (await LocalDb.instance).query('feature_claim'), isEmpty);
  });
}
