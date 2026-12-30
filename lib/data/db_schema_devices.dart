part of 'db.dart';

// LocalDb owns the open sequence and passes its current handle to each step.

Future<void> _ldbCreateEcgTables(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS ecg_reading (
        id                    TEXT PRIMARY KEY,
        device_id             TEXT NOT NULL,
        source                TEXT NOT NULL,
        wrist                 TEXT NOT NULL,
        start_ts              INTEGER NOT NULL,
        end_ts                INTEGER NOT NULL,
        strap_terminal_ts     INTEGER,
        strap_terminal_subsec INTEGER,
        result_code           INTEGER NOT NULL,
        category              TEXT NOT NULL,
        avg_hr                INTEGER,
        quality               INTEGER,
        unreadable_mask       INTEGER NOT NULL DEFAULT 0,
        interruptions         INTEGER NOT NULL DEFAULT 0,
        sample_rate_hz        INTEGER NOT NULL DEFAULT 100,
        sample_unit           TEXT NOT NULL DEFAULT 'filtered_input_referred_uv',
        sample_count          INTEGER NOT NULL,
        min_uv                INTEGER,
        max_uv                INTEGER,
        rms_uv                REAL,
        missing_segments      INTEGER NOT NULL DEFAULT 0,
        status                TEXT NOT NULL,
        notes                 TEXT,
        created_at            INTEGER NOT NULL
      )
    ''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_ecg_reading_start '
      'ON ecg_reading(start_ts DESC)',
    );
    await db.execute('''
      CREATE TABLE IF NOT EXISTS ecg_reading_packet (
        reading_id     TEXT NOT NULL,
        ordinal        INTEGER NOT NULL,
        sequence       INTEGER NOT NULL,
        strap_seconds  INTEGER,
        strap_subsec   INTEGER,
        sample_count   INTEGER NOT NULL,
        samples        BLOB NOT NULL,
        inner_hex      TEXT NOT NULL,
        is_placeholder INTEGER NOT NULL DEFAULT 0,
        PRIMARY KEY (reading_id, ordinal)
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS ecg_raw_packet (
        hex           TEXT PRIMARY KEY,
        device_id     TEXT NOT NULL,
        sequence      INTEGER,
        strap_seconds INTEGER,
        strap_subsec  INTEGER,
        captured_at   INTEGER NOT NULL,
        reading_id    TEXT
      )
    ''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_ecg_raw_packet_strap '
      'ON ecg_raw_packet(strap_seconds)',
    );
}

Future<void> _ldbCreateStepCalibration(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS step_calibration (
        device_family TEXT NOT NULL,
        wearing       INTEGER NOT NULL,
        factor        REAL NOT NULL,
        n_days        INTEGER NOT NULL,
        version       INTEGER NOT NULL,
        updated_ts    INTEGER NOT NULL,
        PRIMARY KEY (device_family, wearing)
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS step_calibration_day (
        day           TEXT NOT NULL,
        device_family TEXT NOT NULL,
        wearing       INTEGER NOT NULL,
        reference_steps INTEGER,
        counter_ticks   INTEGER,
        PRIMARY KEY (day, device_family, wearing)
      )
    ''');
    // Live 100 Hz pedometer calibration — a DIFFERENT model from
    // `step_calibration*` above and deliberately in its own tables.
    //
    // That pair calibrates the gen5 ON-CHIP counter: a multiplicative factor on
    // raw ticks, per (device family, wearing). These calibrate the LIVE 100 Hz
    // pedometer `pedometer()` feeds: a scale per ACTIVITY family (slow / brisk
    // / jog against the wearer's own count, everyday against the phone), with
    // its own version namespace. Sharing a table would let one model overwrite
    // the other's stored value — the same reasoning that keeps
    // `kLiveStepGainVersion` away from `kStepCalibrationVersion`.
    //
    // `live_step_calibration_run` keeps the individual runs, not just the fit,
    // because re-calibrating is meant to REFINE: the estimator is a ratio of
    // sums, so a stored history is what lets a second walk outweigh the first
    // by the steps it carried. Same shape as `step_calibration_day`.
    await db.execute('''
      CREATE TABLE IF NOT EXISTS live_step_calibration (
        category   TEXT NOT NULL,
        gain       REAL NOT NULL,
        n_runs     INTEGER NOT NULL,
        version    INTEGER NOT NULL,
        updated_ts INTEGER NOT NULL,
        PRIMARY KEY (category)
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS live_step_calibration_run (
        category       TEXT NOT NULL,
        run_ts         INTEGER NOT NULL,
        reference      TEXT NOT NULL,
        expected_steps INTEGER NOT NULL,
        raw_steps      INTEGER NOT NULL,
        cadence_spm    REAL NOT NULL,
        -- Nullable on purpose: a routine whose caller never measured these
        -- stores NULL rather than a fabricated 0.0, which would be
        -- indistinguishable from a real still reading.
        p2p_g          REAL,
        confidence     REAL,
        -- `kLiveStepCounterVersion` that produced raw_steps. NULL = a row
        -- banked before runs were tagged, i.e. the original counter.
        counter_version INTEGER,
        PRIMARY KEY (category, run_ts)
      )
    ''');
}

Future<void> _ldbEnsureLiveStepCalibrationCounterVersion(Database db) async {
    await LocalDb._addColumnIfMissing(
      db,
      'live_step_calibration_run',
      'counter_version',
      'INTEGER',
    );
    await db.delete(
      'live_step_calibration_run',
      where: 'counter_version IS NULL OR counter_version != ?',
      whereArgs: [kLiveStepCounterVersion],
    );
    await db.delete(
      'live_step_calibration',
      where: 'version IS NULL OR version != ?',
      whereArgs: [kLiveStepGainVersion],
    );
}

