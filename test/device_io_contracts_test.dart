import 'dart:io' show Platform;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/band/core/signals.dart' show InputSignal;
import 'package:openstrap_edge/ble/adapters/_registry.dart' show TimeAnchor;
import 'package:openstrap_edge/ble/adapters/adapter.dart' show NeutralSample;
import 'package:openstrap_edge/data/day_label.dart' show dayLabelOf;
import 'package:openstrap_edge/data/models.dart' show RawRecord, Sample;
import 'package:openstrap_edge/data/db.dart' show LocalDb;
import 'package:openstrap_edge/data/step_calibration.dart';
import 'package:openstrap_edge/band/core/paired_metadata.dart' show Wearing;
import 'package:openstrap_edge/days/core/step_calibration_fit.dart';
import 'package:openstrap_edge/data/observation.dart';
import 'package:openstrap_edge/days/core/vendor_sleep.dart';
import 'package:openstrap_edge/sync/reset_gate.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    LocalDb.dbName = 'device_io_contracts.sqlite';
  });

  Future<void> clear() async {
    await LocalDb.close();
    final path = p.join(await databaseFactory.getDatabasesPath(), LocalDb.dbName);
    await databaseFactory.deleteDatabase(path);
  }

  setUp(clear);
  tearDown(clear);

  test('device_keys_role_wearing_and_forget_survive', () async {
    final db = await LocalDb.instance;
    const id = 'paired-sensor';
    final events = <String>[];
    final subscription = LocalDb.deviceRowChanged.stream.listen(events.add);
    addTearDown(subscription.cancel);

    await LocalDb.upsertDevice(adapterId: 'primary-adapter');
    expect((await LocalDb.deviceRow())!['role'], 'primary');
    await db.transaction((txn) async {
      await LocalDb.upsertDevice(id: id, adapterId: 'strap', executor: txn);
      expect(await LocalDb.adoptDeviceWearing(Wearing.bicep, 42, id, txn), 1);
    });
    await db.update('device', {'first_seen': 10, 'last_seen': 11},
        where: 'id = ?', whereArgs: [id]);
    await LocalDb.upsertDevice(id: id, remoteId: 'remote');
    final paired = (await LocalDb.deviceRow(id))!;
    expect(paired['role'], 'paired');
    expect(paired['first_seen'], 10);
    expect(paired['last_seen'], 11);
    expect(paired['adapter_id'], 'strap');
    expect(await LocalDb.adoptDeviceWearing(Wearing.wrist, 77, id), 0);
    await LocalDb.setDeviceWearing(Wearing.bicep, id);
    expect((await LocalDb.deviceRow(id))!['wearing_set_ts'], 42);
    await LocalDb.upsertDevice(id: id, clearAdapterId: true, label: 'new');
    final cleared = (await LocalDb.deviceRow(id))!;
    expect(cleared['adapter_id'], isNull);
    expect(cleared['remote_id'], 'remote');
    expect(cleared['label'], 'new');
    expect(await LocalDb.deviceWearingRaw(id), Wearing.bicep);
    expect((await LocalDb.deviceRows()).map((row) => row['id']), ['', id]);

    await LocalDb.setDeviceBattery('', 50);
    await LocalDb.markDeviceSynced('');
    await LocalDb.setDeviceBattery(id, -1);
    await LocalDb.setDeviceBattery(id, 101);
    await LocalDb.setDeviceBattery('missing', 50);
    await LocalDb.markDeviceSynced('missing');
    expect((await LocalDb.deviceRow(id))!['battery_pct'], isNull);
    await LocalDb.setDeviceBattery(id, 0);
    expect((await LocalDb.deviceRow(id))!['battery_pct'], 0);
    await LocalDb.setDeviceBattery(id, 100);
    await LocalDb.markDeviceSynced(id);
    expect((await LocalDb.deviceRow(id))!['last_seen'], greaterThan(11));
    await Future<void>.delayed(Duration.zero);
    expect(events, [id, id, id]);

    for (final device in ['', id]) {
      await db.insert('signal_priority', {'signal': 'hr', 'device_id': device, 'rank': 1},
          conflictAlgorithm: ConflictAlgorithm.replace);
    }
    await db.execute('''CREATE TRIGGER stop_forget BEFORE DELETE ON signal_priority
        BEGIN SELECT RAISE(ABORT, 'stop forget'); END''');
    await expectLater(LocalDb.deleteDevice(id), throwsA(isA<DatabaseException>()));
    expect(await LocalDb.deviceRow(id), isNotNull);
    await db.execute('DROP TRIGGER stop_forget');
    await LocalDb.deleteDevice(id);
    await LocalDb.deleteDevice();
    expect(await LocalDb.deviceRow(id), isNull);
    expect(await LocalDb.deviceRow(), isNull);
    final ranks = await db.query('signal_priority', where: 'signal = ?', whereArgs: ['hr']);
    expect(ranks.map((row) => row['device_id']), ['']);
  });

  test('calibration days and profiles keep the family and wearing key', () async {
    for (final (family, wearing, ticks) in [
      ('band', 1, 11), ('band', 2, 12), ('other', 1, 13), ('band', 1, 14),
    ]) {
      await LocalDb.putStepCalibrationDay(day: '2026-02-11', deviceFamily: family,
          wearing: wearing, counterTicks: ticks);
      await LocalDb.putStepCalibrationProfile(StepCalibrationProfile(
        deviceFamily: family, wearing: wearing, factor: ticks / 10, nDays: ticks,
        version: kStepCalibrationVersion,
      ));
    }
    final day = (await LocalDb.stepCalibrationDays('band', 1)).single;
    expect(day['counter_ticks'], 14);
    expect(day['reference_steps'], isNull);
    expect((await LocalDb.stepCalibrationProfile('band', 1))!.nDays, 14);
    expect((await LocalDb.stepCalibrationProfile('band', 2))!.nDays, 12);
    expect((await LocalDb.stepCalibrationProfile('other', 1))!.nDays, 13);
  });

  test('calibration_and_ecg_failure_roll_back', () async {
    final db = await LocalDb.instance;
    final run = StepCalibrationRun(
      category: StepCategory.brisk, reference: StepReference.wearerCount,
      expectedSteps: 100, rawSteps: 120, cadenceSpm: 110,
      peakToPeakG: null, confidence: null,
    );
    await db.execute('''CREATE TRIGGER stop_gain BEFORE INSERT ON live_step_calibration
        BEGIN SELECT RAISE(ABORT, 'stop gain'); END''');
    await expectLater(LocalDb.bankLiveStepCalibrationRun(run, runTs: 10),
        throwsA(isA<DatabaseException>()));
    expect(await LocalDb.liveStepCalibrationRuns(), isEmpty);
    expect(await LocalDb.liveStepGainProfile(run.category), isNull);
    await db.execute('DROP TRIGGER stop_gain');
    await LocalDb.bankLiveStepCalibrationRun(run, runTs: 20);
    expect((await LocalDb.liveStepGainProfile(run.category))!.nRuns, 1);
    expect((await LocalDb.liveStepCalibrationRuns()).single.peakToPeakG, isNull);

    const reading = {
      'id': 'ecg', 'device_id': '', 'source': 'mg_labrador', 'wrist': 'right',
      'start_ts': 12, 'end_ts': 42, 'result_code': 1, 'category': 'sinusRhythm',
      'sample_count': 2, 'status': 'completed', 'created_at': 42000,
    };
    final packets = [
      for (final seq in [8, 2])
        {'sequence': seq, 'sample_count': 1, 'samples': Uint8List.fromList([seq, 0]),
          'inner_hex': '0$seq'},
    ];
    await db.execute('''CREATE TRIGGER stop_packet BEFORE INSERT ON ecg_reading_packet
        WHEN NEW.ordinal = 1 BEGIN SELECT RAISE(ABORT, 'stop packet'); END''');
    await expectLater(LocalDb.insertEcgReading(reading, packets),
        throwsA(isA<DatabaseException>()));
    expect(await LocalDb.ecgReading('ecg'), isNull);
    expect(await LocalDb.ecgReadingPackets('ecg'), isEmpty);
    await db.execute('DROP TRIGGER stop_packet');
    await LocalDb.insertEcgReading(reading, packets);
    expect(await LocalDb.listEcgReadings(toTs: 12), isEmpty);
    expect((await LocalDb.listEcgReadings(fromTs: 12)).single['id'], 'ecg');
    final saved = await LocalDb.ecgReadingPackets('ecg');
    expect(saved.map((p) => p['sequence']), [8, 2]);

    await db.insert('ecg_raw_packet', {
      'hex': 'aa', 'device_id': '', 'captured_at': 42, 'reading_id': 'ecg',
    });
    await db.execute('''CREATE TRIGGER stop_delete BEFORE DELETE ON ecg_reading
        BEGIN SELECT RAISE(ABORT, 'stop delete'); END''');
    await expectLater(LocalDb.deleteEcgReading('ecg'), throwsA(isA<DatabaseException>()));
    expect(await LocalDb.ecgReadingPackets('ecg'), hasLength(2));
    expect((await db.query('ecg_raw_packet')).single['reading_id'], 'ecg');
    await db.execute('DROP TRIGGER stop_delete');
    await LocalDb.deleteEcgReading('ecg');
    expect(await LocalDb.ecgReadingPackets('ecg'), isEmpty);
    expect(await LocalDb.ecgRawPacketCount(), 1);
    expect((await db.query('ecg_raw_packet')).single['reading_id'], isNull);
  });

  test('sensor writes refuse stale generations even for empty input', () async {
    final stale = ResetGate.generation;
    ResetGate.enter();
    ResetGate.leave();
    for (final empty in [true, false]) {
      await expectLater(LocalDb.putVendorSleepEpochs(
        [if (!empty) const VendorEpoch(100, 160, 'light')],
        deviceId: 'watch', source: 'vendor', resetGeneration: stale,
      ), throwsStateError);
      await expectLater(LocalDb.putObservations(
        const [], cursors: {if (!empty) 'session': 'old'}, resetGeneration: stale,
      ), throwsStateError);
    }
    expect(await LocalDb.getCursor('session'), isNull);
    expect(await LocalDb.lastVendorSleepEndTsByDevice(), isEmpty);
    await LocalDb.putVendorSleepEpochs(const [], deviceId: 'watch',
        source: 'vendor', resetGeneration: ResetGate.generation);
    expect(await LocalDb.putObservations(const [],
        resetGeneration: ResetGate.generation), 0);
    expect(await LocalDb.putObservations(const [], cursors: {'session': 'fresh'},
        resetGeneration: ResetGate.generation), 0);
    expect(await LocalDb.getCursor('session'), 'fresh');
    expect(await LocalDb.putImportedMeasurements(const []), 0);
    expect(await LocalDb.putImportedWorkouts(const []), 0);
    expect(await LocalDb.importedMeasurementsOfKinds(const [], fromTs: 1), isEmpty);
    expect(await LocalDb.deleteImportedMeasurementsMissing(1, 2, {}, {}), 0);
    await LocalDb.deleteImportedWorkoutsFrom({});
    await LocalDb.appendExternalHr(const []);
  });

  test('vendor_bank_keeps_devices_and_chain_boundaries', () async {
    Future<void> bank(String id, List<VendorEpoch> epochs, {bool whole = false}) =>
        LocalDb.putVendorSleepEpochs(epochs, deviceId: id, source: 'pebble',
            wholeNights: whole, resetGeneration: ResetGate.generation);
    await bank('b', const [VendorEpoch(100, 160, 'deep')]);
    await bank('a', const [
      VendorEpoch(3881, 3941, 'deep'),
      VendorEpoch(160, 220, 'deep'),
      VendorEpoch(100, 160, 'light'),
      VendorEpoch(2020, 2080, 'light'),
    ]);
    final db = await LocalDb.instance;
    await db.rawUpdate('UPDATE vendor_sleep_epoch SET decoded_at = '
        'CASE WHEN start_ts = 160 THEN 99 ELSE 1 END WHERE device_id = ?', ['a']);
    final first = await LocalDb.vendorSleepNights(100, 3881);
    expect(first.map((n) => n.deviceId), ['a', 'b']);
    expect(first.first.epochs.map((e) => e.startSec), [100, 160, 2020]);
    expect(first.first.decodedAtSec, 99);
    expect(vendorStageSeconds(first.first.epochs), {'light': 120, 'deep': 60});
    expect((await LocalDb.vendorSleepNights(3881, 4000)).single.onsetSec, 3881);
    await bank('a', const [VendorEpoch(170, 200, 'light')]);
    final replaced = await LocalDb.vendorSleepNights(100, 101);
    expect(replaced.first.epochs.map((e) => e.startSec), [100, 170, 2020]);
    await bank('a', const [VendorEpoch(180, 190, 'deep')], whole: true);
    final after = await LocalDb.vendorSleepNights(0, 4000);
    expect(after.map((n) => (n.deviceId, n.onsetSec)),
        [('a', 180), ('a', 3881), ('b', 100)]);
    expect(after.first.epochs.single.endSec, 190);
    expect(await LocalDb.lastVendorSleepEndTsByDevice(), {'a': 3941, 'b': 160});
  });

  test('vendor night lookup sees earlier epochs in the same batch', () async {
    // The last epoch is too far from the nested one to chain directly.
    // The lookup must see the longer epoch, which ended only 1,000 s ago.
    await LocalDb.putVendorSleepEpochs(const [
      VendorEpoch(100, 6000, 'light'),
      VendorEpoch(200, 260, 'deep'),
      VendorEpoch(7000, 7060, 'light'),
    ], deviceId: 'watch', source: 'pebble');

    final nights = await LocalDb.vendorSleepNights(0, 7060);
    expect(nights, hasLength(1));
    expect(nights.single.epochs.map((e) => e.startSec), [100, 200, 7000]);
  });

  test('observation_identity_and_cursor_rollback', () async {
    final at = DateTime(2026, 1, 8, 12);
    Observation steps(int second, num value, {bool entered = false}) => Observation(
      sourceKind: entered ? ObservationSource.entered : ObservationSource.imported,
      key: 'steps', value: value, unit: 'steps',
      attribution: entered ? 'You' : 'App', at: at.add(Duration(seconds: second)),
    );
    final day = steps(0, 1).date;
    expect(await LocalDb.deviceDaySteps('a', day), isNull);
    await LocalDb.putObservations([
      steps(0, 12), steps(0, 14), steps(0, 15, entered: true),
      steps(1, 22.7), steps(2, 0),
    ], deviceId: 'a', cursors: {'page': 'first'});
    await LocalDb.putObservation(steps(3, 42), deviceId: 'b');
    final rows = await LocalDb.observationsForDay(day);
    expect(rows, hasLength(5));
    expect(rows.last['attribution'], 'You');
    expect(rows.last['source_kind'], 'entered');
    expect(rows.last['vendor_key'], isNull);
    expect(rows.where((r) => r['value'] == 14), hasLength(1));
    expect(await LocalDb.deviceDaySteps('a', day), 23);
    final ms = at.millisecondsSinceEpoch;
    expect(await LocalDb.deviceObservationValues('a', 'steps', fromMs: ms + 1000),
        {ms + 1000: 22.7, ms + 2000: 0});

    final db = await LocalDb.instance;
    await db.execute('''CREATE TRIGGER fail_page BEFORE INSERT ON observation
        WHEN NEW.value = 77 AND
        (SELECT value FROM sync_cursor WHERE name = 'page') = 'second'
        BEGIN SELECT RAISE(ABORT, 'page rejected'); END''');
    await expectLater(LocalDb.putObservations([steps(4, 55), steps(5, 77)],
        deviceId: 'a', cursors: {'page': 'second'}, resetGeneration: ResetGate.generation),
        throwsA(isA<DatabaseException>()));
    expect(await LocalDb.getCursor('page'), 'first');
    expect(await LocalDb.deviceDaySteps('a', day), 23);
    expect(await LocalDb.observationsForDay(day), hasLength(5));
    await db.execute('DROP TRIGGER fail_page');

    for (final device in ['a', 'b']) {
      await LocalDb.putObservation(Observation(sourceKind: ObservationSource.vendor,
          vendorKey: 'spo2_avg', value: 101, attribution: 'Garmin', at: at),
          deviceId: device);
    }
    await LocalDb.deleteOutOfRangeGarminObservations('a');
    final remaining = await LocalDb.observationsForDay(day);
    expect(remaining.singleWhere((r) => r['vendor_key'] == 'spo2_avg')['device_id'], 'b');
    await LocalDb.deleteOutOfRangeGarminObservations();
    expect(await LocalDb.observationsForDay(day), rows);
  });

  test('imports_keep_uuid_bounds_and_routes', () async {
    final db = await LocalDb.instance;
    final measurements = [
      for (final ts in [9, 10, 11, 12, 13])
        {'uuid': 'm$ts', 'ts': ts, 'kind': 'weight', 'value': ts, 'unit': 'kg', 'source': 'app'},
    ];
    final workouts = [
      for (final ts in [9, 10, 11, 12, 13])
        {'uuid': 'w$ts', 'start_ts': ts, 'end_ts': ts + 1,
          'kind': 'walk', 'source': ts == 13 ? 'second' : 'app'},
    ];
    for (var i = 0; i < 2; i++) {
      expect(await LocalDb.putImportedMeasurements(measurements), 5);
      expect(await LocalDb.putImportedWorkouts(workouts), 5);
    }
    expect(await LocalDb.deleteImportedMeasurementsMissing(
        10, 12, {'weight'}, {'m11'}), 2);
    expect((await LocalDb.importedMeasurements('weight')).map((r) => r['uuid']),
        ['m13', 'm11', 'm9']);
    expect((await LocalDb.importedMeasurementsOfKinds(['weight', 'height'], fromTs: 11))
        .map((r) => r['uuid']), ['m13', 'm11']);
    for (final w in workouts) {
      await db.insert('workout_route', {
        'session_id': w['uuid'], 'seq': 0, 'ts_ms': 1000, 'lat': 1, 'lng': 2,
      });
    }
    Future<List<String>> routes() async => [
      for (final row in await db.query('workout_route', orderBy: 'session_id'))
        row['session_id'] as String,
    ];
    await db.execute('''CREATE TRIGGER keep_route BEFORE DELETE ON workout_route
        WHEN OLD.session_id = 'w12' BEGIN SELECT RAISE(ABORT, 'route kept'); END''');
    await expectLater(LocalDb.deleteImportedWorkoutsMissing(10, 12, {'w11'}),
        throwsA(isA<DatabaseException>()));
    expect(await LocalDb.importedWorkouts(), hasLength(5));
    expect(await routes(), hasLength(5));
    await db.execute('DROP TRIGGER keep_route');
    expect(await LocalDb.deleteImportedWorkoutsMissing(10, 12, {'w11'}), 2);
    expect((await LocalDb.importedWorkouts()).map((r) => r['uuid']),
        ['w13', 'w11', 'w9']);
    expect(await routes(), ['w11', 'w13', 'w9']);
    await LocalDb.supersedeImportedWorkout('w11', 'session');
    await LocalDb.deleteImportedWorkout('w9');
    await LocalDb.deleteImportedWorkoutsFrom({'second'});
    expect(await LocalDb.importedWorkouts(), isEmpty);
    expect(await routes(), ['session']);

    await LocalDb.appendExternalHr([
      for (final ts in [22, 20, 22])
        {'ts': ts, 'source': 'chest', 'hr': 120, 'session_id': 'session'},
      {'ts': 21, 'source': 'chest', 'hr': 110, 'session_id': 'other'},
    ]);
    expect((await LocalDb.externalHrForSession('session')).map((r) => r['ts']), [20, 22]);
  });

  test('coverage_uses_the_commit_transaction', () async {
    final db = await LocalDb.instance;
    const start = 1750000000;
    final eligible = <String>[];
    Future<void> commit(int counter, String token) async {
      final ts = start + counter;
      await LocalDb.commitSyncBatch([
        RawRecord(counter: counter, packetType: 0x2f, hex: '2f18aabbccdd',
            capturedAt: ts * 1000, recTs: ts),
      ], [
        Sample(tsEpoch: ts, counter: counter, hr: 65),
      ], trimToken: token);
      // The caller may ACK only after the commit future completes successfully.
      eligible.add(token);
    }

    await commit(1, 'first');
    // Fire only if this transaction can see the extension and decoded row.
    await db.execute('''CREATE TRIGGER abort_trim BEFORE INSERT ON sync_cursor
        WHEN NEW.name = 'strap_trim'
        AND EXISTS (SELECT 1 FROM device_coverage
                    WHERE signal = 'hr1Hz' AND start_ts = 1750000001 AND end_ts = 1750000003)
        AND EXISTS (SELECT 1 FROM decoded_onehz WHERE rec_ts = 1750000002)
        BEGIN SELECT RAISE(ABORT, 'after coverage'); END''');
    await expectLater(commit(2, 'second'), throwsA(isA<DatabaseException>()));
    expect(eligible, ['first']);
    expect(await LocalDb.getCursor('strap_trim'), 'first');
    expect(await LocalDb.getCursor('counter_hw'), '1');
    expect(await LocalDb.getCursor('rec_ts_hw'), '${start + 1}');
    expect(await db.query('decoded_onehz'), hasLength(1));
    expect(await db.query('samples'), hasLength(1));
    expect((await db.query('device_coverage')).single['end_ts'], start + 2);
    await db.execute('DROP TRIGGER abort_trim');
    await commit(2, 'second');
    expect(eligible, ['first', 'second']);
    expect(await LocalDb.getCursor('strap_trim'), 'second');
    expect(await db.query('decoded_onehz'), hasLength(2));
    expect((await db.query('device_coverage')).single['end_ts'], start + 3);
  });

  test('neutral heart rate uses sparse cadence and the caller tolerance', () async {
    const start = 1750000000;
    Future<void> commit(String device, {int? tolerance}) => LocalDb.commitSyncBatch(
      const [], const [], deviceId: device, deviceFamily: 'oura',
      coverageToleranceSec: tolerance == null ? null : {'hrSparse': tolerance},
      neutrals: [
        for (final offset in [1202, 0, 600])
          NeutralSample(anchor: TimeAnchor.arrival, tsEpoch: start + offset, hr: 65),
      ],
    );
    await commit('ring');
    // The in-batch split compares seconds, then extension compares the
    // next start with the previous exclusive end, one second later.
    await commit('touching', tolerance: 599);
    await commit('custom', tolerance: 598);
    final intervals = await LocalDb.coverageIntervals(InputSignal.hrSparse, start, start + 1300);
    final ring = intervals.where((r) => r.deviceId == 'ring').toList()
      ..sort((a, b) => a.start.compareTo(b.start));
    expect(ring.map((r) => (r.start - start, r.end - start)), [(0, 601), (1202, 1203)]);
    expect(intervals.where((r) => r.deviceId == 'touching'), hasLength(2));
    expect(intervals.where((r) => r.deviceId == 'custom'), hasLength(3));
    expect(await LocalDb.coverageIntervals(InputSignal.hr1Hz, start, start + 1300), isEmpty);
  });

  test('owners_round_trip_across_local_midnight', () async {
    final db = await LocalDb.instance;
    for (final month in [3, 11]) {
      final day = month == 3 ? 8 : 1;
      final midnight = DateTime(2026, month, day);
      final next = DateTime(2026, month, day + 1);
      final start = midnight.millisecondsSinceEpoch ~/ 1000;
      final end = next.millisecondsSinceEpoch ~/ 1000;
      if (Platform.environment['TZ'] == 'America/Denver') {
        expect(next.difference(midnight).inHours, month == 3 ? 23 : 25);
      }
      await db.transaction((txn) async {
        for (final (id, until) in [('z', end), ('a', end + 1)]) {
          await txn.insert('device_coverage', {
            'device_id': id, 'signal': 'hr1Hz', 'start_ts': start - 1, 'end_ts': until,
          });
        }
        final owners = await LocalDb.coverageDevicesByDay(
            signals: const ['hr1Hz'], fromSec: start, toSec: end + 10, executor: txn);
        expect(owners, {
          dayLabelOf(midnight): ['a', 'z'],
          dayLabelOf(next): ['a'],
        });
      });
      final touching = await LocalDb.coverageIntervals(InputSignal.hr1Hz, end, end + 10);
      expect(touching.single.deviceId, 'a');
    }
    expect(await LocalDb.coverageDevicesByDay(
        signals: const [], fromSec: 0, toSec: 100), isEmpty);
  });

  test('priority ties, failed reorder, clear and forget preserve committed ownership', () async {
    final db = await LocalDb.instance;
    const signal = InputSignal.hr1Hz;
    final events = <String>[];
    final subscription = LocalDb.deviceRowChanged.stream.listen(events.add);
    addTearDown(subscription.cancel);
    for (final id in ['z', 'a']) {
      await LocalDb.upsertDevice(id: id);
      await db.insert('signal_priority', {'signal': signal.name, 'device_id': id, 'rank': 0});
    }
    expect(await LocalDb.signalPriority(signal), ['a', 'z']);
    expect((await LocalDb.signalPriorities())[signal.name], ['a', 'z']);
    await LocalDb.setSignalPriority(signal, ['z', 'a']);
    expect(await LocalDb.userSetSignals(), {signal.name});
    await db.execute('''CREATE TRIGGER abort_rank BEFORE INSERT ON signal_priority
        WHEN NEW.rank = 1 BEGIN SELECT RAISE(ABORT, 'rank failed'); END''');
    await expectLater(LocalDb.setSignalPriority(signal, ['a', 'z']),
        throwsA(isA<DatabaseException>()));
    await Future<void>.delayed(Duration.zero);
    expect(events, ['']);
    expect(await LocalDb.signalPriority(signal), ['z', 'a']);
    await db.execute('DROP TRIGGER abort_rank');
    await LocalDb.deleteDevice('z');
    expect(await LocalDb.signalPriority(signal), ['a']);
    await LocalDb.clearSignalPriority(signal);
    expect(await LocalDb.userSetSignals(), isEmpty);
    expect(await LocalDb.signalPriority(signal), isEmpty);
    await Future<void>.delayed(Duration.zero);
    expect(events, ['', '']);
  });

  test('day_steps_keep_phone_band_and_device_overlap', () async {
    const day = '2026-03-08';
    final db = await LocalDb.instance;
    await LocalDb.addLiveCoverage(100, 160, 90, day, deviceId: 'z');
    await LocalDb.addLiveCoverage(100, 160, 100, day, deviceId: 'a');
    await LocalDb.addLiveCoverage(250, 240, 80, day);
    await LocalDb.addLiveCoverage(300, 300, 40, day, source: 'legacy');
    expect(await LocalDb.hasLiveCoverageWindow(250, 240, source: 'band'), isFalse);
    expect(await LocalDb.hasLiveCoverageWindow(300, 310, source: 'legacy'), isTrue);
    await LocalDb.replacePhoneCoverageForDay(day, [
      (startTs: 100, endTs: 220, steps: 160),
      (startTs: 200, endTs: 180, steps: 10),
      (startTs: 400, endTs: 500, steps: -1),
    ]);
    expect(await LocalDb.phoneStepsForDay(day), 160);
    final resolved = await LocalDb.resolvedStepsForDay(day);
    expect((resolved.strap, resolved.phone, resolved.total), (140, 60, 200));
    expect(await LocalDb.liveStepsForDay(day), resolved.total);
    expect(resolved.spans.map((s) => (s.deviceId, s.steps, s.fromBand)),
        unorderedEquals([('a', 100, true), ('', 40, true), ('', 60, false)]));

    var reads = 0;
    LocalDb.debugAfterCoverageRead = () async { reads++; };
    addTearDown(() => LocalDb.debugAfterCoverageRead = null);
    expect(await LocalDb.coverageWindowsOverlapping(160, 180), [[100, 160], [100, 160]]);
    expect(await LocalDb.coverageWindowsOverlapping(160, 180, source: 'phone'), [[100, 220]]);
    expect(reads, 2);

    var checks = 0;
    expect(await LocalDb.replacePhoneCoverageForDay(day, const [],
        stillValid: () => ++checks == 1), isFalse);
    expect(checks, 2);
    await db.execute('''CREATE TRIGGER abort_phone BEFORE INSERT ON live_coverage
        WHEN NEW.source = 'phone' BEGIN SELECT RAISE(ABORT, 'phone failed'); END''');
    await expectLater(LocalDb.replacePhoneCoverageForDay(day, [
      (startTs: 500, endTs: 600, steps: 75),
    ]), throwsA(isA<DatabaseException>()));
    expect(await LocalDb.phoneCoverageForDay(day), [(startTs: 100, endTs: 220, steps: 160)]);
    await db.execute('DROP TRIGGER abort_phone');
    expect(await LocalDb.clearPhoneCoverage(), 1);
    expect(await LocalDb.liveStepsForDay(day), 140);
  });
}
