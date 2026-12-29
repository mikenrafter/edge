import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/data/db.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

// S04 fresh schema after repair. Each column records its name, declared
// type, NOT NULL flag, default (- if absent) and primary key position.
const _tables = {
  'device':
      "id:TEXT:0:-:1 adapter_id:TEXT:0:-:0 remote_id:TEXT:0:-:0 "
      "label:TEXT:0:-:0 tier:TEXT:0:-:0 first_seen:INTEGER:1:-:0 "
      "last_seen:INTEGER:1:-:0 role:TEXT:1:'paired':0 wearing:INTEGER:1:1:0 "
      "wearing_set_ts:INTEGER:0:-:0 battery_pct:INTEGER:0:-:0 battery_ts:INTEGER:0:-:0",
  'device_coverage':
      "device_id:TEXT:1:-:1 signal:TEXT:1:-:2 start_ts:INTEGER:1:-:3 "
      "end_ts:INTEGER:1:-:0",
  'ecg_raw_packet':
      "hex:TEXT:0:-:1 device_id:TEXT:1:-:0 sequence:INTEGER:0:-:0 "
      "strap_seconds:INTEGER:0:-:0 strap_subsec:INTEGER:0:-:0 captured_at:INTEGER:1:-:0 "
      "reading_id:TEXT:0:-:0",
  'ecg_reading':
      "id:TEXT:0:-:1 device_id:TEXT:1:-:0 source:TEXT:1:-:0 "
      "wrist:TEXT:1:-:0 start_ts:INTEGER:1:-:0 end_ts:INTEGER:1:-:0 "
      "strap_terminal_ts:INTEGER:0:-:0 strap_terminal_subsec:INTEGER:0:-:0 result_code:INTEGER:1:-:0 "
      "category:TEXT:1:-:0 avg_hr:INTEGER:0:-:0 quality:INTEGER:0:-:0 "
      "unreadable_mask:INTEGER:1:0:0 interruptions:INTEGER:1:0:0 sample_rate_hz:INTEGER:1:100:0 "
      "sample_unit:TEXT:1:'filtered_input_referred_uv':0 sample_count:INTEGER:1:-:0 min_uv:INTEGER:0:-:0 "
      "max_uv:INTEGER:0:-:0 rms_uv:REAL:0:-:0 missing_segments:INTEGER:1:0:0 "
      "status:TEXT:1:-:0 notes:TEXT:0:-:0 created_at:INTEGER:1:-:0",
  'ecg_reading_packet':
      "reading_id:TEXT:1:-:1 ordinal:INTEGER:1:-:2 sequence:INTEGER:1:-:0 "
      "strap_seconds:INTEGER:0:-:0 strap_subsec:INTEGER:0:-:0 sample_count:INTEGER:1:-:0 "
      "samples:BLOB:1:-:0 inner_hex:TEXT:1:-:0 is_placeholder:INTEGER:1:0:0",
  'external_hr':
      "ts:INTEGER:1:-:1 source:TEXT:1:-:2 hr:INTEGER:1:-:0 "
      "rr_ms:TEXT:0:-:0 session_id:TEXT:0:-:0",
  'imported_measurement':
      "uuid:TEXT:0:-:1 ts:INTEGER:1:-:0 kind:TEXT:1:-:0 "
      "value:REAL:1:-:0 unit:TEXT:1:-:0 source:TEXT:1:-:0",
  'imported_workout':
      "uuid:TEXT:0:-:1 start_ts:INTEGER:1:-:0 end_ts:INTEGER:1:-:0 "
      "kind:TEXT:1:-:0 energy_kcal:REAL:0:-:0 distance_m:REAL:0:-:0 "
      "steps:INTEGER:0:-:0 source:TEXT:1:-:0",
  'live_coverage':
      "id:INTEGER:0:-:1 start_ts:INTEGER:1:-:0 end_ts:INTEGER:1:-:0 "
      "steps:INTEGER:1:-:0 day:TEXT:1:-:0 source:TEXT:1:'band':0 "
      "device_id:TEXT:1:'':0",
  'live_step_calibration':
      "category:TEXT:1:-:1 gain:REAL:1:-:0 n_runs:INTEGER:1:-:0 "
      "version:INTEGER:1:-:0 updated_ts:INTEGER:1:-:0",
  'live_step_calibration_run':
      "category:TEXT:1:-:1 run_ts:INTEGER:1:-:2 reference:TEXT:1:-:0 "
      "expected_steps:INTEGER:1:-:0 raw_steps:INTEGER:1:-:0 cadence_spm:REAL:1:-:0 "
      "p2p_g:REAL:0:-:0 confidence:REAL:0:-:0 counter_version:INTEGER:0:-:0",
  'observation':
      "device_id:TEXT:1:'':0 ts_ms:INTEGER:1:-:0 date:TEXT:1:-:0 "
      "source_kind:TEXT:1:-:0 vendor_key:TEXT:0:-:0 key:TEXT:0:-:0 "
      "value:REAL:0:-:0 unit:TEXT:0:-:0 attribution:TEXT:1:-:0",
  'signal_priority':
      "signal:TEXT:1:-:1 device_id:TEXT:1:-:2 rank:INTEGER:1:-:0 "
      "user_set:INTEGER:1:0:0",
  'step_calibration':
      "device_family:TEXT:1:-:1 wearing:INTEGER:1:-:2 factor:REAL:1:-:0 "
      "n_days:INTEGER:1:-:0 version:INTEGER:1:-:0 updated_ts:INTEGER:1:-:0",
  'step_calibration_day':
      "day:TEXT:1:-:1 device_family:TEXT:1:-:2 wearing:INTEGER:1:-:3 "
      "reference_steps:INTEGER:0:-:0 counter_ticks:INTEGER:0:-:0",
  'vendor_sleep_epoch':
      "device_id:TEXT:1:-:1 night_onset_ts:INTEGER:1:-:0 start_ts:INTEGER:1:-:2 "
      "end_ts:INTEGER:1:-:0 stage:TEXT:1:-:0 source:TEXT:1:-:0 "
      "decoded_at:INTEGER:1:-:0",
};
const _indexes = {
  'idx_coverage_device':
      'CREATE INDEX idx_coverage_device ON device_coverage(device_id, signal, start_ts DESC)',
  'idx_coverage_window':
      'CREATE INDEX idx_coverage_window ON device_coverage(signal, start_ts, end_ts)',
  'idx_ecg_raw_packet_strap':
      'CREATE INDEX idx_ecg_raw_packet_strap ON ecg_raw_packet(strap_seconds)',
  'idx_ecg_reading_start':
      'CREATE INDEX idx_ecg_reading_start ON ecg_reading(start_ts DESC)',
  'idx_external_hr_session':
      'CREATE INDEX idx_external_hr_session ON external_hr(session_id)',
  'idx_imported_measurement_kind':
      'CREATE INDEX idx_imported_measurement_kind ON imported_measurement(kind, ts)',
  'idx_imported_workout_start':
      'CREATE INDEX idx_imported_workout_start ON imported_workout(start_ts)',
  'idx_live_coverage_day':
      'CREATE INDEX idx_live_coverage_day ON live_coverage(day)',
  'idx_observation_date':
      'CREATE INDEX idx_observation_date ON observation(date, source_kind)',
  'idx_observation_identity':
      'CREATE UNIQUE INDEX idx_observation_identity ON observation(device_id, ts_ms, source_kind, COALESCE(vendor_key, key))',
  'idx_vendor_sleep_epoch_end':
      'CREATE INDEX idx_vendor_sleep_epoch_end ON vendor_sleep_epoch(device_id, end_ts)',
  'idx_vendor_sleep_epoch_night':
      'CREATE INDEX idx_vendor_sleep_epoch_night ON vendor_sleep_epoch(night_onset_ts)',
};

