import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/data/db.dart' show LocalDb;
import 'package:openstrap_edge/data/step_calibration.dart';
import 'package:openstrap_edge/days/core/step_calibration_fit.dart';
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
}
