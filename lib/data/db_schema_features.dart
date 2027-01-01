part of 'db.dart';

// LocalDb owns the handle and the order of schema changes.

Future<void> _ldbCreateLiveWorkoutTally(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS live_workout_tally (
        workout_id     TEXT PRIMARY KEY,
        updated_ts     INTEGER NOT NULL,
        per_minute_hr  TEXT NOT NULL,
        zone_seconds   TEXT NOT NULL,
        seconds_by_bpm TEXT NOT NULL,
        max_hr_seen    INTEGER NOT NULL DEFAULT 0
      )
    ''');
}

Future<void> _ldbCreateCycleSymptom(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS cycle_symptom (
        date TEXT PRIMARY KEY,
        symptoms_json TEXT NOT NULL,
        note TEXT,
        updated_at INTEGER
      )
    ''');
}

Future<void> _ldbCreateNotifFired(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS notif_fired (
        key TEXT PRIMARY KEY,
        fired_at INTEGER NOT NULL
      )
    ''');
}

Future<void> _ldbCreateNotifSlots(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS notif_slots (
        category TEXT NOT NULL,
        dedupe_key TEXT NOT NULL,
        slot INTEGER NOT NULL,
        PRIMARY KEY (category, dedupe_key)
      )
    ''');
    await db.execute(
      'CREATE UNIQUE INDEX IF NOT EXISTS idx_notif_slots_owner '
      'ON notif_slots(category, slot)',
    );
}

Future<void> _ldbCreateAlarmSchedule(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS alarm_schedule (
        weekday INTEGER NOT NULL,
        hour    INTEGER NOT NULL,
        minute  INTEGER NOT NULL,
        enabled INTEGER NOT NULL DEFAULT 1,
        smart_window_minutes INTEGER NOT NULL DEFAULT 0,
        PRIMARY KEY (weekday)
      )
    ''');
}

Future<void> _ldbCreateAlarms(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS alarms (
        id                   TEXT PRIMARY KEY,
        hour                 INTEGER NOT NULL,
        minute               INTEGER NOT NULL,
        weekdays_mask        INTEGER NOT NULL DEFAULT 0,
        once_date            TEXT,
        label                TEXT NOT NULL DEFAULT '',
        enabled              INTEGER NOT NULL DEFAULT 1,
        smart_window_minutes INTEGER NOT NULL DEFAULT 0,
        updated_at           INTEGER NOT NULL DEFAULT 0
      )
    ''');
}

Future<void> _ldbCreateSleepNap(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS sleep_nap (
        day_id TEXT NOT NULL,
        start_ts INTEGER NOT NULL,
        end_ts INTEGER NOT NULL,
        source TEXT NOT NULL,
        created_at INTEGER NOT NULL,
        PRIMARY KEY (day_id, start_ts)
      )
    ''');
}

Future<void> _ldbCreateSleepOverride(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS sleep_override (
        day_id TEXT PRIMARY KEY,
        onset_ts INTEGER NOT NULL,
        offset_ts INTEGER NOT NULL,
        source TEXT NOT NULL,
        created_at INTEGER NOT NULL
      )
    ''');
}

Future<void> _ldbCreateJournalMetric(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS journal_metric (
        date TEXT NOT NULL,
        field TEXT NOT NULL,
        value REAL NOT NULL,
        at_min INTEGER,
        updated_at INTEGER NOT NULL,
        PRIMARY KEY (date, field)
      )
    ''');
    // Correlations read one field across every day, so the index is on the
    // field first — the primary key already covers day-scoped reads.
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_journal_metric_field '
      'ON journal_metric(field, date)',
    );
}

Future<void> _ldbCreateJournalFieldDef(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS journal_field_def (
        key TEXT PRIMARY KEY,
        label TEXT NOT NULL,
        kind TEXT NOT NULL,
        unit TEXT NOT NULL DEFAULT '',
        max_value REAL NOT NULL,
        step REAL NOT NULL,
        has_time INTEGER NOT NULL DEFAULT 0,
        weekdays INTEGER NOT NULL DEFAULT 0,
        created_at INTEGER NOT NULL
      )
    ''');
}