Future<void> _expectShape(Database db) async {
  final indexes = await db.rawQuery(
    "SELECT name, sql FROM sqlite_master WHERE type='index'",
  );
  expect({
    for (final r in indexes)
      if (_indexes.containsKey(r['name']))
        r['name']: (r['sql'] as String).replaceAll(RegExp(r'\s+'), ' '),
  }, _indexes);
  for (final entry in _tables.entries) {
    final columns = await db.rawQuery('PRAGMA table_info(${entry.key})');
    expect(
      columns
          .map(
            (c) => [
              c['name'],
              c['type'],
              c['notnull'],
              c['dflt_value'] ?? '-',
              c['pk'],
            ].join(':'),
          )
          .join(' '),
      entry.value,
      reason: entry.key,
    );
  }
}

void main() {
  late String backup;
  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    LocalDb.dbName = 'u13_device_schema.db';
    backup = p.join(await databaseFactory.getDatabasesPath(), 'u13_backup.db');
  });
  setUp(() async {
    await LocalDb.close();
    final dir = await databaseFactory.getDatabasesPath();
    await databaseFactory.deleteDatabase(p.join(dir, LocalDb.dbName));
    await databaseFactory.deleteDatabase(backup);
  });
  tearDown(() async {
    await LocalDb.close();
    await databaseFactory.deleteDatabase(backup);
  });

  test('fresh_device_schema_matches_existing_tables_and_indexes', () async {
    final db = await LocalDb.instance;
    await _expectShape(db);
    const row = {
      'ts_ms': 1000,
      'date': '2026-05-01',
      'source_kind': 'vendor',
      'attribution': 'device',
    };
    await expectLater(
      db.insert('observation', row),
      throwsA(isA<DatabaseException>()),
    );
    await db.insert('observation', {...row, 'vendor_key': 'x'});
    await expectLater(
      db.insert('observation', {...row, 'key': 'x'}),
      throwsA(isA<DatabaseException>()),
    );
    await db.insert('observation', {...row, 'key': 'x', 'device_id': 'other'});
    expect(await db.query('observation'), hasLength(2));
  });

  test('same_version_repair_restores_device_schema_twice', () async {
    final db = await LocalDb.instance;
    final version = await db.getVersion();
    expect(version, LocalDb.schemaVersion);
    await db.execute('DROP TABLE signal_priority');
    await db.execute('DROP INDEX idx_coverage_window');
    await db.execute('DROP TABLE ecg_raw_packet');
    await db.execute('DROP TABLE live_coverage');
    await db.execute(
      'CREATE TABLE live_coverage (id INTEGER PRIMARY KEY AUTOINCREMENT, '
      'start_ts INTEGER NOT NULL,end_ts INTEGER NOT NULL,steps INTEGER NOT NULL,day TEXT NOT NULL)',
    );
    const row = {
      'id': 7,
      'start_ts': 100,
      'end_ts': 160,
      'steps': 42,
      'day': '2026-05-01',
    };
    await db.insert('live_coverage', row);
    for (var i = 0; i < 2; i++) {
      await LocalDb.close();
      final reopened = await LocalDb.instance;
      expect(await reopened.getVersion(), version);
      await _expectShape(reopened);
      expect(await reopened.query('live_coverage'), [
        {...row, 'source': 'band', 'device_id': ''},
      ]);
    }
  });

  test('repair_keeps_current_calibration_and_drops_stale_evidence', () async {
    final db = await LocalDb.instance;
    const run = {
      'category': 'brisk',
      'run_ts': 2000,
      'reference': 'wearerCount',
      'expected_steps': 100,
      'raw_steps': 120,
      'cadence_spm': 110.0,
      'p2p_g': null,
      'confidence': null,
      'counter_version': 2,
    };
    const profile = {
      'category': 'brisk',
      'version': 101,
      'gain': 100 / 120,
      'n_runs': 1,
      'updated_ts': 2,
    };
    const day = {
      'day': '2026-05-01',
      'device_family': 'gen5',
      'wearing': 0,
      'reference_steps': 100,
      'counter_ticks': 120,
    };
    await db.insert('device', {
      'id': 'A',
      'adapter_id': 'gen5',
      'wearing': 0,
      'first_seen': 1,
      'last_seen': 2,
    });
    await db.insert('step_calibration_day', day);
    for (final (ts, version) in [(1000, null), (1500, 1), (2000, 2)]) {
      await db.insert('live_step_calibration_run', {
        ...run,
        'run_ts': ts,
        'counter_version': version,
      });
    }
    await db.insert('live_step_calibration', profile);
    await db.insert('live_step_calibration', {
      ...profile,
      'category': 'jog',
      'version': 100,
    });
    await db.execute("VACUUM INTO '$backup'");
    Future<void> reopen() async {
      await LocalDb.close();
      final store = await LocalDb.instance;
      expect(await store.query('live_step_calibration_run'), [run]);
      expect(await store.query('live_step_calibration'), [profile]);
      expect(await store.query('step_calibration_day'), [day]);
      expect(
        (await store.query('device', where: "id='A'")).single['wearing'],
        0,
      );
    }

    await reopen();
    await LocalDb.importFromDbFile(backup);
    await reopen();
    await reopen();
  });
}
