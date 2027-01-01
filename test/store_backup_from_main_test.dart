import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/compute/derivation_engine.dart';
import 'package:openstrap_edge/compute/profile.dart';
import 'package:openstrap_edge/data/backup_extras.dart';
import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/import/backup_crypto.dart';
import 'package:openstrap_edge/l10n/app_localizations.dart';
import 'package:openstrap_edge/state/app_state.dart';
import 'package:openstrap_edge/store/core/numbers.dart';
import 'package:openstrap_edge/store/core/open_file.dart';
import 'package:openstrap_edge/store/core/schema_upgrade.dart';
import 'package:openstrap_edge/store/core/store_state.dart';
import 'package:openstrap_edge/ui2/grammar.dart' show StatusCard;
import 'package:openstrap_edge/ui2/onboarding/welcome.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'backup/backup_support.dart';
import 'support/synthetic_day.dart';

const _day = '2026-07-15';
const _profile = Profile(ageYears: 32, weightKg: 72, heightCm: 176, sex: 'm');

Map<String, Object?> _row(int version, int time, String tag, {bool frozen = false}) => {
  'day_id': _day,
  'algo_version': version,
  'payload_json': jsonEncode({'tag': tag}),
  'computed_at': time,
  'finalized': frozen ? 1 : 0,
};

class _RestoringApp extends AppState {
  _RestoringApp() : super.forTesting();

  @override
  Future<int> importEdgeBackup(String path, {int? resetGeneration}) async =>
      throw const StoreRefused(StoreRestoring());
}