Future<void> _ldbCreateLabTables(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS lab_result (
        marker TEXT NOT NULL,
        taken_on TEXT NOT NULL,
        value REAL NOT NULL,
        unit TEXT NOT NULL,
        note TEXT NOT NULL DEFAULT '',
        updated_at INTEGER NOT NULL,
        PRIMARY KEY (marker, taken_on)
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS lab_marker_def (
        key TEXT PRIMARY KEY,
        label TEXT NOT NULL,
        unit TEXT NOT NULL,
        category TEXT NOT NULL,
        decimals INTEGER NOT NULL DEFAULT 1,
        ref_low REAL,
        ref_high REAL,
        created_at INTEGER NOT NULL
      )
    ''');
}

Future<void> _ldbCreateBreathingSessions(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS breathing_session (
        started_at INTEGER PRIMARY KEY,
        ended_at INTEGER NOT NULL,
        pattern TEXT NOT NULL,
        seconds INTEGER NOT NULL,
        coherence REAL,
        confidence REAL,
        pre_rmssd REAL,
        post_rmssd REAL
      )
    ''');
}

Future<void> _ldbEnsureBreathingWindowColumns(Database db) async {
    await LocalDb._addColumnIfMissing(db, 'breathing_session', 'pre_rmssd', 'REAL');
    await LocalDb._addColumnIfMissing(db, 'breathing_session', 'post_rmssd', 'REAL');
}

Future<void> _ldbCreateStrengthTables(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS strength_set (
        session_id TEXT NOT NULL,
        seq INTEGER NOT NULL,
        exercise_key TEXT NOT NULL,
        set_index INTEGER NOT NULL,
        reps INTEGER,
        load_kg REAL,
        rpe INTEGER,
        hold_sec INTEGER,
        rest_sec INTEGER,
        at_ts INTEGER,
        note TEXT NOT NULL DEFAULT '',
        PRIMARY KEY (session_id, seq)
      )
    ''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_strength_set_ex '
      'ON strength_set(exercise_key, at_ts)',
    );
    await db.execute('''
      CREATE TABLE IF NOT EXISTS exercise_def (
        key TEXT PRIMARY KEY,
        label TEXT NOT NULL,
        muscles_json TEXT NOT NULL DEFAULT '{}',
        equipment TEXT NOT NULL DEFAULT '',
        unilateral INTEGER NOT NULL DEFAULT 0,
        custom INTEGER NOT NULL DEFAULT 0,
        created_at INTEGER NOT NULL
      )
    ''');
}

Future<void> _ldbCreateUserTables(Database db) async {
    // journal — one row per day; tags is a JSON string list, note free text.
    await db.execute('''
      CREATE TABLE IF NOT EXISTS journal (
        date TEXT PRIMARY KEY,
        tags_json TEXT NOT NULL DEFAULT '[]',
        note TEXT NOT NULL DEFAULT '',
        updated_at INTEGER NOT NULL
      )
    ''');
    await LocalDb._createJournalMetric(db);
    await LocalDb._createJournalFieldDef(db);
    await LocalDb._createLabTables(db);
    await LocalDb._createBreathingSessions(db);
    await LocalDb._createStrengthTables(db);
    // Nutrition (food_entry + food_def) and medication (med_def + med_dose).
    // Both live in their own files with their models and rollup logic — the
    // DDL belongs next to the code that reads it, not two thousand lines away.
    await createNutritionTables(db);
    await createMedTables(db);
    // HYROX sessions and their round segments: hand-recorded race data, so
    // the creator lives here where onCreate, the onOpen repair pass and the
    // export database all run it. CREATE IF NOT EXISTS, so re-running is free.
    await createHyroxTables(db);
    // Triathlon sessions and their segments, same reasoning.
    await createTriathlonTables(db);
    // cycle_log — menstrual cycle markers; `kind` is 'start' (cycle start) etc.
    await db.execute('''
      CREATE TABLE IF NOT EXISTS cycle_log (
        date TEXT PRIMARY KEY,
        kind TEXT NOT NULL,
        note TEXT
      )
    ''');
    // sessions — manual/live/auto workouts; status 'live'|'done', zone tallies JSON.
    await db.execute('''
      CREATE TABLE IF NOT EXISTS sessions (
        id TEXT PRIMARY KEY,
        start_ts INTEGER NOT NULL,
        end_ts INTEGER,
        type TEXT NOT NULL,
        status TEXT NOT NULL,
        calories REAL,
        strain REAL,
        max_hr INTEGER,
        duration_min INTEGER,
        zone_min_json TEXT,
        steps INTEGER,
        cadence_spm INTEGER,
        hrr_bpm REAL,
        source TEXT NOT NULL DEFAULT 'manual',
        private INTEGER NOT NULL DEFAULT 0,
        device_family TEXT,
        trace_json TEXT,
        trace_samples INTEGER,
        rpe REAL,
        created_at INTEGER NOT NULL
      )
    ''');
    // workout_suggestions — opt-in "did you work out?" auto-detections. Never a
    // real session until the user confirms; `dismissed` hides a rejected one.
    await db.execute('''
      CREATE TABLE IF NOT EXISTS workout_suggestions (
        id TEXT PRIMARY KEY,
        date TEXT NOT NULL,
        start_ts INTEGER NOT NULL,
        end_ts INTEGER NOT NULL,
        avg_bpm INTEGER,
        peak_bpm INTEGER,
        duration_min INTEGER,
        sport TEXT,
        dismissed INTEGER NOT NULL DEFAULT 0,
        created_at INTEGER NOT NULL
      )
    ''');
    // notifications — locally-generated insight feed (illness/anomaly/temp/readiness).
    await db.execute('''
      CREATE TABLE IF NOT EXISTS notifications (
        id TEXT PRIMARY KEY,
        kind TEXT NOT NULL,
        title TEXT NOT NULL,
        body TEXT NOT NULL,
        date TEXT NOT NULL,
        created_at INTEGER NOT NULL,
        read INTEGER NOT NULL DEFAULT 0
      )
    ''');
}

