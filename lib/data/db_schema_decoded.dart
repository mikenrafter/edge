part of 'db.dart';

// Explicit-handle decoded schema and frozen historical migration helpers.
// LocalDb retains lifecycle, step ordering, and transaction ownership.

Future<void> _ldbEnsureDecodedOneHzBandFields(Database db) async {
    const cols = {
      'step_count': 'INTEGER',
      'step_cadence': 'INTEGER',
      'activity_class': 'INTEGER',
      'skin_temp_c': 'REAL',
      'on_wrist': 'INTEGER',
      'hr_valid': 'INTEGER',
      'hr_alt': 'INTEGER',
      // Ambient-light ADC, u16 @inner[70] on a gen4 R24 record. A RELATIVE
      // count on the user's own scale, never lux — and one-sided: bright means
      // bright, dark means nothing (a sleeve or a duvet reads dark in a lit
      // room). 0 is the absent sentinel, not a reading — see _queueDecodedOneHz.
      'ambient_raw': 'INTEGER',
      // Gen4 v24 u16 @inner[72], a relative temperature CANDIDATE (see
      // Sample.skinTempCand). The channel gen4's `skin_temp_adc` is built from;
      // `skin_temp_raw` (u16 @68) stays as stored and is no longer read as one.
      // Rows written before this column read NULL, which is the truth for them.
      'skin_temp_cand': 'INTEGER',
      // v43 (MT-12): the gen5 record's SECOND and THIRD temperature channels
      // (i16 ÷10 °C), decoded by protocol and dropped by the mapper until now.
      //
      // DELIBERATELY NOT NAMED AFTER A BODY PART. protocol itself calls their
      // semantics loose, and naming one of them is exactly how gen4's
      // `skin_temp_raw` came to feed readiness as if it were a skin
      // temperature. `temp_ch2` / `temp_ch3` is the channel index and nothing
      // else. If they turn out to be die or battery temperature they are not
      // body signals and stay unread — persisting them claims NOTHING, which
      // is the entire point of the column. Assume dual-heat-flux core temp is
      // UNAVAILABLE: that method needs two characterised sensors and a known
      // thermal resistance, and we have neither.
      'temp_ch2_c': 'REAL',
      'temp_ch3_c': 'REAL',
      // The band's own per-second signal-quality figure (log-variance, f32).
      // Its scale is the band's, so it can only ever be a WITHIN-NIGHT rank or
      // a weight — never a percentage, never a bar, never "HRV confidence 82%".
      'signal_quality_logvar': 'REAL',
      // MT-12's last channel: the band's own gravity-removed motion magnitude
      // for this second (f32 g). Named for what protocol says it is and
      // nothing more. It is NOT our ENMO — we do not know the band's window,
      // filter or statistic — so it may not be substituted for one, and
      // nothing reads it. Same contract as the two temp channels: persisting
      // claims nothing, and that is what makes it possible to find out later
      // whether it agrees with the ENMO we compute over the same seconds.
      //
      // Not a ladder rung. `_ensureDecodedOneHzBandFields` runs from
      // `_createDecodedStore`, which `_repairOpenSchema` calls on EVERY open,
      // so an existing install gets the column for one PRAGMA without
      // spending a schema version other branches are also reaching for.
      'dyn_accel_g': 'REAL',
      // The record's own sub-second, u16 in units of 1/32768 s. BOTH
      // GENERATIONS SEND IT and both decoders have always read it; nothing
      // carried it past the decoder, so every record in this table was pinned
      // to a whole second. Stored as the strap's own ticks, NOT converted to
      // ms: the conversion is lossy and the raw count is what the strap said.
      // See Sample.tsSubsec and beatTimesMs.
      'ts_subsec': 'INTEGER',
      // The band's own coarse wake/sleep code (2 bits: 0 wake, 1 still,
      // 2 sleep, 3 up) — gen5/MG, and gen4 v24 records (inner[80] bits 4-5).
      // Null on records that do not carry it.
      //
      // AN ENVELOPE, NOT A STAGE, and the column may only ever be read as one:
      // deep, light and REM all read `sleep`, and it lags true onset by ~10
      // minutes. It cannot improve a hypnogram and must never be written into
      // one. Its value is that it is an OUTSIDE OPINION on a staging pipeline
      // that is otherwise single-source — the disagreement between our sleep
      // window and the band's is a thing this app currently cannot even see.
      // Stored as the raw code rather than a name: a name freezes a meaning.
      // See Sample.bandSleepState for the evidence that it varies and means
      // what it says.
      'band_sleep_state': 'INTEGER',
      // A wearable's OWN RMSSD (ms) and breathing-rate (breaths/min)
      // readings, as raw timestamped samples ([NeutralSample.deviceRmssdMs]).
      // Policy exception PE-1: read ONLY by device_night_samples.dart, for an
      // admitted family. Nullable, no default: a row without one did not
      // report it.
      'dev_rmssd_ms': 'REAL',
      'dev_resp_brpm': 'REAL',
    };
    final have = await LocalDb._columnsOf(db, 'decoded_onehz');
    if (have.isEmpty) return; // table not created yet — the DDL carries them
    for (final e in cols.entries) {
      if (have.contains(e.key)) continue;
      await LocalDb._addColumnIfMissing(db, 'decoded_onehz', e.key, e.value);
    }
  }

