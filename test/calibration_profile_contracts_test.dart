import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/compute/step_calibration_fit.dart';
import 'package:openstrap_edge/data/db.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

StepCalibrationRun _run(
  int expected,
  int raw, {
  StepCategory category = StepCategory.brisk,
  StepReference? reference,
}) => StepCalibrationRun(
  category: category,
  reference:
      reference ??
      (category == StepCategory.everyday
          ? StepReference.phonePedometer
          : StepReference.wearerCount),
  expectedSteps: expected,
  rawSteps: raw,
  cadenceSpm: 110,
  peakToPeakG: null,
  confidence: null,
);

void main() {
  late String backup;
  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    LocalDb.dbName = 'u06_contracts.db';
    backup = p.join(await databaseFactory.getDatabasesPath(), 'u06_source.db');
  });
  Future<void> reset() async {
    await LocalDb.close();
    final dir = await databaseFactory.getDatabasesPath();
    await databaseFactory.deleteDatabase(p.join(dir, LocalDb.dbName));
    await databaseFactory.deleteDatabase(backup);
  }

  setUp(reset);
  tearDown(reset);

  test('gain_fit_uses_admitted_sums_and_inclusive_bounds', () async {
    const brisk = StepCategory.brisk;
    const daily = StepCategory.everyday;
    final now = DateTime.utc(2026, 5, 1);
    final fit = estimateLiveStepGain(brisk, [
      _run(100, 120),
      _run(200, 160),
      _run(100, 201),
      _run(100, 100, category: StepCategory.slow),
    ], now: now);
    expect(fit.nRuns, 2);
    expect(fit.gain, closeTo(300 / 280, 1e-12));
    expect(fit.updatedAt, now);
    expect(fittedGain(brisk, []), isNull);
    final empty = estimateLiveStepGain(brisk, [], now: now);
    expect((empty.gain, empty.nRuns, empty.isCalibrated), (1.0, 0, false));

    for (final run in [
      _run(100, 200),
      _run(100, 50),
      _run(5, 100, category: daily),
      _run(100, 100, category: daily),
    ]) {
      expect(stepRunRejection(run), isNull);
    }
    for (final run in [
      _run(100, 201),
      _run(101, 50),
      _run(4, 100, category: daily),
      _run(101, 100, category: daily),
      _run(100, 100, reference: StepReference.phonePedometer),
      _run(100, 100, category: daily, reference: StepReference.wearerCount),
    ]) {
      expect(stepRunRejection(run), isNotNull);
    }
    for (final (category, low, high) in [
      (brisk, 0.5, 2.0),
      (daily, 0.05, 1.0),
    ]) {
      expect((gainFloor(category), gainCeiling(category)), (low, high));
      for (final value in [low, high, low - 1e-6, high + 1e-6]) {
        await LocalDb.putLiveStepGainProfile(
          LiveStepGainProfile(
            version: 101,
            category: category,
            gain: value,
            nRuns: 1,
            updatedAt: now,
          ),
        );
        expect(
          (await LocalDb.liveStepGainProfile(category))?.gain,
          value == low || value == high ? value : null,
        );
      }
    }
  });

  test('counter_and_gain_versions_keep_distinct_storage_keys', () async {
    expect(StepCategory.values.map((c) => c.key), [
      'slow',
      'brisk',
      'jog',
      'everyday',
    ]);
    expect(StepCategory.parse('unknown'), isNull);
    final db = await LocalDb.instance;
    for (var i = 0; i < 2; i++) {
      await LocalDb.bankLiveStepCalibrationRun(_run(100, 120), runTs: 1000);
    }
    final run = (await db.query('live_step_calibration_run')).single;
    expect(
      [
        run['reference'],
        run['counter_version'],
        run['p2p_g'],
        run['confidence'],
      ],
      ['wearerCount', 2, null, null],
    );
    final profile = (await db.query('live_step_calibration')).single;
    expect(
      [profile['version'], profile['n_runs'], profile['gain']],
      [101, 1, 100 / 120],
    );
    await LocalDb.putLiveStepCalibrationRun(
      _run(50, 100, category: StepCategory.everyday),
      runTs: 2000,
    );
    for (final (i, change) in <Map<String, Object?>>[
      {'counter_version': null},
      {'counter_version': 1},
      {'category': 'unknown'},
      {'reference': 'unknown'},
    ].indexed) {
      await db.insert('live_step_calibration_run', {
        ...run,
        ...change,
        'run_ts': 3000 + i,
      });
    }
    final runs = await LocalDb.liveStepCalibrationRuns();
    expect(runs.map((r) => r.reference), [
      StepReference.phonePedometer,
      StepReference.wearerCount,
    ]);
    await db.update('live_step_calibration', {'version': 100});
    expect(await LocalDb.liveStepGainProfile(StepCategory.brisk), isNull);
  });

  test('restore_prefers_more_distinct_folded_days_and_local_ties', () async {
    const a = '2026-05-01', b = '2026-05-02', c = '2026-05-03';
    const key = 'sleep_user_profile';
    String payload(List<Object?> days, [String marker = 'R']) =>
        jsonEncode({'folded_days': days, 'marker': marker});
    final local = payload([a, b], 'L');
    for (final forceRows in [false, true]) {
      for (final (left, right, wins) in [
        (local, payload([a, a, 7]), false),
        (local, payload([b, c, c, null]), false),
        (local, payload([a, b, c, c]), true),
        (local, '{"nights":99}', false),
        (local, '{', false),
        ('{', payload([a]), true),
      ]) {
        await reset();
        await LocalDb.putBaseline(key, left);
        final src = await databaseFactory.openDatabase(backup);
        try {
          await src.execute(
            'CREATE TABLE baselines (key TEXT PRIMARY KEY, payload_json TEXT, updated_at INTEGER)',
          );
          await src.insert('baselines', {
            'key': key,
            'payload_json': right,
            'updated_at': 1,
          });
        } finally {
          await src.close();
        }
        for (var replay = 0; replay < 2; replay++) {
          if (forceRows) {
            await LocalDb.debugMergeRowByRow(backup);
          } else {
            await LocalDb.importFromDbFile(backup);
          }
          expect(
            (await LocalDb.baseline(key))?['payload_json'],
            wins ? right : left,
            reason: 'rows=$forceRows replay=$replay input=$right',
          );
        }
      }
    }
  });
}