Future<void> _ldbEnsureSessionTraceColumns(Database db) async {
    await LocalDb._addColumnIfMissing(db, 'sessions', 'trace_json', 'TEXT');
    await LocalDb._addColumnIfMissing(db, 'sessions', 'trace_samples', 'INTEGER');
}

Future<void> _ldbEnsureSessionLoadColumns(Database db) async {
    await LocalDb._addColumnIfMissing(db, 'sessions', 'load_kg', 'REAL');
    await LocalDb._addColumnIfMissing(db, 'sessions', 'body_kg', 'REAL');
}

Future<void> _ldbEnsureSessionEnteredDistanceColumn(Database db) async {
    await LocalDb._addColumnIfMissing(db, 'sessions', 'entered_distance_m', 'REAL');
}

/// The pauses of a live session (main v67, ours 98): a JSON list of
/// [startMs, endMs], written at stop. Kept whole through a retime, so undoing
/// one finds them again. NULL is "not known": no pause, or a session from
/// before this.
Future<void> _ldbEnsureSessionPausesColumn(Database db) async {
  await LocalDb._addColumnIfMissing(db, 'sessions', 'pauses_json', 'TEXT');
}

Future<void> _ldbEnsureSessionSchema(Database db) async {
    await LocalDb._addColumnIfMissing(db, 'sessions', 'steps', 'INTEGER');
    await LocalDb._addColumnIfMissing(db, 'sessions', 'hrr_bpm', 'REAL');
    // Mean HR over the session window. Stored rather than recomputed because
    // the 1 Hz substrate it comes from is pruned at `rawRetentionDays`: without
    // a column every workout older than that permanently loses its average,
    // while `max_hr` (already a column) survives. Additive + nullable, so old
    // rows read NULL — the truth for them — and the read path still recomputes
    // from the substrate while it is there.
    await LocalDb._addColumnIfMissing(db, 'sessions', 'avg_hr', 'INTEGER');
    // Submax VO2max estimate (ml/kg/min), backfilled from completed km
    // route splits — see `_submaxVo2maxFromSplits` in local_repository_impl.
    // ESTIMATE tier always; absent (NULL) is the honest default, not 0.
    await LocalDb._addColumnIfMissing(db, 'sessions', 'vo2max_estimate', 'REAL');
    // v43 (TS-09) — SESSION RPE. A SELF-REPORT, and labelled as one everywhere
    // it is ever shown. It exists to score the sessions heart rate cannot see
    // (lifting, climbing, anything intermittent) and its real value is the
    // DISAGREEMENT with TRIMP — a feeling compared against a measurement.
    //
    // NULLABLE WITH NO DEFAULT, and that is load-bearing: the set-level picker
    // already defaults to 7, which is a garbage-data mechanism already running.
    // A session nobody rated must read as UNRATED, not as a 7 somebody typed.
    // Skippable forever.
    await LocalDb._addColumnIfMissing(db, 'sessions', 'rpe', 'REAL');
    // Private session (v40): the user's "don't surface this one" flag. NOT NULL
    // DEFAULT 0 because every session that already exists was not marked
    // private — absence here is a real answer, not a missing measurement.
    await LocalDb._addColumnIfMissing(
      db,
      'sessions',
      'private',
      'INTEGER NOT NULL DEFAULT 0',
    );
    // Which strap measured this workout (v41) — see _ensureDeviceFamilyColumns.
    // NULL on every existing row, on a hand-entered session, and on an import:
    // no link produced them, so their provenance is genuinely unknown.
    await LocalDb._addColumnIfMissing(db, 'sessions', 'device_family', 'TEXT');
    // Measured walking cadence for the session (v43, steps/min) — the median of
    // the gait-like minutes the live 100 Hz pedometer counted (see
    // `ble/live_cadence.dart`). NULL means the session had no walking to have a
    // cadence for, which is most of them: it is an absence, never a 0.
    await LocalDb._addColumnIfMissing(db, 'sessions', 'cadence_spm', 'INTEGER');
    // Set only by `_reconcileOrphanedLiveWorkout` on a stale `status='live'`
    // row it finalizes without ever having seen the real finish: `end_ts` there
    // is reconcile-time, not a measurement. `_writeOneWorkout` skips any row
    // with this set so that fabricated duration never reaches Apple
    // Health/Health Connect on the next periodic export pass. NOT NULL DEFAULT
    // 0: every existing/normal row really did finish for real.
    await LocalDb._addColumnIfMissing(
      db,
      'sessions',
      'end_ts_fabricated',
      'INTEGER NOT NULL DEFAULT 0',
    );
    await LocalDb._ensureSessionTraceColumns(db);
    await LocalDb._ensureSessionLoadColumns(db);
    await LocalDb._ensureSessionEnteredDistanceColumn(db);
    await LocalDb._ensureSessionPausesColumn(db);
    // Which workout sensors scored a session ([stampSessionSensor]), one row
    // each: a strap serving both heart-rate services can hand the live
    // source from one to the other mid-workout. A side table, not a
    // `sessions` column: the stamp outlives the sensor's raw rows, which are
    // pruned at `rawRetentionDays`.
    await db.execute(
      'CREATE TABLE IF NOT EXISTS session_sensor '
      '(session_id TEXT NOT NULL, source TEXT NOT NULL, '
      'PRIMARY KEY (session_id, source))',
    );
    // A pre-release build keyed it by session alone; rebuild that shape so a
    // second sensor stops replacing the first. Every open, so a no-op after.
    // One transaction (joined to onUpgrade's from the ladder, real from
    // onOpen), and an orphaned `session_sensor_v1` left by a kill mid-rebuild
    // in an older build is resumed, same as [_migrateLegacyTable].
    await db.scopedTransaction((txn) async {
      final orphan = (await txn.rawQuery(
        "SELECT 1 FROM sqlite_master WHERE type = 'table' "
        "AND name = 'session_sensor_v1'",
      )).isNotEmpty;
      if (!orphan) {
        final pk = await txn.rawQuery('PRAGMA table_info(session_sensor)');
        if (pk.any((c) => c['name'] == 'source' && (c['pk'] as int? ?? 0) > 0)) {
          return;
        }
        await txn
            .execute('ALTER TABLE session_sensor RENAME TO session_sensor_v1');
      }
      await txn.execute(
        'CREATE TABLE IF NOT EXISTS session_sensor (session_id TEXT NOT NULL, '
        'source TEXT NOT NULL, PRIMARY KEY (session_id, source))',
      );
      await txn.execute('INSERT OR IGNORE INTO session_sensor '
          'SELECT session_id, source FROM session_sensor_v1');
      await txn.execute('DROP TABLE session_sensor_v1');
    });
    // `sessions` is keyed by a TEXT id, so every read that matters — the
    // workouts list, the activity tab, both `decoded_onehz` HR joins,
    // [sessionsInRange], [liveSessions] — was a full table scan plus a full
    // sort on an unindexed column. Nothing prunes `sessions` either (only an
    // explicit day delete), so the scan grows for the life of the install.
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_sessions_start ON sessions(start_ts)',
    );
}

