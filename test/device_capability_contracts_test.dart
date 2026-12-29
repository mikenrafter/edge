import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/band/core/device_catalogue.dart' as core;
import 'package:openstrap_edge/band/core/neutral_sample.dart' as domain;
import 'package:openstrap_edge/ble/adapters/_registry.dart';
import 'package:openstrap_edge/ble/adapters/adapter.dart';
import 'package:openstrap_edge/compute/inputs/canonical.dart';
import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_protocol/openstrap_protocol.dart' show Cmd, revision1;
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

// The pre-extraction discovery order, with cadence in seconds. A declared
// variable-duration signal has zero cadence and still belongs in the map.
const _expected = <(String, String, String, Map<String, int>)>[
  (
    'gen4',
    'WHOOP 4',
    'wearable',
    {
      'hr1Hz': 1,
      'rrIntervals': 1,
      'accel1Hz': 1,
      'ppgRedIr': 1,
      'skinTempRaw': 1,
    },
  ),
  (
    'gen5',
    'WHOOP 5',
    'wearable',
    {
      'hr1Hz': 1,
      'rrIntervals': 1,
      'accel1Hz': 1,
      'ppgRedIr': 1,
      'skinTempRaw': 1,
    },
  ),
  (
    'ble_hrs',
    'Bluetooth heart rate sensor',
    'workoutSensor',
    {'hrSparse': 1, 'rrIntervals': 1},
  ),
  (
    'oura',
    'Oura Ring',
    'wearable',
    {
      'hrSparse': 300,
      'rrIntervals': 0,
      'skinTempC': 0,
      'deviceStages': 0,
      'deviceHrv': 300,
      'deviceSpo2': 1,
    },
  ),
  (
    'polar_loop',
    'Polar Loop',
    'wearable',
    {'hrSparse': 300, 'steps': 86400, 'deviceStages': 0, 'vendorScalars': 0},
  ),
  (
    'polar_pmd',
    'Polar sensor',
    'workoutSensor',
    {'hrSparse': 1, 'rrIntervals': 1},
  ),
  ('coros', 'Coros watch', 'workoutSensor', {'hrSparse': 1, 'rrIntervals': 1}),
  (
    'ultrahuman',
    'Ultrahuman Ring Air',
    'wearable',
    {
      'hrSparse': 300,
      'steps': 86400,
      'skinTempC': 300,
      'activityLevel': 300,
      'deviceHrv': 86400,
      'deviceSpo2': 86400,
    },
  ),
  (
    'miband234',
    'Mi Band 2/3',
    'wearable',
    {'hrSparse': 60, 'steps': 86400, 'deviceStages': 60},
  ),
  (
    'helio_strap',
    'Amazfit Helio Strap',
    'wearable',
    {
      'hrSparse': 60,
      'steps': 60,
      'skinTempC': 60,
      'deviceStress': 60,
      'deviceHrv': 120,
      'deviceResp': 1800,
      'deviceSpo2': 300,
      'deviceStages': 0,
      'vendorScalars': 0,
    },
  ),
  (
    'pebble',
    'Pebble',
    'wearable',
    {'hrSparse': 60, 'steps': 86400, 'deviceStages': 0},
  ),
  (
    'colmi',
    'Colmi ring',
    'wearable',
    {
      'hrSparse': 300,
      'steps': 86400,
      'skinTempC': 1800,
      'deviceHrv': 86400,
      'deviceStages': 0,
      'deviceSpo2': 86400,
      'deviceStress': 86400,
    },
  ),
  (
    'garmin',
    'Garmin watch',
    'wearable',
    {
      'hrSparse': 60,
      'steps': 86400,
      'deviceStages': 0,
      'deviceHrv': 86400,
      'deviceResp': 86400,
      'deviceSpo2': 86400,
      'deviceStress': 86400,
    },
  ),
  ('thermometer', 'Bluetooth thermometer', 'healthMeasurement', {}),
  ('miscale_bc', 'Mi Body Composition Scale', 'healthMeasurement', {}),
  ('miscale2', 'Mi Smart Scale 2', 'healthMeasurement', {}),
];

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    LocalDb.dbName = 'device_capabilities.db';
  });
  setUp(() async {
    await LocalDb.close();
    final dir = await databaseFactory.getDatabasesPath();
    await databaseFactory.deleteDatabase(p.join(dir, LocalDb.dbName));
  });
  tearDown(() async {
    LocalDb.sessionSensorSources = {};
    await LocalDb.close();
  });

  test('catalogue_matches_every_registered_adapter', () {
    expect(kBandRegistry.map((e) => e.id), _expected.map((e) => e.$1));
    expect(kAdapterSignals.keys.toSet(), _expected.map((e) => e.$1).toSet());
    for (final (id, label, category, signals) in _expected) {
      final entry = kBandRegistry.singleWhere((e) => e.id == id);
      expect(entry.label, label, reason: id);
      expect(entry.category.name, category, reason: id);
      expect(categoryOf(id), entry.category);
      expect(
        {
          for (final e in kAdapterSignals[id]!.entries)
            e.key.name: e.value.inSeconds,
        },
        signals,
        reason: id,
      );
      expect(
        declaredSignals(id).map((s) => s.name).toSet(),
        signals.keys.toSet(),
      );
    }
    expect(
      core.deviceCatalogue.map((d) => (d.id, d.label, d.category.name)),
      _expected.map((e) => (e.$1, e.$2, e.$3)),
    );
    expect(core.deviceLabel('oura', 'Desk'), 'Desk');
    expect(core.deviceLabel('oura', null), 'Oura Ring');
    expect(core.deviceLabel('unknown', null), isNull);
    expect(kDeviceRmssdFamilies, {'helio_strap'});
    for (final id in ['unknown', null]) {
      expect(categoryOf(id), isNull);
      expect(declaredSignals(id), isEmpty);
    }
  });

  test('framed_commands_and_delays_survive_catalogue_extraction', () {
    for (final band in [kWhoopGen4, kWhoopGen5]) {
      final gen4 = band == kWhoopGen4;
      expect(
        (
          band.innerOpcodeOffset,
          band.innerVersionOffset,
          band.innerCounterOffset,
        ),
        (2, 1, 3),
      );
      final c = band.commands;
      expect(
        [c.hello, c.getAdvertisingName, c.setAdvertisingName, c.r10R11Realtime],
        gen4
            ? [
                Cmd.getHelloHarvard,
                Cmd.getAdvertisingNameHarvard,
                Cmd.setAdvertisingNameHarvard,
                Cmd.sendR10R11Realtime,
              ]
            : [
                Cmd.getHello,
                Cmd.getCustomAdvertisingName,
                Cmd.setCustomAdvertisingName,
                null,
              ],
      );
      expect(
        [c.helloBody, c.getAdvertisingNameBody, c.offloadBody],
        gen4
            ? [
                [0],
                [0],
                [0],
              ]
            : [
                [1],
                [revision1],
                <int>[],
              ],
      );
      expect([
        band.preRegistrationDelay.inMilliseconds,
        band.postRegistrationDelay.inMilliseconds,
      ], gen4 ? [0, 0] : [600, 500]);
      expect([
        c.opticalDataIsLiveToggle,
        band.setClockDriftGated,
        band.burstCountGateEnforced,
        band.logsConsoleOutput,
      ], gen4 ? [true, false, false, false] : [false, true, true, true]);
    }
    expect(() => kBleHrs.commands, throwsA(isA<TypeError>()));
  });

  test('neutral_sample_keeps_nulls_beats_and_device_fields', () async {
    const t = 1750000000, m = t * 1000;
    final db = await LocalDb.instance;
    Future<void> commit(String id, NeutralSample sample) async {
      await LocalDb.commitSyncBatch(
        const [],
        const [],
        deviceId: id,
        deviceFamily: id == 'A' ? 'ble_hrs' : 'helio_strap',
        neutrals: [sample],
      );
    }

    Future<List<List<Object?>>> beats() async => [
      for (final r in await db.query('decoded_rr', orderBy: 'beat_index'))
        [
          r['device_id'],
          r['beat_index'],
          r['rr_ms'],
          r['rr_ts_ms'],
          r['beat_ts_ms'],
        ],
    ];
    const sample = NeutralSample(
      anchor: TimeAnchor.arrival,
      tsEpoch: t,
      hr: 62,
      rrMs: [820, 810],
      beatTsMs: [m - 810, m],
      gapMs: 40,
    );
    expect(sample, isA<domain.NeutralSample>());
    expect(sample.anchor, same(domain.TimeAnchor.arrival));
    expect(sample.gapMs, 40);
    await commit('A', sample);
    final first = (await db.query('decoded_onehz')).single;
    expect(
      [
        first['device_id'],
        first['ts_ms'],
        first['rec_ts'],
        first['counter'],
        first['hr'],
        first['device_family'],
        first['source'],
      ],
      ['A', m, t, 0, 62, 'ble_hrs', 'ble_hrs'],
    );
    const expected = [
      ['A', 0, 820, m, m - 810],
      ['A', 1, 810, m, m],
    ];
    expect(await beats(), expected);
    await commit(
      'B',
      const NeutralSample(
        anchor: TimeAnchor.measured,
        tsEpoch: t,
        skinTempC: 33.5,
        deviceRmssdMs: 42,
        deviceRespBrpm: 14,
      ),
    );
    Future<Map<String, Object?>> other() async => (await db.query(
      'decoded_onehz',
      where: 'device_id=?',
      whereArgs: ['B'],
    )).single;
    final b = await other();
    expect(
      [b['hr'], b['skin_temp_c'], b['dev_rmssd_ms'], b['dev_resp_brpm']],
      [null, 33.5, 42, 14],
    );
    await commit(
      'A',
      const NeutralSample(
        anchor: TimeAnchor.arrival,
        tsEpoch: t,
        skinTempC: 35,
      ),
    );
    expect(await beats(), expected);
    await commit(
      'A',
      const NeutralSample(anchor: TimeAnchor.arrival, tsEpoch: t, rrMs: [790]),
    );
    expect(await beats(), [
      ['A', 0, 790, m, null],
    ]);
    expect(await other(), b);
  });

  test('armed_sensors_have_one_owner_and_exclude_coros', () async {
    expect(identical(kWorkoutArmedSensors, core.kWorkoutArmedSensors), isTrue);
    expect(kWorkoutArmedSensors, {'ble_hrs', 'polar_pmd'});
    for (final id in ['ble_hrs', 'polar_pmd', 'coros']) {
      await LocalDb.setCursor(wearableEnabledCursor(id), '1');
    }
    await refreshSessionSensorSources();
    expect(LocalDb.sessionSensorSources, {'ble_hrs', 'polar_pmd'});
    expect(await wearableEnabled('coros'), isFalse);
    await LocalDb.setCursor(wearableEnabledCursor('ble_hrs'), '0');
    await refreshSessionSensorSources();
    expect(LocalDb.sessionSensorSources, {'polar_pmd'});
    String? held(BandEntry e) =>
        heldByMainDevice([], e, bandPaired: true, bandName: 'Main');
    expect(held(kOura), 'Main');
    expect(held(kWhoopGen4), isNull);
    expect(held(kBleHrs), isNull);
  });
}
