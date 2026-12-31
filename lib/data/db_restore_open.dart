part of 'db.dart';

// LocalDb owns the operation gate, live database, progress and merge lifecycle.

Future<ImportSummary> _ldbWithRestoreSource(
  String path,
  Future<ImportSummary> Function(String) restore,
) async {
  if (!await File(path).exists()) {
    throw const FileSystemException('Backup file not found');
  }
  if (await sniffFile(path) != ImportContainer.gzip) {
    return restore(path);
  }
  final work = await Directory.systemTemp.createTemp('openstrap_restore_');
  try {
    final inflated = await inflateGzip(path, work);
    if (inflated == null || await sniffFile(inflated) != ImportContainer.sqlite) {
      throw const ImportFormatException(
        'That file unpacked to something that is not an OpenStrap database.',
      );
    }
    return await restore(inflated);
  } finally {
    // The inflated copy is a full second copy of the database, so it goes
    // whether the import worked or not.
    try {
      if (work.existsSync()) await work.delete(recursive: true);
    } catch (_) {
      /* the OS reclaims the temp dir eventually */
    }
  }
}

Future<bool> _ldbBackupPrefsFreshInstall(Database db, {required bool pending}) async {
  final prefs = await SharedPreferences.getInstance();
  await prefs.reload();
  if (prefs.getBool('onboard.completed') == true ||
      prefs.containsKey('onboarding_choice') ||
      prefs.containsKey('local_profile_json') ||
      await LocalDb.getCursor(LocalDb._kSettingsImported) != null) {
    return false;
  }
  if (pending) return true;
  final candidates = {
    ..._ldbRestoreEditedKeys().keys,
    'decoded_onehz',
    'decoded_rr',
    'samples',
    'day_result',
    'observation',
    'sessions',
    'journal',
    'substrate_archive',
    'raw_archive',
    'imported_workout',
    'imported_measurement',
    'lab_result',
    'food_entry',
    'med_dose',
    'strength_set',
    'cycle_log',
    'breathing_session',
    'sleep_nap',
  };
  // Some stores, including raw_archive, are created lazily.
  final tables = {
    for (final row in await db.rawQuery("SELECT name FROM sqlite_master WHERE type = 'table'"))
      row['name'],
  };
  final probes = [
    for (final table in candidates)
      if (tables.contains(table)) 'EXISTS(SELECT 1 FROM $table)',
  ];
  if (probes.isEmpty) return true;
  return (await db.rawQuery('SELECT ${probes.join(' OR ')} AS populated')).single['populated'] == 0;
}

// Inspect before the merge can make a fresh phone look established.
Future<
  ({
    List<NumberMapping> algorithms,
    bool hasSettings,
    bool hasUnifiedAlarms,
    List<Map<String, Object?>>? legacyBackupRows,
    bool skipLegacySchedule,
  })
>
_ldbInspectRestore(String path) async {
  final src = await openDatabase(path, readOnly: true, singleInstance: false);
  final List<NumberMapping> algorithms;
  final bool hasSettings;
  final bool hasUnifiedAlarms;
  final List<Map<String, Object?>>? legacyBackupRows;
  final bool skipLegacySchedule;
  try {
    final refusal = await judgeDatabase(src);
    if (refusal != null) throw StoreRefused(refusal);
    algorithms = await LocalDb._objectType(src, 'build_line') == 'table'
        ? const []
        : kMainNumbers.algo;
    hasSettings = await LocalDb._objectType(src, 'backup_prefs') == 'table';
    final hasLegacySchedule =
        await LocalDb._objectType(src, 'alarm_schedule') == 'table' &&
        (await src.rawQuery('SELECT 1 FROM alarm_schedule LIMIT 1')).isNotEmpty;
    final srcHasAlarmsTable = await LocalDb._objectType(src, 'alarms') == 'table';
    hasUnifiedAlarms =
        srcHasAlarmsTable && (await src.rawQuery('SELECT 1 FROM alarms LIMIT 1')).isNotEmpty;
    final srcHasAlarmsMigrated =
        await LocalDb._objectType(src, 'sync_cursor') == 'table' &&
        (await src.rawQuery(
          "SELECT 1 FROM sync_cursor WHERE name = 'alarms_migrated_v1' LIMIT 1",
        )).isNotEmpty;
    // Only treat as a legacy-only backup when `alarms` is absent or never
    // migrated yet; a modern backup with an empty `alarms` table (after
    // migration) intentionally has no alarms.
    final isLegacyOnlyBackup =
        hasLegacySchedule && !hasUnifiedAlarms && !(srcHasAlarmsTable && srcHasAlarmsMigrated);
    skipLegacySchedule = hasUnifiedAlarms || (srcHasAlarmsTable && srcHasAlarmsMigrated);
    legacyBackupRows = isLegacyOnlyBackup ? await src.query('alarm_schedule') : null;
  } finally {
    await src.close();
  }
  return (
    algorithms: algorithms,
    hasSettings: hasSettings,
    hasUnifiedAlarms: hasUnifiedAlarms,
    legacyBackupRows: legacyBackupRows,
    skipLegacySchedule: skipLegacySchedule,
  );
}