Future<void> _ldbEnsureDeviceFamilyColumns(Database db) async {
    for (final t in const ['decoded_onehz', 'decoded_rr', 'sessions']) {
      await LocalDb._addColumnIfMissing(db, t, 'device_family', 'TEXT');
    }
  }

Future<void> _ldbEnsureSourceColumns(Database db) async {
    for (final t in const ['decoded_onehz', 'decoded_rr']) {
      await LocalDb._addColumnIfMissing(db, t, 'source', 'TEXT');
    }
  }

Future<void> _ldbEnsureBeatTimeColumn(Database db) =>
      LocalDb._addColumnIfMissing(db, 'decoded_rr', 'beat_ts_ms', 'INTEGER');

Future<void> _ldbCreateSamples(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS samples (
        device_id TEXT NOT NULL DEFAULT '',
        ts_ms INTEGER NOT NULL DEFAULT 0,
        counter INTEGER,
        ts INTEGER NOT NULL,
        hr INTEGER,
        PRIMARY KEY (device_id, ts_ms)
      )
    ''');
  }

Future<void> _ldbCreateDecodedStore(Database db) async {
    // KEYED BY rec_ts, NOT the band's record `counter`. The strap resets its
    // per-record counter to ~0 on every reboot, so `counter INTEGER PRIMARY KEY`
    // let a post-reboot record (counter=c, rec_ts=T2) REPLACE-evict a still-present
    // pre-reboot row (counter=c, rec_ts=T1) — silently and UNRECOVERABLY deleting
    // T1's only decoded 1 Hz row (raw_records is DROPped, so this store is the sole
    // system of record). rec_ts is unique per real second, so newest-wins REPLACE
    // on rec_ts is safe. `counter` is demoted to a NOT NULL forensic column (also
    // the keyset-cursor tiebreak in decodedOneHzBatchByRecTsRange, which never
    // fires now that rec_ts is unique).
    //
    // v47: KEYED BY (device_id, ts_ms), NOT rec_ts alone. `rec_ts` stays as the
    // indexed READ key — every query in this file and in health_export ranges
    // over it — but it can no longer be the identity, because a second device
    // measuring the same second is a DIFFERENT reading, and REPLACE on a
    // shared rec_ts silently deletes the first one (and no raw copy is kept
    // to rebuild it, so that loss is permanent). See [_rekeyTableByDevice].
    //
    // `device_id = ''` IS RESERVED PERMANENTLY FOR THE PRIMARY BAND. Not a
    // migration default — a standing rule, and it is load-bearing twice over:
    //  * The newest-wins dedupe above only works if every row from the one
    //    physical band shares one key value. A post-reboot counter reset and a
    //    re-drained record must still collide on (device_id, ts_ms).
    //  * A BLE `remoteId` is NOT STABLE (per-app CBPeripheral UUID on iOS, a
    //    rotating RPA on Android). Letting one reach this column would
    //    fragment one band into N identities across reinstalls, each with its
    //    own baseline. Only a SECONDARY device gets a real id, and only one an
    //    adapter issues from something the band emits across the handshake.
    //
    // `ts_ms` is `rec_ts * 1000` for every WHOOP row and for every row this
    // migration rewrites, so the key is EXACTLY as unique as it was — no
    // number moves. The millisecond resolution is there so a source faster
    // than 1 Hz has somewhere to land instead of REPLACE-ing itself down to
    // one row per second, which is the same defect in a different table.
    await db.execute('''
      CREATE TABLE IF NOT EXISTS decoded_onehz (
        device_id TEXT NOT NULL DEFAULT '',
        ts_ms INTEGER NOT NULL DEFAULT 0,
        -- NOT re-asserted NOT NULL, deliberately: [_rekeyTableByDevice] copies
        -- this column verbatim out of a table where SQLite never enforced it
        -- (a declared PRIMARY KEY on a legacy rowid table does not imply NOT
        -- NULL), and a constraint failure inside onUpgrade's one exclusive
        -- transaction quarantines the whole database (invariant 11).
        rec_ts INTEGER,
        counter INTEGER NOT NULL,
        hr INTEGER,
        ax REAL,
        ay REAL,
        az REAL,
        spo2_red_raw INTEGER,
        spo2_ir_raw INTEGER,
        skin_temp_raw INTEGER,
        step_count INTEGER,
        step_cadence INTEGER,
        activity_class INTEGER,
        skin_temp_c REAL,
        on_wrist INTEGER,
        hr_valid INTEGER,
        hr_alt INTEGER,
        ambient_raw INTEGER,
        skin_temp_cand INTEGER,
        device_family TEXT,
        source TEXT,
        temp_ch2_c REAL,
        temp_ch3_c REAL,
        signal_quality_logvar REAL,
        dyn_accel_g REAL,
        PRIMARY KEY (device_id, ts_ms)
      )
    ''');
    // v43: `hr` IS NULLABLE TOO, and it is the last sensor column to get there.
    //
    // `hr == 0` is this app's OFF-SKIN SENTINEL, and the NOT NULL forced every
    // record carrying no heart-rate field at all to be written as one. That is
    // a different claim — "the band was off your wrist" instead of "this record
    // has no HR" — and it is the reason the gen4 v25 record is archived instead
    // of banked: a 24 Hz PPG burst with a decoder-validated gravity vector and
    // genuinely no beat anywhere in it (ble_engine's own note says so), ~50 000
    // seconds per real export. NULL says the honest thing, and the app already
    // agrees with it everywhere: every SQL read of this column is gated
    // `hr > 0` (which NULL fails) or is an aggregate (which skips NULL), and
    // every Dart read lands NULL on the same 0 the substrate has always used
    // for "no heart rate this second".
    //
    // What it does NOT buy: a NULL-hr second is observed for the REST window
    // and UNOBSERVED for staging. It carries no beat, so it can never
    // contribute to a stage, an RHR, an HRV or the cardiac-evidence test —
    // analytics' observed mask is `sampled[i] && hrNear[i]` and only `sampled`
    // flips. Expect a 1-5 pp lift in observed fraction plus denser gravity.
    //
    // Every band-computed column above is NULLABLE ON PURPOSE: only a gen5 band
    // sends them, and a gen4 row must read back as "not reported", not as zero
    // steps / 0 °C / "off wrist". No DEFAULT, ever.
    //
    // v39: the SENSOR columns (ax/ay/az, spo2_*, skin_temp_raw) are nullable for
    // the same reason. They were `NOT NULL`, so `commitSyncBatch` coerced an
    // absent reading to `?? 0` and the ledger stored a fabricated measurement —
    // a real 0 g gravity vector and a real ADC count of 0. A record can
    // legitimately carry HR without accel (gen5 v18, and the gen4 R10-historical
    // path decodes HR/counter only), and gen5 has no equivalent of the gen4
    // optical/thermal ADCs at all, so those three are ALWAYS absent there.
    // Absence now lands as NULL. `_relaxDecodedSensorNulls` (v39) rebuilds the
    // table on existing installs.
    // `on_wrist` and `hr_valid` currently have NO honest writer at all — the
    // gen5 v18 bits once mapped onto them are disproven (see
    // `sampleFromGen5Historical` and _retireDisprovenOneHzColumns), so every
    // row written since that mapping change stores NULL. The columns are kept, nullable and
    // correctly shaped, for a source that can actually supply them; they are
    // NOT a place to park a plausible-looking bit.
    await LocalDb._ensureDecodedOneHzBandFields(db);
    // NO index on `counter`. There was one, described as a forensic-only
    // lookup — and nothing in the app ever filtered or ordered by `counter`
    // alone (every decoded read is `ORDER BY rec_ts, counter`, which a
    // single-column counter index cannot serve). It cost a b-tree insert per
    // 1 Hz record on the hottest write path in the app, ~1.7 MB/day of disk,
    // and the inserts were NON-SEQUENTIAL because `counter` resets to ~0 on a
    // band reboot — so it was paying page splits on the ingest path for a
    // query nobody makes. Dropped for existing installs in _repairOpenSchema.
    // decoded_rr shares its parent's key EXACTLY, one level deeper: PRIMARY KEY
    // (device_id, ts_ms, beat_index) against the parent's (device_id, ts_ms).
    // Parent and child still delete/replace by the SAME key, so no orphan guard
    // is needed — and that is the whole reason the two keys must move together.
    // Before v47 `_queueRrBeats` cleared the second with an unscoped
    // `DELETE ... WHERE rec_ts = ?`, which for a second device deleted the
    // FIRST band's beats for that second and could not be undone.
    // rr_ts_ms (= rec_ts*1000) stays as the per-beat timestamp the compute
    // worker reads; `rec_ts` stays as the indexed range key.
    await db.execute('''
      CREATE TABLE IF NOT EXISTS decoded_rr (
        device_id TEXT NOT NULL DEFAULT '',
        ts_ms INTEGER NOT NULL DEFAULT 0,
        rec_ts INTEGER NOT NULL,
        beat_index INTEGER NOT NULL,
        rr_ts_ms INTEGER NOT NULL,
        rr_ms INTEGER NOT NULL,
        device_family TEXT,
        source TEXT,
        PRIMARY KEY (device_id, ts_ms, beat_index)
      )
    ''');
    // rec_ts USED TO BE THE KEY, and the key was the only index — every read in
    // this file and in health_export ranges over it. Without these the v47
    // re-key turns each of them into a full table scan.
    //
    // GUARDED ON THE COLUMN, not on IF NOT EXISTS. This helper runs MID-LADDER
    // too (`_rekeyDecodedStoreByRecTs`, oldV<33), where `decoded_rr` is still
    // the counter-keyed shape and has no `rec_ts` at all — and an index on a
    // missing column throws inside onUpgrade's one exclusive transaction and
    // quarantines the whole database (invariant 11).
    //
    // TWO COLUMNS EACH, matching each table's `ORDER BY` exactly — `rec_ts,
    // counter` on the parent and `rec_ts, beat_index` on the child — so the
    // ordering comes out of the index and the planner needs no temp b-tree.
    //
    // ponytail: rec_ts kept as a second, indexed time axis. `ts_ms` is
    // `rec_ts * 1000` for every row this app writes, so these reads COULD range
    // on ts_ms and ride the PK for free — measured ~4.5 MB per 3-day store per
    // index, on the hottest write path. Not done here because ~20 call sites in
    // this file plus health_export range on rec_ts, and phase 2 is meant to
    // change no read. Fold it in when a reader is being touched anyway.
    for (final t in const {
      'decoded_onehz': 'rec_ts, counter',
      'decoded_rr': 'rec_ts, beat_index',
    }.entries) {
      if ((await LocalDb._columnsOf(db, t.key)).contains('rec_ts')) {
        await db.execute(
          'CREATE INDEX IF NOT EXISTS idx_${t.key}_rects ON ${t.key}(${t.value})',
        );
      }
    }
    // Existing installs get these here (ADD COLUMN, idempotent).
    await LocalDb._ensureDeviceFamilyColumns(db);
    await LocalDb._ensureSourceColumns(db);
    await LocalDb._ensureBeatTimeColumn(db);
  }

Future<void> _ldbRebuildCanonicalDecodedStore(Database db) async {
    // FROZEN v17 step: it dedups the OLD counter-keyed decoded tables by rec_ts
    // via a `decoded_rr.counter` join. If the store is ALREADY rec_ts-keyed (the
    // ladder created it fresh at v11 with the current schema, so decoded_rr has
    // no `counter` column), it is already canonical — this rebuild is impossible
    // and unnecessary, so skip it. A genuinely old (counter-keyed) store still
    // gets the original rebuild here, and the v33 re-key converts it afterward.
    final rrCols = await db.rawQuery('PRAGMA table_info(decoded_rr)');
    if (rrCols.isNotEmpty && !rrCols.any((c) => c['name'] == 'counter')) return;
    // Guarantee the OLD-schema source tables exist before we SELECT from them.
    // On upgrade paths from before the decoded store landed they were never
    // created, so this rebuild threw "no such table" and bricked openDatabase.
    await db.execute('''
      CREATE TABLE IF NOT EXISTS decoded_onehz (
        counter INTEGER PRIMARY KEY, rec_ts INTEGER NOT NULL,
        hr INTEGER NOT NULL, ax REAL NOT NULL, ay REAL NOT NULL, az REAL NOT NULL,
        spo2_red_raw INTEGER NOT NULL, spo2_ir_raw INTEGER NOT NULL,
        skin_temp_raw INTEGER NOT NULL
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS decoded_rr (
        counter INTEGER NOT NULL, beat_index INTEGER NOT NULL,
        rr_ts_ms INTEGER NOT NULL, rr_ms INTEGER NOT NULL,
        PRIMARY KEY (counter, beat_index)
      )
    ''');
    await db.execute('DROP TABLE IF EXISTS _decoded_onehz_new');
    await db.execute('DROP TABLE IF EXISTS _decoded_rr_new');
    // Drop any leftover temp-named indexes BEFORE recreating them. SQLite index
    // names are database-GLOBAL, and a prior rebuild's `ALTER TABLE _decoded_*_new
    // RENAME TO decoded_*` leaks these `_new` index names onto the FINAL tables
    // (a renamed table keeps its indexes, names and all). On a re-run the plain
    // `CREATE INDEX idx_decoded_onehz_new_rects ...` then throws "index already
    // exists", which fails openDatabase → the upgrade never commits → the rebuild
    // re-runs every launch → app stuck on the loading screen. Dropping the names
    // first makes this rebuild fully idempotent and breaks that loop.
    for (final ix in const [
      'idx_decoded_onehz_new_rects',
      'idx_decoded_onehz_new_rec_ts_unique',
      'idx_decoded_rr_new_counter',
      'idx_decoded_rr_new_ts',
      'idx_decoded_rr_new_ts_beat_unique',
    ]) {
      await db.execute('DROP INDEX IF EXISTS $ix');
    }
    await db.execute('''
      CREATE TABLE _decoded_onehz_new (
        counter INTEGER PRIMARY KEY,
        rec_ts INTEGER NOT NULL,
        -- `hr` IS NULLABLE ON EVERY INTERMEDIATE TABLE OF THE LADDER, not just
        -- the final one. These rebuilds are copy TARGETS for rows an EARLIER
        -- rung already wrote, and since v43 `_queueDecodedOneHz` writes NULL
        -- for a record with no heart rate (`hr == 0` was the off-skin
        -- sentinel — ordinary, not rare). A NOT NULL here fails the copy,
        -- throws inside the one exclusive onUpgrade transaction, and
        -- quarantines the database. See _relaxDecodedHrNull.
        hr INTEGER,
        ax REAL NOT NULL,
        ay REAL NOT NULL,
        az REAL NOT NULL,
        spo2_red_raw INTEGER NOT NULL,
        spo2_ir_raw INTEGER NOT NULL,
        skin_temp_raw INTEGER NOT NULL
      )
    ''');
    await db.execute(
      'CREATE INDEX idx_decoded_onehz_new_rects ON _decoded_onehz_new(rec_ts, counter)',
    );
    await db.execute(
      'CREATE UNIQUE INDEX idx_decoded_onehz_new_rec_ts_unique '
      'ON _decoded_onehz_new(rec_ts)',
    );
    await db.execute('''
      CREATE TABLE _decoded_rr_new (
        counter INTEGER NOT NULL,
        beat_index INTEGER NOT NULL,
        rr_ts_ms INTEGER NOT NULL,
        rr_ms INTEGER NOT NULL,
        PRIMARY KEY (counter, beat_index)
      )
    ''');
    await db.execute(
      'CREATE INDEX idx_decoded_rr_new_counter ON _decoded_rr_new(counter, beat_index)',
    );
    await db.execute(
      'CREATE INDEX idx_decoded_rr_new_ts ON _decoded_rr_new(rr_ts_ms)',
    );
    await db.execute(
      'CREATE UNIQUE INDEX idx_decoded_rr_new_ts_beat_unique '
      'ON _decoded_rr_new(rr_ts_ms, beat_index)',
    );
    await db.execute(
      'INSERT OR IGNORE INTO _decoded_onehz_new '
      '(counter, rec_ts, hr, ax, ay, az, spo2_red_raw, spo2_ir_raw, skin_temp_raw) '
      'SELECT d.counter, d.rec_ts, d.hr, d.ax, d.ay, d.az, '
      'd.spo2_red_raw, d.spo2_ir_raw, d.skin_temp_raw '
      'FROM decoded_onehz d '
      'JOIN ('
      '  SELECT rec_ts, MIN(counter) AS keep_counter '
      '  FROM decoded_onehz GROUP BY rec_ts'
      ') k '
      'ON k.rec_ts = d.rec_ts AND k.keep_counter = d.counter '
      'ORDER BY d.rec_ts ASC, d.counter ASC',
    );
    await db.execute(
      'INSERT OR IGNORE INTO _decoded_rr_new(counter, beat_index, rr_ts_ms, rr_ms) '
      'SELECT rr.counter, rr.beat_index, rr.rr_ts_ms, rr.rr_ms '
      'FROM decoded_rr rr '
      'JOIN _decoded_onehz_new onehz ON onehz.counter = rr.counter '
      'ORDER BY rr.rr_ts_ms ASC, rr.beat_index ASC, rr.counter ASC',
    );
    await db.execute('DROP TABLE IF EXISTS decoded_rr');
    await db.execute('DROP TABLE IF EXISTS decoded_onehz');
    await db.execute('ALTER TABLE _decoded_onehz_new RENAME TO decoded_onehz');
    await db.execute('ALTER TABLE _decoded_rr_new RENAME TO decoded_rr');
  }

Future<void> _ldbRelaxDecodedSensorNulls(Database db) async {
    // No table yet (fresh-ish upgrade path) ⇒ the current DDL already carries
    // the nullable columns and there is nothing to rebuild.
    if ((await LocalDb._columnsOf(db, 'decoded_onehz')).isEmpty) return;
    await LocalDb._ensureDecodedOneHzBandFields(db);
    await db.execute('DROP TABLE IF EXISTS _decoded_onehz_v39');
    await db.execute('''
      CREATE TABLE _decoded_onehz_v39 (
        rec_ts INTEGER PRIMARY KEY,
        counter INTEGER NOT NULL,
        hr INTEGER, -- nullable on every intermediate: see _decoded_onehz_new
        ax REAL,
        ay REAL,
        az REAL,
        spo2_red_raw INTEGER,
        spo2_ir_raw INTEGER,
        skin_temp_raw INTEGER,
        step_count INTEGER,
        step_cadence INTEGER,
        activity_class INTEGER,
        skin_temp_c REAL,
        on_wrist INTEGER,
        hr_valid INTEGER,
        hr_alt INTEGER
      )
    ''');
    const cols =
        'rec_ts, counter, hr, ax, ay, az, spo2_red_raw, spo2_ir_raw, '
        'skin_temp_raw, step_count, step_cadence, activity_class, skin_temp_c, '
        'on_wrist, hr_valid, hr_alt';
    await db.execute(
      'INSERT OR REPLACE INTO _decoded_onehz_v39 ($cols) '
      'SELECT $cols FROM decoded_onehz ORDER BY rec_ts ASC',
    );
    await db.execute('DROP TABLE IF EXISTS decoded_onehz');
    await db.execute('ALTER TABLE _decoded_onehz_v39 RENAME TO decoded_onehz');
  }

String _ldbRebuildDdlBody(
    List<Map<String, Object?>> info, {
    Set<String> dropNotNull = const {},
    List<String> prepend = const [],
    List<String>? primaryKey,
  }) {
    final own = [
      for (final c in info)
        if ((((c['pk'] as num?)?.toInt()) ?? 0) > 0) c,
    ]..sort(
        (a, b) => ((a['pk'] as num).toInt()).compareTo((b['pk'] as num).toInt()),
      );
    final key = primaryKey ?? [for (final c in own) c['name'] as String];
    final inline = key.length == 1 ? key.first : null;
    final defs = <String>[...prepend];
    for (final c in info) {
      final name = c['name'] as String;
      final dflt = c['dflt_value'];
      final notNull =
          (((c['notnull'] as num?)?.toInt()) ?? 0) == 1 &&
          !dropNotNull.contains(name);
      defs.add(
        '$name ${(c['type'] as String?) ?? ''}'
        '${name == inline ? ' PRIMARY KEY' : ''}'
        '${notNull ? ' NOT NULL' : ''}'
        '${dflt == null ? '' : ' DEFAULT $dflt'}',
      );
    }
    if (inline == null && key.isNotEmpty) {
      defs.add('PRIMARY KEY (${key.join(', ')})');
    }
    return defs.join(', ');
  }

Future<void> _ldbRekeyStoresByDeviceId(Database db) async {
    await LocalDb._rekeyTableByDevice(db, 'decoded_onehz');
    await LocalDb._rekeyTableByDevice(db, 'decoded_rr', keyTail: const ['beat_index']);
    await LocalDb._rekeyTableByDevice(db, 'samples', timeCol: 'ts');
  }

Future<void> _ldbRekeyTableByDevice(
    Database db,
    String table, {
    String timeCol = 'rec_ts',
    List<String> keyTail = const [],
  }) async {
    final info = await db.rawQuery('PRAGMA table_info($table)');
    // Table absent on this upgrade path ⇒ the current DDL already carries the
    // new key and there is nothing to rebuild.
    if (info.isEmpty) return;
    final names = [for (final c in info) c['name'] as String];
    if (names.contains('device_id')) return;
    final tmp = '_${table}_v47';
    await db.execute('DROP TABLE IF EXISTS $tmp');
    await db.execute(
      'CREATE TABLE $tmp (${LocalDb._rebuildDdlBody(
        info,
        prepend: const [
          "device_id TEXT NOT NULL DEFAULT ''",
          'ts_ms INTEGER NOT NULL DEFAULT 0',
        ],
        primaryKey: ['device_id', 'ts_ms', ...keyTail],
      )})',
    );
    final cols = names.join(', ');
    // COALESCE because a declared PRIMARY KEY on a legacy rowid table does NOT
    // enforce NOT NULL — a NULL time column would put a NULL in the new key,
    // where it compares unequal to itself and escapes the retention prune
    // forever. 0 is behind every cutoff, so such a row is pruned on the next
    // pass instead of leaking.
    await db.execute(
      'INSERT OR REPLACE INTO $tmp (device_id, ts_ms, $cols) '
      "SELECT '', COALESCE($timeCol, 0) * 1000, $cols "
      'FROM $table ORDER BY $timeCol ASC',
    );
    // The COPIED column is normalised too, or the row escapes anyway:
    // `pruneDecodedBeforeRecTs` and `deleteDays` both filter the ORIGINAL
    // time column (`rec_ts < ?`), never the key, and `NULL < ?` is NULL.
    // Without this the row is immortal AND invisible — every read gates > 0.
    await db.execute('UPDATE $tmp SET $timeCol = 0 WHERE $timeCol IS NULL');
    await db.execute('DROP TABLE IF EXISTS $table');
    await db.execute('ALTER TABLE $tmp RENAME TO $table');
  }

Future<void> _ldbRekeyByDeviceIdV51(
    Database db,
    String table, {
    required List<String> keyTail,
    required String kPrimaryDeviceId,
  }) async {
    final info = await db.rawQuery('PRAGMA table_info($table)');
    if (info.isEmpty) return;
    final names = [for (final c in info) c['name'] as String];
    if (names.contains('device_id')) return;
    final tmp = '_${table}_v51';
    await db.execute('DROP TABLE IF EXISTS $tmp');
    await db.execute(
      'CREATE TABLE $tmp (${LocalDb._rebuildDdlBody(
        info,
        prepend: ["device_id TEXT NOT NULL DEFAULT '$kPrimaryDeviceId'"],
        primaryKey: ['device_id', ...keyTail],
      )})',
    );
    final cols = names.join(', ');
    await db.execute(
      "INSERT OR IGNORE INTO $tmp (device_id, $cols) SELECT '', $cols FROM $table",
    );
    await db.execute('DROP TABLE IF EXISTS $table');
    await db.execute('ALTER TABLE $tmp RENAME TO $table');
  }

Future<void> _ldbRelaxDecodedHrNull(Database db) async {
    final info = await db.rawQuery('PRAGMA table_info(decoded_onehz)');
    // No table yet on this upgrade path ⇒ the current DDL already carries a
    // nullable `hr` and there is nothing to rebuild.
    if (info.isEmpty) return;
    final hr = info.where((c) => c['name'] == 'hr');
    if (hr.isEmpty || (hr.first['notnull'] as num?)?.toInt() != 1) return;

    final names = [for (final c in info) c['name'] as String];
    await db.execute('DROP TABLE IF EXISTS _decoded_onehz_v43');
    await db.execute(
      'CREATE TABLE _decoded_onehz_v43 '
      '(${LocalDb._rebuildDdlBody(info, dropNotNull: const {'hr'})})',
    );
    final cols = names.join(', ');
    await db.execute(
      'INSERT OR REPLACE INTO _decoded_onehz_v43 ($cols) '
      'SELECT $cols FROM decoded_onehz ORDER BY rec_ts ASC',
    );
    await db.execute('DROP TABLE IF EXISTS decoded_onehz');
    await db.execute('ALTER TABLE _decoded_onehz_v43 RENAME TO decoded_onehz');
  }

Future<void> _ldbRekeyDecodedStoreByRecTs(Database db) async {
    // The source tables may not exist on a pre-decoded-store upgrade path; a
    // create (new schema, IF NOT EXISTS) makes the copy a safe no-op there. On a
    // normal path the OLD-schema tables already exist and this is a no-op — the
    // columns we SELECT (rec_ts, counter, hr, …; beat_index, rr_ts_ms, rr_ms)
    // are present in both the old and new decoded schemas.
    await LocalDb._createDecodedStore(db);
    await db.execute('DROP TABLE IF EXISTS _decoded_onehz_v33');
    await db.execute('DROP TABLE IF EXISTS _decoded_rr_v33');
    await db.execute('''
      CREATE TABLE _decoded_onehz_v33 (
        rec_ts INTEGER PRIMARY KEY,
        counter INTEGER NOT NULL,
        hr INTEGER, -- nullable on every intermediate: see _decoded_onehz_new
        ax REAL,
        ay REAL,
        az REAL,
        spo2_red_raw INTEGER,
        spo2_ir_raw INTEGER,
        skin_temp_raw INTEGER
      )
    ''');
    // Sensor columns nullable from the start (the v39 shape). They used to be
    // NOT NULL here, which bricked step 19: the rung backfills straight into
    // this rebuilt table via _queueDecodedOneHz, which writes a real NULL for
    // an absent reading. Same reason as _relaxDecodedSensorNulls — absence is
    // not a zero g vector and not an ADC count of 0.
    await db.execute('''
      CREATE TABLE _decoded_rr_v33 (
        rec_ts INTEGER NOT NULL,
        beat_index INTEGER NOT NULL,
        rr_ts_ms INTEGER NOT NULL,
        rr_ms INTEGER NOT NULL,
        PRIMARY KEY (rec_ts, beat_index)
      )
    ''');
    // Deterministic newest-wins: ORDER BY rec_ts, counter so INSERT OR REPLACE on
    // the rec_ts PK keeps the highest-counter (latest-offloaded) row per second.
    await db.execute(
      'INSERT OR REPLACE INTO _decoded_onehz_v33 '
      '(rec_ts, counter, hr, ax, ay, az, spo2_red_raw, spo2_ir_raw, skin_temp_raw) '
      'SELECT rec_ts, counter, hr, ax, ay, az, spo2_red_raw, spo2_ir_raw, skin_temp_raw '
      'FROM decoded_onehz ORDER BY rec_ts ASC, counter ASC',
    );
    // rec_ts derived from rr_ts_ms (= rec_ts*1000 by construction). Pre-fix orphan
    // beats (owning row evicted) re-home onto their real second here.
    await db.execute(
      'INSERT OR REPLACE INTO _decoded_rr_v33 (rec_ts, beat_index, rr_ts_ms, rr_ms) '
      'SELECT rr_ts_ms / 1000, beat_index, rr_ts_ms, rr_ms '
      'FROM decoded_rr ORDER BY rr_ts_ms ASC, beat_index ASC',
    );
    await db.execute('DROP TABLE IF EXISTS decoded_rr');
    await db.execute('DROP TABLE IF EXISTS decoded_onehz');
    await db.execute('ALTER TABLE _decoded_onehz_v33 RENAME TO decoded_onehz');
    await db.execute('ALTER TABLE _decoded_rr_v33 RENAME TO decoded_rr');
    // The rebuild drops the band-computed columns, so put them straight back.
    // Step 33 got away with it because step 34 re-adds them on the next rung;
    // step 19 does NOT — it backfills through _queueDecodedOneHz on the very
    // next line, which names step_count/…/hr_alt, so SQLite threw `no such
    // column: step_count`, the whole exclusive ladder rolled back, and every
    // upgrade from schema <= 18 went down the quarantine-and-rebuild path.
    // Idempotent (ADD COLUMN only when missing), so step 34 stays a no-op.
    await LocalDb._ensureDecodedOneHzBandFields(db);
    // The rec_ts PK auto-indexes and nothing reads by `counter`, so the rebuilt
    // tables carry no secondary index at all.
  }

Future<void> _ldbCreateRaw(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS raw_records (
        counter INTEGER PRIMARY KEY,
        hex TEXT NOT NULL,
        packet_type INTEGER,
        captured_at INTEGER NOT NULL,
        rec_ts INTEGER NOT NULL DEFAULT 0,
        uploaded INTEGER NOT NULL DEFAULT 0
      )
    ''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_raw_unuploaded ON raw_records(uploaded, captured_at) WHERE uploaded = 0',
    );
    // rec_ts is the bucketing/window key for the DerivationEngine.
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_raw_rects ON raw_records(rec_ts)',
    );
  }

Future<void> _ldbBackfillRecTs(Database db) async {
    final rows = await db.query(
      'raw_records',
      columns: ['hex', 'captured_at'],
      where: 'rec_ts = 0 OR rec_ts IS NULL',
    );
    if (rows.isEmpty) return;
    final batch = db.batch();
    for (final r in rows) {
      final hex = r['hex'] as String;
      final capturedSec = ((r['captured_at'] as int?) ?? 0) ~/ 1000;
      final ts = LocalDb.decodeRecTs(hex, fallbackSec: capturedSec);
      batch.update(
        'raw_records',
        {'rec_ts': ts},
        where: 'hex = ?',
        whereArgs: [hex],
      );
    }
    await batch.commit(noResult: true);
  }

Future<void> _ldbBackfillDecodedStore(Database db) async {
    // MUST run before the first insert. This backfill writes through
    // `_queueDecodedOneHz`, which since v43 writes NULL for a record with no
    // heart rate — and it is called from the oldV<11 and oldV<20 rungs, where
    // `decoded_onehz.hr` is still `NOT NULL`. An off-skin record (hr = 0, which
    // is ordinary, not rare) would then fail the constraint, throw inside
    // `onUpgrade`, roll the WHOLE ladder back and quarantine the database — the
    // standing trap this file is full of guards against. Self-skipping (one
    // PRAGMA) once the column is already nullable.
    await LocalDb._relaxDecodedHrNull(db);
    // SAME REASON, THE OTHER DIRECTION: these two columns are NEWER than this
    // backfill, and unlike `ambient_raw` / `dyn_accel_g` (which are null on
    // everything a pre-v11 `raw_records` can hold, so the omit-when-null form
    // never names them) the sub-second is present on every real gen4 record
    // being replayed here. Naming a column the ladder has not handed back yet
    // throws inside onUpgrade's single transaction and quarantines the whole
    // database. Both are ADD COLUMN, idempotent, and no-ops on a missing table.
    await LocalDb._addColumnIfMissing(db, 'decoded_onehz', 'ts_subsec', 'INTEGER');
    await LocalDb._ensureBeatTimeColumn(db);
    const pageSize = 1000;
    int afterCounter = -1;
    while (true) {
      final rows = await db.query(
        'raw_records',
        columns: ['counter', 'hex', 'packet_type', 'captured_at', 'rec_ts'],
        where: 'counter > ? AND packet_type = ?',
        whereArgs: [afterCounter, 47],
        orderBy: 'counter ASC',
        limit: pageSize,
      );
      if (rows.isEmpty) return;
      final batch = db.batch();
      for (final row in rows) {
        final raw = RawRecord(
          counter: (row['counter'] as num?)?.toInt() ?? 0,
          packetType: (row['packet_type'] as num?)?.toInt() ?? 0,
          hex: row['hex'] as String,
          capturedAt: (row['captured_at'] as num?)?.toInt() ?? 0,
          recTs: (row['rec_ts'] as num?)?.toInt(),
        );
        // MID-LADDER: `device_id` / `ts_ms` do not exist yet (v47 rung). See
        // _queueDecodedOneHz's `preDeviceKey`.
        LocalDb._queueDecodedOneHz(batch, raw, null, preDeviceKey: true);
      }
      await batch.commit(noResult: true);
      afterCounter = (rows.last['counter'] as num?)?.toInt() ?? afterCounter;
      if (rows.length < pageSize) return;
    }
  }