Future<void> _ldbCreateVendorSleepEpoch(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS vendor_sleep_epoch (
        device_id TEXT NOT NULL,
        night_onset_ts INTEGER NOT NULL,
        start_ts INTEGER NOT NULL,
        end_ts INTEGER NOT NULL,
        stage TEXT NOT NULL,
        source TEXT NOT NULL,
        decoded_at INTEGER NOT NULL,
        PRIMARY KEY (device_id, start_ts)
      )
    ''');
    await db.execute('CREATE INDEX IF NOT EXISTS idx_vendor_sleep_epoch_night '
        'ON vendor_sleep_epoch(night_onset_ts)');
    // The overlap and chain lookups in [_ldbPutVendorSleepEpochs] range on
    // end_ts: through the PK the newest night would walk every older row.
    await db.execute('CREATE INDEX IF NOT EXISTS idx_vendor_sleep_epoch_end '
        'ON vendor_sleep_epoch(device_id, end_ts)');
}

Future<void> _ldbCreateImportedMeasurement(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS imported_measurement (
        uuid TEXT PRIMARY KEY,
        ts INTEGER NOT NULL,
        kind TEXT NOT NULL,
        value REAL NOT NULL,
        unit TEXT NOT NULL,
        source TEXT NOT NULL
      )
    ''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_imported_measurement_kind '
      'ON imported_measurement(kind, ts)',
    );
}

Future<void> _ldbCreateDevice(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS device (
        id          TEXT PRIMARY KEY,
        adapter_id  TEXT,
        remote_id   TEXT,
        label       TEXT,
        tier        TEXT,
        first_seen  INTEGER NOT NULL,
        last_seen   INTEGER NOT NULL,
        role        TEXT NOT NULL DEFAULT 'paired',
        wearing     INTEGER NOT NULL DEFAULT 1
      )
    ''');
}

Future<void> _ldbCreateObservation(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS observation (
        device_id    TEXT NOT NULL DEFAULT '',
        ts_ms        INTEGER NOT NULL,
        date         TEXT NOT NULL,
        source_kind  TEXT NOT NULL,
        vendor_key   TEXT,
        key          TEXT,
        value        REAL,
        unit         TEXT,
        attribution  TEXT NOT NULL,
        CHECK (vendor_key IS NOT NULL OR key IS NOT NULL)
      )
    ''');
    await db.execute(
      'CREATE UNIQUE INDEX IF NOT EXISTS idx_observation_identity '
      'ON observation(device_id, ts_ms, source_kind, COALESCE(vendor_key, key))',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_observation_date '
      'ON observation(date, source_kind)',
    );
}

Future<void> _ldbCreateImportedWorkout(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS imported_workout (
        uuid TEXT PRIMARY KEY,
        start_ts INTEGER NOT NULL,
        end_ts INTEGER NOT NULL,
        kind TEXT NOT NULL,
        energy_kcal REAL,
        distance_m REAL,
        steps INTEGER,
        source TEXT NOT NULL
      )
    ''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_imported_workout_start '
      'ON imported_workout(start_ts)',
    );
}

Future<void> _ldbCreateExternalHr(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS external_hr (
        ts INTEGER NOT NULL,
        source TEXT NOT NULL,
        hr INTEGER NOT NULL,
        rr_ms TEXT,
        session_id TEXT,
        PRIMARY KEY (ts, source)
      )
    ''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_external_hr_session '
      'ON external_hr(session_id)',
    );
}

Future<void> _ldbCreateLiveCoverage(Database db, String kStepSourceBand, String kPrimaryDeviceId) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS live_coverage (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        start_ts INTEGER NOT NULL,
        end_ts INTEGER NOT NULL,
        steps INTEGER NOT NULL,
        day TEXT NOT NULL,
        source TEXT NOT NULL DEFAULT '$kStepSourceBand',
        device_id TEXT NOT NULL DEFAULT '$kPrimaryDeviceId'
      )
    ''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_live_coverage_day ON live_coverage(day)',
    );
}

Future<void> _ldbCreateDeviceCoverage(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS device_coverage (
        device_id TEXT NOT NULL,
        signal    TEXT NOT NULL,
        start_ts  INTEGER NOT NULL,
        end_ts    INTEGER NOT NULL,
        PRIMARY KEY (device_id, signal, start_ts)
      )
    ''');
    // The resolver's only query shape: every device's coverage for ONE signal
    // over ONE window. `signal` leads because it is always an equality, then
    // start_ts for the range scan.
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_coverage_window '
      'ON device_coverage(signal, start_ts, end_ts)',
    );
    // The ingest writer's query: the OPEN interval for one (device, signal),
    // which is the one with the highest start_ts. Without this, extending an
    // interval on every commit is a scan of the whole table.
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_coverage_device '
      'ON device_coverage(device_id, signal, start_ts DESC)',
    );
}

Future<void> _ldbCreateSignalPriority(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS signal_priority (
        signal    TEXT NOT NULL,
        device_id TEXT NOT NULL,
        rank      INTEGER NOT NULL,
        user_set  INTEGER NOT NULL DEFAULT 0,
        PRIMARY KEY (signal, device_id)
      )
    ''');
}

Future<void> _ldbEnsureLiveCoverageSource(Database db, String kStepSourceBand) async {
    await LocalDb._addColumnIfMissing(
      db,
      'live_coverage',
      'source',
      "TEXT NOT NULL DEFAULT '$kStepSourceBand'",
    );
}

Future<void> _ldbEnsureLiveCoverageDeviceId(Database db, String kPrimaryDeviceId) async {
    await LocalDb._addColumnIfMissing(
      db,
      'live_coverage',
      'device_id',
      "TEXT NOT NULL DEFAULT '$kPrimaryDeviceId'",
    );
}