/// Every table a backup restore (and the tolerant rebuild salvage)
/// merges, in order: independent tables first; all use INSERT OR
/// REPLACE so re-import is safe.
List<String> _ldbRestoreTables() => const [
  // Hand-entered rows first. Nothing regenerates these, so if a merge is
  // ever cut short (an OOM, a damaged source) they are the ones already
  // banked. They were also simply MISSING here until now — nutrition,
  // medication, strength sets, symptoms and routes did not survive a
  // backup/restore round trip at all, the same omission `wipeAll` documents.
  'alarm_schedule',
  'alarms',
  'journal',
  'journal_metric',
  'journal_field_def',
  'lab_result',
  'lab_marker_def',
  'strength_set',
  'exercise_def',
  'food_entry',
  'food_def',
  'med_def',
  'med_dose',
  'cycle_log',
  'cycle_symptom',
  'breathing_session',
  // Vendor-computed, typed-in and imported scalars. In the hand-entered
  // block because a third of it IS hand-entered and nothing regenerates
  // any of it — a `reports` band trims its own history, and the app whose
  // export the imported rows came from may be uninstalled by now.
  'observation',
  'workout_route',
  'workout_split',
  // The user's sleep corrections. These are the ONLY copy of them — the
  // detector's output is deliberately not baked in, so a restore that
  // skipped these would silently reinstate every nap the user had deleted
  // and lose every one they logged.
  'sleep_override',
  'sleep_nap',
  // A ring's own hypnogram. Nothing here can re-derive it.
  'vendor_sleep_epoch',
  'workout_suggestions',
  // Keep the decision merge after both kinds of accepted activity.
  'sessions',
  'session_sensor',
  // The recorded round boundaries and their plans cannot be rebuilt.
  'hyrox_session',
  'hyrox_segment',
  'triathlon_session',
  'triathlon_segment',
  'activity_suggestions',
  'activity_review_meta',
  'activity_review_days',
  'samples',
  'events',
  'decoded_onehz',
  'decoded_rr',
  // The only copy of what a paired sensor measured during a session — the
  // band cannot re-deliver it, so a restore that skipped it loses it.
  'external_hr',
  // Re-readable from the health store, but only for as long as that app is
  // installed and that permission is granted — cheaper to carry.
  'imported_measurement',
  // Same reasoning, and more so: a route is thousands of points that the
  // source app may have deleted since. `workout_route` is already in this
  // list above and carries the imported routes too.
  'imported_workout',
  // The archive of frames we could not decode (kept, except the thinning
  // in [thinRawArchiveBefore]). exportCopy() is a whole-database
  // VACUUM INTO, so these rows DO leave the device —
  // leaving the table out here meant a backup/restore round trip silently
  // dropped them, in the one table whose entire purpose is that a frame is
  // never lost. Keyed by `hex`, so two same-counter frames from different
  // boots both survive the merge.
  'raw_archive',
  'band_events',
  'band_battery',
  // Store the bundle last. If interrupted, a retry can still fill its series
  // before the restored final row freezes that day.
  'metric_series',
  'metric_series_version',
  'metric_method',
  'day_result',
  // Every day's step windows. Append-only with an AUTOINCREMENT id, so the
  // LocalDb._mergeFromDbFileBody drops the id and skips existing windows.
  'live_coverage',
  'notifications',
  'baselines',
  // Calibration observations cannot be rebuilt once raw is pruned.
  'step_calibration',
  'step_calibration_day',
  'live_step_calibration',
  'live_step_calibration_run',
  // The devices this phone knows about — so a SECONDARY device's identity
  // survives a backup/restore round trip rather than leaving its rows in
  // `decoded_onehz` pointing at a `device_id` nothing can name. The PRIMARY
  // row is skipped by LocalDb._mergeFromDbFileBody.
  'device',
  'device_coverage',
  'signal_priority',
  // WHOOP MG ECG: a user-initiated reading, its exact accepted packets
  // and the raw R16 records history recovered for it. None regenerates —
  // the band trimmed its copy on ACK. Parent before child so a restore
  // cut short never leaves packets without their reading.
  'ecg_reading',
  'ecg_reading_packet',
  'ecg_raw_packet',
  'sync_cursor',
  // The compressed copy of pruned decoded substrate. Merged, not
  // replaced: see [SubstrateArchive.restoreRows] — local wins, a restore
  // can only add seconds. Last: the biggest and slowest table, so a
  // restore cut short has already landed everything above it.
  'substrate_archive',
];