Future<void> _ldbCreateWorkoutSuggestions(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS workout_suggestions (
        id TEXT PRIMARY KEY,
        date TEXT NOT NULL,
        start_ts INTEGER NOT NULL,
        end_ts INTEGER NOT NULL,
        avg_bpm INTEGER,
        peak_bpm INTEGER,
        duration_min INTEGER,
        sport TEXT,
        dismissed INTEGER NOT NULL DEFAULT 0,
        created_at INTEGER NOT NULL
      )
    ''');
}

Future<void> _ldbCreateWorkoutRoute(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS workout_route (
        session_id TEXT NOT NULL,
        seq INTEGER NOT NULL,
        ts_ms INTEGER NOT NULL,
        lat REAL NOT NULL,
        lng REAL NOT NULL,
        alt REAL,
        accuracy REAL,
        PRIMARY KEY (session_id, seq)
      )
    ''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_workout_route_session '
      'ON workout_route(session_id, seq)',
    );
}

Future<void> _ldbCreateWorkoutSplit(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS workout_split (
        session_id TEXT NOT NULL,
        km INTEGER NOT NULL,
        meters REAL NOT NULL,
        duration_sec INTEGER NOT NULL,
        avg_hr REAL,
        net_elev_m REAL,
        PRIMARY KEY (session_id, km)
      )
    ''');
}