void main() {
  late BackupEnv env;
  var sequence = 0;
  setUpAll(() async => env = await BackupEnv.create('restore_main.db'));
  setUp(() async => env.wipe());
  tearDown(() {
    LocalDb.debugBeforePageCommit = null;
    LocalDb.debugRowByRowMerge = false;
    DerivationEngine.debugSecondHalfHook = null;
  });
  tearDownAll(() async => env.dispose());

  Future<File> source({
    int schema = kFoldedMainSchema,
    bool marked = false,
    bool pilot = false,
    int? ours,
    int? version,
    int time = 20,
    String? auxiliary,
    bool settings = false,
    bool series = false,
    bool frozen = false,
    bool reading = false,
  }) async {
    final file = File('${env.docs.path}/source-${sequence++}.db');
    final db = await openDatabase(file.path, singleInstance: false);
    try {
      await db.execute('PRAGMA user_version=$schema');
      if (marked) {
        await markBuildLine(db);
        if (ours != null) await db.update('build_line', {'our_algo': ours});
      }
      if (pilot) await db.execute('CREATE TABLE wake_meta(id INTEGER)');
      if (settings) {
        await db.execute('CREATE TABLE backup_prefs(key TEXT PRIMARY KEY,type TEXT,value TEXT)');
        await db.execute("INSERT INTO backup_prefs VALUES('notif_water_interval','int','90')");
      }
      if (auxiliary != null) {
        await db.execute('CREATE TABLE $auxiliary(algo_version INTEGER)');
        await db.execute('INSERT INTO $auxiliary VALUES(${kFoldedMainAlgo + 1})');
      }
      if (reading) {
        final second = SyntheticDay.sec(DateTime(2026, 7, 15, 8));
        await db.execute(
          'CREATE TABLE decoded_onehz(device_id TEXT, ts_ms INTEGER, rec_ts INTEGER, '
          'counter INTEGER, hr INTEGER)',
        );
        await db.insert('decoded_onehz', {
          'device_id': '',
          'rec_ts': second,
          'ts_ms': second * 1000,
          'counter': 1,
          'hr': 65,
        });
      }
      if (version != null) {
        await db.execute(
          'CREATE TABLE day_result(day_id TEXT,algo_version INTEGER,'
          'computed_at INTEGER,finalized INTEGER,payload_json TEXT,PRIMARY KEY(day_id,algo_version))',
        );
        await db.insert('day_result', _row(version, time, 'backup', frozen: frozen));
        if (series) {
          await db.execute(
            'CREATE TABLE metric_series_version(date TEXT PRIMARY KEY,algo_version INTEGER,source TEXT)',
          );
          await db.insert('metric_series_version', {
            'date': _day,
            'algo_version': version,
            'source': 'band',
          });
          await db.execute('CREATE TABLE metric_series(date TEXT,key TEXT,value REAL)');
          await db.insert('metric_series', {'date': _day, 'key': 'rhr', 'value': 58.0});
        }
      }
    } finally {
      await db.close();
    }
    return file;
  }

  Future<void> refused(File file, Matcher state) async {
    final progress = RestoreProgress();
    final bytes = await file.readAsBytes();
    var pages = 0;
    LocalDb.debugBeforePageCommit = (_) async {
      pages++;
    };
    try {
      await expectLater(
        LocalDb.importFromDbFile(file.path, progress: progress),
        throwsA(isA<StoreRefused>().having((e) => e.state, 'state', state)),
      );
    } finally {
      LocalDb.debugBeforePageCommit = null;
    }
    expect(pages, 0);
    expect(progress.phase, 'opening backup');
    expect(progress.committed, isFalse);
    expect(progress.counts, isEmpty);
    expect(progress.keysWritten, isEmpty);
    expect(progress.refusedPrefs, isEmpty);
    expect(progress.days, 0);
    expect(progress.settings, isNull);
    expect(progress.settingsError, isNull);
    expect(await file.readAsBytes(), bytes);
  }

  Future<File> gzipBackup(File raw) async =>
      File('${raw.path}.gz').writeAsBytes(gzip.encode(await raw.readAsBytes()));

  Future<File> decryptedBackup(File raw) async {
    final enc = File('${raw.path}.osbk'), plain = File('${raw.path}.out');
    await encryptBackupFile(raw, enc, 'fixture', iterations: 1000);
    await decryptBackupFile(enc, plain, 'fixture');
    addTearDown(() => plain.delete());
    return plain;
  }

  test('every_backup_wrapper_uses_one_verdict', () async {
    for (final pilot in [true, false]) {
      final raw = await source(pilot: pilot, version: 158);
      final bytes = await raw.readAsBytes();
      for (final file in [raw, await gzipBackup(raw), await decryptedBackup(raw)]) {
        await env.wipe();
        if (pilot) {
          await refused(file, isA<StoreFromPilot>());
        } else {
          final counts = await LocalDb.importFromDbFile(file.path);
          expect(counts['day_result'], 1);
          expect(counts['_days'], 1);
          expect((await LocalDb.dayResult(_day))!['payload_json'], '{"tag":"backup"}');
        }
      }
      expect(await raw.readAsBytes(), bytes);
    }
  });

  Future<void> checkRefusalOnFreshAndEstablishedStores(File input, Matcher state) async {
    await env.wipe();
    final file = File('${env.dbDir}/${LocalDb.dbName}');
    await refused(input, state);
    expect(await file.exists(), isFalse);
    await env.seedData();
    await LocalDb.setCursor('garmin_range_reconciled:test', 'before');
    await LocalDb.setCursor('health_export_through', 'before');
    final live = await LocalDb.instance;
    Future<List<Object>> snapshot() async => [
      for (final t in [
        'day_result',
        'metric_series_version',
        'store_identity',
        'compute_freshness',
        'sync_cursor',
      ])
        await live.query(t),
      await allPrefs(),
      await live.rawQuery('SELECT total_changes()'),
    ];
    final before = await snapshot();
    await refused(input, state);
    expect(await snapshot(), before);
  }

  test('refusal_precedes_every_live_write', () async {
    for (final (input, state) in [
      (await source(schema: kFoldedMainSchema + 1), isA<StoreUnknown>()),
      (await source(version: kFoldedMainAlgo + 1), isA<StoreUnknown>()),
      for (final t in kMainAlgorithmTables) (await source(auxiliary: t), isA<StoreUnknown>()),
      (await source(schema: kStoreSchemaVersion + 1, marked: true), isA<StoreNewerThanApp>()),
      (await source(schema: kStoreSchemaVersion, marked: true, ours: kAlgoVersion + 1),
          isA<StoreNewerThanApp>()),
      (await source(schema: kStoreSchemaVersion + 1, marked: true, pilot: true, settings: true),
          isA<StoreFromPilot>()),
    ]) {
      await checkRefusalOnFreshAndEstablishedStores(input, state);
    }
  });

  test('zero_schema_with_positive_algorithm_is_refused', () async {
    final input = await source(schema: 0, version: 100, settings: true);
    await checkRefusalOnFreshAndEstablishedStores(input, isA<StoreUnknown>());
    expect((await allPrefs()).containsKey('notif_water_interval'), isFalse);
  });

  const newer = 'This backup needs a newer version of the app.';
  const unknown = 'This version cannot read this file.';
  for (final (kind, fixture, message) in [
    ('unknown schema', () => source(schema: kFoldedMainSchema + 1, version: 158), unknown),
    ('malformed version zero', () => source(schema: 0, version: 100), unknown),
    ('newer main calculation', () => source(version: kFoldedMainAlgo + 1), newer),
    ('newer app', () => source(schema: kStoreSchemaVersion + 1, marked: true, version: 159), newer),
    ('pilot', () => source(pilot: true, version: 158), 'Your data has not been moved yet.'),
  ]) {
    testWidgets('runImport explains the refusal for $kind', (tester) async {
      final report = (await tester.runAsync(() async {
        final file = await fixture();
        final l = await AppLocalizations.delegate.load(const Locale('en'));
        return runImport(AppState.forTesting(), [file.path], l: l);
      }))!;
      expect(report.nothingLanded, isTrue);
      final result = report.files.single;
      expect(result.problem, isTrue);
      expect(result.summary, message);
      expect(report.readError, '${result.name}: $message');
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: SingleChildScrollView(child: ImportReport(report))),
        ),
      );
      final card = tester.widget<StatusCard>(find.byType(StatusCard).first);
      expect(card.why, report.readError);
      expect(card.fix, message == newer ? 'Update the app' : 'Try another file');
    });
  }

  testWidgets('runImport explains a restore already in progress', (tester) async {
    final report = (await tester.runAsync(() async {
      final file = await source(version: 158);
      return runImport(_RestoringApp(), [file.path]);
    }))!;
    expect(report.files.single.summary, 'A restore is already in progress.');
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: SingleChildScrollView(child: ImportReport(report))),
      ),
    );
    expect(
      tester.widget<StatusCard>(find.byType(StatusCard).first).fix,
      'Try again when the restore finishes.',
    );
  });

  test('settings_only_zero_schema_stays_accepted', () async {
    final settings = await source(schema: 0, settings: true);
    final progress = RestoreProgress();
    await LocalDb.importFromDbFile(settings.path, progress: progress);
    expect(progress.days, 0);
    expect(progress.keysWritten, {'notif_water_interval'});
    expect(progress.refusedPrefs, isEmpty);
    expect((await allPrefs())['notif_water_interval'], 90);
    expect(await LocalDb.dayResult(_day), isNull);
  });

  test('a future fold maps the day and its series once during either copy', () async {
    const numbers = MainNumbers(
      mergeBase: 'synthetic',
      sharedSchema: 66,
      sharedAlgo: 158,
      schema: [NumberMapping(67, 98), NumberMapping(68, 100)],
      algo: [NumberMapping(159, 165), NumberMapping(160, 166), NumberMapping(161, 167)],
    );
    for (final rowMode in [false, true]) {
      for (final local in [null, 164, 167]) {
        await env.wipe();
        final db = await LocalDb.instance;
        if (local != null) await db.insert('day_result', _row(local, 30, 'owned'));
        final file = await source(version: 161, series: true, reading: local == 164);
        final original = await file.readAsBytes();
        LocalDb.debugRowByRowMerge = rowMode;
        Future<Map<String, int>> copy() => LocalDb.debugMergeMainBackup(file.path, numbers);
        final counts = await copy();
        expect(counts['day_result'], local == 167 ? 0 : 1);
        final rows = await db.query('day_result', orderBy: 'algo_version');
        expect(rows.map((r) => r['algo_version']), [if (local == 164) 164, 167]);
        expect(await LocalDb.dayResultIds(161), isEmpty);
        expect(await LocalDb.dayResultIds(167), {_day});
        expect(await LocalDb.dayResultIds(168), isEmpty);
        expect((await db.query('decoded_onehz')).length, local == 164 ? 1 : 0);
        expect(rows.last['payload_json'], local == 167 ? '{"tag":"owned"}' : '{"tag":"backup"}');
        if (local == 164) expect(rows.first['payload_json'], '{"tag":"owned"}');
        final versions = await db.query('metric_series_version');
        if (local == 167) {
          expect(versions, isEmpty);
        } else {
          expect(versions.single['algo_version'], 167);
        }
        expect((await copy())[LocalDb.kRestoreChangedRowsKey], 0);
        expect(await file.readAsBytes(), original);
      }
    }
  });

  test('lineage_then_version_then_timestamp', () async {
    for (final rowMode in [false, true]) {
      LocalDb.debugRowByRowMerge = rowMode;
      for (final time in [10, 30]) {
        await env.wipe();
        final live = await LocalDb.instance;
        await live.insert('day_result', _row(100, 20, 'local'));
        await LocalDb.putMetricSeriesValue(_day, 'rhr', 61);
        await live.insert('metric_series_version', {
          'date': _day,
          'algo_version': 100,
          'source': 'band',
        }, conflictAlgorithm: ConflictAlgorithm.replace);
        final incoming = await source(version: 100, time: time, series: true);
        final counts = await LocalDb.importFromDbFile(incoming.path);
        final newer = time > 20;
        final served = (await LocalDb.dayResult(_day))!;
        expect(served['computed_at'], newer ? 30 : 20);
        expect(served['payload_json'], newer ? '{"tag":"backup"}' : '{"tag":"local"}');
        expect((await live.query('metric_series')).single['value'], newer ? 58 : 61);
        expect(counts['_days'], newer ? 1 : 0);
        expect(counts[LocalDb.kRestoreChangedRowsKey], newer ? 2 : 0);
        final again = await LocalDb.importFromDbFile(incoming.path);
        expect(again[LocalDb.kRestoreChangedRowsKey], 0);
      }
      await env.wipe();
      final ceiling = await LocalDb.instance;
      for (final v in [157, kAlgoVersion + 1, 158]) {
        await ceiling.insert('day_result', _row(v, 40, 'version $v'));
      }
      for (final served in [158, 157]) {
        expect((await LocalDb.dayResult(_day))!['algo_version'], served);
        expect((await LocalDb.recentDayResults(1)).single['algo_version'], served);
        await ceiling.delete('day_result', where: 'algo_version=?', whereArgs: [served]);
      }
      for (final local in [158, 159]) {
        await env.wipe();
        final live = await LocalDb.instance;
        await live.insert('day_result', _row(local, local == 158 ? 30 : 10, 'local'));
        await LocalDb.putMetricSeriesValue(_day, 'rhr', 61);
        final own = local == 158;
        final incoming = await source(
          version: own ? 159 : 158,
          schema: own ? 97 : 66,
          marked: own,
          series: true,
        );
        await LocalDb.importFromDbFile(incoming.path);
        expect(await live.query('day_result'), hasLength(2));
        expect((await live.query('metric_series')).single['value'], own ? 58 : 61);
        expect((await LocalDb.dayResult(_day))!['algo_version'], 159);
        expect((await LocalDb.recentDayResults(1)).single['algo_version'], 159);
      }
    }
  });

  Future<void> checkFrozenMerge(File incoming) async {
    final live = await LocalDb.instance;
    await live.insert('day_result', _row(100, 10, 'local', frozen: true));
    await LocalDb.putMetricSeriesValue(_day, 'rhr', 61);
    final before = await live.query('day_result');
    final counts = await LocalDb.importFromDbFile(incoming.path);
    for (final key in ['day_result', '_days', LocalDb.kRestoreChangedRowsKey]) {
      expect(counts[key], 0, reason: key);
    }
    expect(await live.query('day_result'), before);
    expect((await live.query('metric_series')).single['value'], 61);
  }

  for (final (engine, rowMode) in [('attached', false), ('row copy', true)]) {
    for (final (wrapper, wrap) in [('gzip', gzipBackup), ('already decrypted', decryptedBackup)]) {
      test('$engine protects a frozen key during restore ($wrapper)', () async {
        LocalDb.debugRowByRowMerge = rowMode;
        final raw = await source(version: 100, time: 30, series: true);
        await checkFrozenMerge(await wrap(raw));
      });
    }

    for (final version in [kAlgoVersion, kAlgoVersion - 1]) {
      test('$engine restores a real day and trends over a skip marker (v$version)', () async {
        LocalDb.debugRowByRowMerge = rowMode;
        final live = await LocalDb.instance;
        await DerivationEngine().debugMarkDaySkipped(_day, 0, 0, reason: 'timeout');
        final skipped = (await live.query('day_result')).single;
        expect(skipped['skipped'], 1);
        expect(skipped['computed_at'], greaterThan(20));
        final backup = await source(
          schema: 97,
          marked: true,
          version: version,
          frozen: true,
          series: true,
        );
        final counts = await LocalDb.importFromDbFile(backup.path);
        final restored = (await live.query(
          'day_result',
          where: 'algo_version=?',
          whereArgs: [version],
        )).single;
        expect(restored['payload_json'], '{"tag":"backup"}');
        expect(restored['skipped'], 0);
        expect(restored['finalized'], 1);
        expect((await live.query('metric_series')).single['value'], 58);
        expect((await live.query('metric_series_version')).single['algo_version'], version);
        expect(counts['_days'], 1);
        expect(counts[LocalDb.kRestoreChangedRowsKey], 3);
      });
    }

    test('$engine replaces conflicting content at an equal timestamp', () async {
      LocalDb.debugRowByRowMerge = rowMode;
      final live = await LocalDb.instance;
      await live.insert('day_result', _row(100, 20, 'local'));
      final incoming = await source(version: 100, time: 20);
      final counts = await LocalDb.importFromDbFile(incoming.path);
      final row = (await live.query('day_result')).single;
      expect(row['payload_json'], '{"tag":"backup"}');
      expect(row['computed_at'], 20);
      expect(row['finalized'], 0);
      for (final key in ['day_result', '_days', LocalDb.kRestoreChangedRowsKey]) {
        expect(counts[key], 1, reason: key);
      }
    });
  }

  test('merge_protects_frozen_keys_but_copy_replaces_the_set', () async {
    for (final rowMode in [false, true]) {
      await env.wipe();
      LocalDb.debugRowByRowMerge = rowMode;
      await checkFrozenMerge(await source(version: 100, time: 30, series: true));
      final live = await LocalDb.instance;
      await LocalDb.importFromDbFile((await source(version: 101)).path);
      expect(await live.query('day_result'), hasLength(2));
    }
    final db = await LocalDb.instance;
    await db.delete('day_result');
    await db.insert('day_result', _row(100, 30, 'backup'));
    final backup = await LocalDb.exportCopy();
    await db.update('day_result', _row(100, 10, 'local', frozen: true));
    await LocalDb.setCursor('destination-only', '1');
    await LocalDb.restoreStoreCopy(backup, freeBytes: () async => 1 << 30);
    expect(await LocalDb.getCursor('destination-only'), isNull);
    expect((await LocalDb.dayResult(_day))!['computed_at'], 30);
    expect((await LocalDb.dayResult(_day))!['payload_json'], '{"tag":"backup"}');
  });

  test('mapped_day_with_readings_runs_once', () async {
    // A Wednesday with a 45-minute waking interval between two sleep bouts.
    final night = SyntheticDay(DateTime(2026, 7, 15));
    final waking = DateTime(2026, 7, 15, 2);
    final back = waking.add(const Duration(minutes: 45));
    for (var t = SyntheticDay.sec(waking); t < SyntheticDay.sec(back); t++) {
      // Take the waking physiology from the same synthetic day's morning.
      final awake = t + 8 * 3600;
      night.hr[t] = night.hr[awake]!;
      night.accel[t] = night.accel[awake]!;
      night.rr[t] = night.rr[awake]!;
    }
    for (final (raw, samples) in night.primaryBatches()) {
      await LocalDb.commitSyncBatch(raw, samples, deviceFamily: 'gen4');
    }
    final live = await LocalDb.instance;
    final edge = SyntheticDay.sec(DateTime(2026, 7, 19));
    await live.insert('decoded_onehz', {
      'device_id': '',
      'rec_ts': edge,
      'ts_ms': edge * 1000,
      'counter': 200000,
      'hr': 65,
    });
    await live.insert('day_result', _row(158, 20, 'main', frozen: true));
    final path = await LocalDb.exportCopy();
    final backup = await openDatabase(path, singleInstance: false);
    try {
      await backup.execute('DROP TABLE build_line');
      await backup.execute('PRAGMA user_version=66');
    } finally {
      await backup.close();
    }
    await env.wipe();
    var calls = 0;
    DerivationEngine.debugSecondHalfHook = (day) async {
      if (day == _day) calls++;
    };
    await LocalDb.importFromDbFile(path);
    expect((await LocalDb.dayResult(_day))!['algo_version'], 158);
    Future<int> derive() => DerivationEngine().runDays(_profile, {_day}, force: false);
    expect(await derive(), 1);
    final first = (await LocalDb.dayResult(_day))!;
    expect(first['algo_version'], kAlgoVersion);
    expect(first['finalized'], 1);
    final window = jsonDecode(first['window_json'] as String) as Map;
    expect(window['onset_ms'], lessThan(waking.millisecondsSinceEpoch));
    expect(window['offset_ms'], greaterThan(back.millisecondsSinceEpoch));
    final db = await LocalDb.instance;
    expect(
      (await db.query(
        'metric_series_version',
        where: 'date=?',
        whereArgs: [_day],
      )).single['algo_version'],
      kAlgoVersion,
    );
    expect(calls, 1);
    await LocalDb.importFromDbFile(path);
    expect(await derive(), 0);
    expect(await LocalDb.dayResult(_day), first);
    expect(calls, 1);
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('without_readings_the_mapped_result_survives', () async {
    for (final marked in [false, true]) {
      await env.wipe();
      final version = marked ? 159 : 158;
      final file = await source(
        schema: marked ? 97 : 66,
        marked: marked,
        version: version,
        series: true,
      );
      final before = await file.readAsBytes();
      var calls = 0;
      DerivationEngine.debugSecondHalfHook = (day) async {
        if (day == _day) calls++;
      };
      for (var i = 0; i < 2; i++) {
        await LocalDb.importFromDbFile(file.path);
        expect(await DerivationEngine().runDays(_profile, {_day}, force: false), 0);
      }
      final live = await LocalDb.instance;
      final row = (await live.query('day_result')).single;
      expect(row['payload_json'], '{"tag":"backup"}');
      expect(row['computed_at'], 20);
      expect(row['algo_version'], version);
      expect((await live.query('metric_series_version')).single['algo_version'], version);
      expect(calls, 0);
      expect(await file.readAsBytes(), before);
    }
  });
}