/// Restore tables whose rows the user edits in place, keyed the way the
/// app writes them, with the column that says when (null: none — the local
/// row wins). `journal_metric` and `strength_set` are keyed by their SET
/// (one day's fields, one session's sets), because the app rewrites each
/// as a whole and a row-by-row merge splices two versions together.
Map<String, (List<String>, String?)> _ldbRestoreEditedKeys() => const {
  // Keep configured weekdays; a restore fills only absent schedule slots.
  'alarm_schedule': (['weekday'], null),
  'alarms': (['id'], 'updated_at'),
  'journal': (['date'], 'updated_at'),
  'journal_metric': (['date'], 'updated_at'),
  // A habit/field DEFINITION the user edits in place (its label, and since
  // v66 its weekday schedule). No edit stamp: local wins, so restoring an
  // older backup — one taken before `weekdays` existed, or before the user
  // narrowed the schedule — keeps the live definition instead of a REPLACE
  // resetting `weekdays` to the column default (every day). A field the
  // backup has and this install has lost is still restored.
  'journal_field_def': (['key'], null),
  'lab_result': (['marker', 'taken_on'], 'updated_at'),
  'cycle_symptom': (['date'], 'updated_at'),
  'sleep_override': (['day_id'], 'created_at'),
  // A dose slot is re-marked in place (taken, skipped, cleared), so an older
  // backup would flip a dose logged since back to what it said then.
  'med_dose': (['med_key', 'date', 'slot_min'], 'updated_at'),
  // A retimed schedule moves its past doses to the new minute, so the
  // backup's old schedule would leave every dose logged since at a minute
  // no slot reads, and bring the old reminder back. No edit stamp: local wins.
  'med_def': (['key'], null),
  // A signal's ranks are replaced as a set. Keep the local order.
  'signal_priority': (['signal'], null),
  // Edited in place from the food log; `update` restamps `updated_at`.
  'food_entry': (['id'], 'updated_at'),
  // Refit from every admissible finalized day, so an older backup's profile
  // was fit from fewer days and would scale counter steps by a stale factor
  // until the next refit.
  'step_calibration': (['device_family', 'wearing'], 'updated_ts'),
  'cycle_log': (['date'], null),
  'sessions': (['id'], null),
  'strength_set': (['session_id'], null),
};

// A day has many versioned bundles but only one set of trend values. Before
// copying any rows, keep local trends if the backup lost on version
// or calculation time. Only keys and timestamps cross into Dart. SQLite
// may still follow payload overflow pages to reach computed_at.
Future<Set<String>> _ldbKeepLocalSeries(Database db, Database src, Map<int, int> mapping) async {
  final best = <String, (int, int)>{};
  for (final row in await src.query(
    'day_result',
    columns: ['day_id', 'algo_version', 'computed_at'],
  )) {
    final id = row['day_id'] as String;
    final value = row['algo_version'] as int;
    final version = mapping[value] ?? value;
    final time = row['computed_at'] as int;
    final old = best[id];
    if (old == null || version > old.$1 || (version == old.$1 && time > old.$2)) {
      best[id] = (version, time);
    }
  }
  if (best.isEmpty) return {};
  final keep = <String>{};
  // A failed derive has no trends to keep, even at a higher version.
  final rows = await db.query(
    'day_result',
    columns: ['day_id', 'algo_version', 'computed_at'],
    where: 'skipped = 0',
  );
  for (final row in rows) {
    final id = row['day_id'] as String;
    final incoming = best[id];
    if (incoming == null) continue;
    final version = row['algo_version'] as int;
    if ((version <= LocalDb._servedAlgoCeiling && version > incoming.$1) ||
        (version == incoming.$1 && (row['computed_at'] as int) > incoming.$2)) {
      keep.add(id);
    }
  }
  return keep;
}
