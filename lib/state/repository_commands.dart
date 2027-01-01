part of 'app_state.dart';

/// Owns the [ManualActivityCommands] writes and the settled workout windows for
/// one repository. The repository supplies confirmation transactions.
/// Callers of [logManualWorkout] and [setWorkoutWindow] export the saved row.
/// The other Health exports for these commands start here.
final class _ManualActivityCommands implements ManualActivityCommands {
  _ManualActivityCommands(this.data);

  final ManualSessionData data;

  @override
  Future<void> confirmWorkout({
    required int startTs,
    required int endTs,
    required String suggestionId,
    required String? workoutType,
    required String? sport,
    required ConfirmWorkout confirm,
  }) async {
    final id = 'suggestion:$suggestionId';
    await _writeManualSession(
      startTs: startTs,
      endTs: endTs,
      type: workoutType ?? sport ?? 'other',
      validateAgainstId: id,
      sessionId: id,
      confirm: confirm,
    );
    // The row is committed. Confirmation must not wait on a queued Health write.
    unawaited(HealthExporter.exportWorkoutId(id));
  }

  @override
  Future<void> confirmNap({
    required int startTs,
    required int endTs,
    required Future<void> Function() confirm,
  }) => HealthExporter.confirmNap(
    startTs: startTs,
    endTs: endTs,
    confirm: confirm,
  );

  @override
  Future<void> deleteWorkout(String id) async {
    // Tombstone first: a failed delete then only leaves a row the importer
    // already skips, while the other order's failure brings it back.
    if (id.startsWith(WhoopImporter.workoutIdPrefix)) {
      await WhoopImporter.rememberDeletedWorkout(
        id,
        startTs: ((await LocalDb.session(id))?['start_ts'] as num?)?.toInt(),
      );
    }
    await LocalDb.deleteSession(id);
  }

  @override
  Future<void> setWorkoutPrivate(String id, bool private) async {
    await LocalDb.setSessionPrivate(id, private);
    // The workout was already exported when it stopped, before this flag
    // landed. Re-export: a private row clears its window and writes nothing.
    unawaited(HealthExporter.exportWorkoutId(id));
  }

  @override
  Future<Map<String, dynamic>> endWorkout(String workoutId) async {
    // Coach calls can bypass AppState.stopWorkout. Only a live-to-done
    // transition needs an export. A repeated stop must leave the window alone.
    final ended = await LocalDb.endLiveSession(
      workoutId,
      DateTime.now().millisecondsSinceEpoch ~/ 1000,
    );
    if (ended > 0) {
      unawaited(HealthExporter.exportWorkoutId(workoutId));
    }
    return {'workout_id': workoutId, 'ended': ended > 0};
  }

  @override
  Future<Map<String, dynamic>> logManualWorkout({
    required int startTs,
    required int endTs,
    required String type,
    String source = 'manual',
  }) async {
    // A manual row's id is derived from its start second, so re-logging the
    // IDENTICAL window is an update of that row, not a collision with it. A
    // different end or type on the same start second is a different entry:
    // skipping it in the overlap check would let REPLACE overwrite it, so it
    // has to be refused like any other overlap.
    //
    // A retimed session keeps its id, so the row under that id may no longer
    // start at this second. It is not this entry at all: give the new one its
    // own id instead of REPLACEing (and inheriting the route of) the moved one.
    // An entry already logged that way lives under `$id:<ms>`, so a retry of
    // it is found there and stays an update.
    final id = manualSessionId(startTs);
    var prior = await LocalDb.session(id);
    final moved =
        prior != null && (prior['start_ts'] as num?)?.toInt() != startTs;
    if (moved) {
      prior = null;
      for (final r in await LocalDb.sessionsInRange(startTs, startTs)) {
        if ((r['id'] as String?)?.startsWith('$id:') ?? false) {
          prior = r;
          break;
        }
      }
    }
    final same =
        prior != null &&
        (prior['end_ts'] as num?)?.toInt() == endTs &&
        prior['type'] == type;
    if (same) await _assertRecomputable(prior, startTs, endTs);
    return _writeManualSession(
      startTs: startTs,
      endTs: endTs,
      type: type,
      existing: same ? prior : null,
      sessionId: moved ? '$id:${DateTime.now().millisecondsSinceEpoch}' : null,
      source: source,
      validateAgainstId: same
          ? prior['id'] as String
          : (prior == null && !moved ? id : null),
    );
  }

  @override
  Future<Map<String, dynamic>> setWorkoutWindow(
    String id, {
    required int startTs,
    required int endTs,
  }) async {
    final existing = await LocalDb.session(id);
    if (existing == null) {
      throw StateError('setWorkoutWindow: no session $id');
    }
    // A running session has no end to correct yet, and buildManualSessionRow
    // always writes status 'done' — retiming one here would silently end it.
    // The detail screen already passes onEditTimes:null for a live row, but
    // the window is re-validated at this seam precisely because the form is
    // not the only caller; the status deserves the same treatment.
    if (existing['status'] == 'live') {
      throw StateError('setWorkoutWindow: session $id is still live');
    }
    // Refuse before touching the Health store or the row.
    await _assertRecomputable(existing, startTs, endTs);
    // Same check the write seam runs, but BEFORE the Health delete below: a
    // refused retime must leave the old Health sample where it is.
    final invalid = validateManualWindow(
      startSec: startTs,
      endSec: endTs,
      nowSec: DateTime.now().millisecondsSinceEpoch ~/ 1000,
      existing: await data.savedSessionSpans(),
      editingId: id,
    );
    if (invalid != null) throw ManualWindowException(invalid);
    // Clear the OLD Health window before the retimed row overwrites it — the
    // caller's subsequent exportWorkoutId only deletes inside the NEW window,
    // so a narrowed/moved retime would otherwise leave the previous sample
    // stranded outside it. The delete and the row write share one lock hold,
    // so no export can read the old row in between and write it back.
    //
    // A retimed session keeps its id, so the OLD row is replaced rather than
    // orphaned — including its GPS route, which still belongs to it.
    Future<Map<String, dynamic>> write() async {
      final res = await _writeManualSession(
        startTs: startTs,
        endTs: endTs,
        existing: existing,
        validateAgainstId: id,
      );
      // The km splits were cut from the old window. The rescore, due now that
      // the trace is gone, writes them again.
      await LocalDb.putWorkoutSplits(id, const []);
      return res;
    }
    final oldStart = (existing['start_ts'] as num?)?.toInt();
    final oldEnd = (existing['end_ts'] as num?)?.toInt();
    if (oldStart != null && oldEnd != null) {
      return HealthExporter.retimeWorkout(oldStart, oldEnd, write);
    }
    return write();
  }

  /// The rescore reads only the 1 Hz substrate, which is pruned after
  /// `rawRetentionDays` and never existed for an imported session. With none
  /// over the new window the replace-write would land every banked figure as
  /// null — strain, calories, HR, zones, the frozen trace — and nothing could
  /// rebuild them.
  static Future<void> _assertRecomputable(
      Map<String, dynamic> existing, int startTs, int endTs) async {
    if (!_hasBankedScore(existing)) return;
    if ((await ManualSessionData.activeHr(existing, startTs, endTs)).isEmpty) {
      throw const ManualWindowException(
          ManualWindowError.scoreNotRecomputable);
    }
    // Same for a session the prune has cut into: only its tail is left, and
    // rescoring that would replace the full figures and frozen trace with
    // tail-only ones. Judge the OLD window against what the trace banked.
    final oStart = (existing['start_ts'] as num?)?.toInt();
    final oEnd = (existing['end_ts'] as num?)?.toInt();
    // Known gap: a banked score with no trace has nothing to compare, so a
    // prune-cut session like that is not caught here (rare; scored rows
    // nearly always carry a trace).
    final banked = ManualSessionData.bankedSeconds(existing);
    if (banked != null && oStart != null && oEnd != null && oEnd > oStart) {
      final rows = await ManualSessionData.activeHr(existing, oStart, oEnd);
      if (_coveredSeconds(rows, oEnd) < banked || ManualSessionData.headPruned(existing, rows)) {
        throw const ManualWindowException(
            ManualWindowError.scoreNotRecomputable);
      }
    }
  }

  /// The seconds HR rows stand for, clipped as the scorer clips them.
  static int _coveredSeconds(List<Map<String, dynamic>> rows, int endTs) {
    final c = ManualSessionData.cadencesOf(rows);
    if (!c.any((v) => v > 1)) return rows.length;
    return sampleSpansSec([for (final e in rows) (e['rec_ts'] as num).toInt()],
            capsSec: c, endSec: endTs)
        .fold<int>(0, (a, b) => a + b);
  }

  static bool _hasBankedScore(Map<String, dynamic> row) =>
      row['strain'] != null ||
      row['calories'] != null ||
      row['max_hr'] != null ||
      row['avg_hr'] != null ||
      row['trace_json'] != null;

  /// Shared writer for both user-timed paths: score the window from the 1 Hz
  /// substrate, persist, and retire any auto-detect suggestion it covers.
  ///
  /// Deliberately does NOT force a day re-derive. Sessions do not feed
  /// `day_result` — the derivation engine reads them only as `savedSpans`
  /// (auto-detect exclusion) and to back-fill `hrr_bpm`, while day strain and
  /// calories come from the whole-day substrate independently. So there is no
  /// analytics output to invalidate here and no `kAlgoVersion` bump to make;
  /// the next ordinary derive picks up the exclusion on its own.
  static bool _coversWindow(ManualSessionStats stats, int windowSec) =>
      windowSec > 0 && stats.coveredSec >= (windowSec * 0.9).floor();

  Future<Map<String, dynamic>> _writeManualSession({
    required int startTs,
    required int endTs,
    // Null: keep the type the edited row has when it is written.
    String? type,
    required String? validateAgainstId,
    Map<String, dynamic>? existing,
    String? sessionId,
    String source = 'manual',
    ConfirmWorkout? confirm,
  }) async {
    // Re-check at the write seam. The form validates live, but its snapshot of
    // saved spans can be stale by the time save is tapped (a background derive
    // can log an auto-detected session mid-edit), and the form is not the only
    // possible caller. Throwing beats silently writing an overlapping row.
    final invalid = validateManualWindow(
      startSec: startTs,
      endSec: endTs,
      nowSec: DateTime.now().millisecondsSinceEpoch ~/ 1000,
      existing: await data.savedSessionSpans(),
      editingId: validateAgainstId,
    );
    if (invalid != null) throw ManualWindowException(invalid);

    // windows are half-open [start, end): a sample stamped at end is not ours
    final hrRows = await ManualSessionData.activeHr(existing, startTs, endTs);
    final activeSec =
        endTs - startTs - ManualSessionData.pausedSec(existing, startTs, endTs);
    final hrTs = [for (final e in hrRows) (e['rec_ts'] as num).toInt()];
    final hrBpm = [for (final e in hrRows) (e['hr'] as num).toInt()];

    final profile = Profile.fromMap(data.getProfileMap());
    // Prefer the measured nightly RHR; fall back to the user-supplied one.
    // Both are real inputs — absent both, strain stays null rather than
    // leaning on a 60 bpm stand-in.
    final restingHr =
        await _recentRestingHr(startTs) ?? profile.restingHrManual?.toDouble();

    // WHICH STRAP measured this window. An edit keeps the stamp the row already
    // carries; a hand-entered window has none of its own, so it is read off the
    // substrate it is scored from. Null — an unstamped window (every pre-v41
    // row, every import, every raw replay) — is a refusal, not gen4 by default.
    final deviceFamily =
        (existing?['device_family'] as String?) ??
        await data.windowDeviceFamily(startTs, endTs);
    final quiet = await personalQuietLevelBefore(
      dayLabelOf(DateTime.fromMillisecondsSinceEpoch(startTs * 1000)),
      deviceFamily: deviceFamily,
    );

    final stats = computeManualSessionStats(
      hrTs: hrTs,
      hrBpm: hrBpm,
      hrCadenceSec: ManualSessionData.cadencesOf(hrRows),
      endSec: endTs,
      pauses: pauseSpansOf(existing?['pauses_json']),
      profile: profile,
      hrMax: data.profileMaxHr(deviceFamily)?.toDouble(),
      restingHr: restingHr,
      // TS-04 — the persisted `zone_min` is binned with the SAME set the detail
      // screen's `zone_bands` recomputes. `hrMax` above stays the strain and
      // calorie anchor; the two are named separately because they can now be
      // different ceilings.
      zoneSet: await data.zoneSetFor(deviceFamily),
      // The quiet level of the session's OWN local day (its start), so the
      // bout is priced on the baseline that day's strain was.
      quietHrr: quiet.value?.hrr,
      quietSettled: quiet.value?.settled ?? true,
    );

    // `existing` was read before every await above (a retime also deletes the
    // old Health window first). `putSession` REPLACEs the whole row, so a type
    // fix, private flag or rating written meanwhile would be reverted: build
    // from the row as it is now.
    final existingId = existing?['id'] as String?;
    if (existingId != null) {
      existing = await LocalDb.session(existingId) ?? existing;
    }
    final row = buildManualSessionRow(
      startSec: startTs,
      endSec: endTs,
      type: type ?? (existing?['type'] as String?) ?? 'other',
      stats: stats,
      createdAtMs: DateTime.now().millisecondsSinceEpoch,
      existing: existing,
      sessionId: sessionId,
      source: source,
    );
    // Banked on the row so the on-read re-score, the zone bands and the frozen
    // trace all band on the SAME ceiling this write did — `putSession` is
    // INSERT-OR-REPLACE, so omitting it would blank an edit's existing stamp.
    row['device_family'] = deviceFamily;
    // A scored import that covers too little is removed again by the caller,
    // so it retires nothing.
    final kept = source != kScoredImportSessionSource ||
        (!stats.isUnscored && _coversWindow(stats, activeSec));
    var wrote = true;
    if (confirm != null) {
      wrote = await confirm(row);
    } else {
      await LocalDb.putSession(row, retireSuggestions: kept);
    }

    if (wrote) {
      // ponytail: row and stamp are two txns; a stop between them leaves
      // the stamp missing; the rescore no-change branch only adds missing stamps,
      // so a stale old-window wearable stamp can persist (over-mask only).
      await _stampSessionSensor(
        row['id'] as String,
        hrRows,
        window: (startTs, endTs),
      );
    } else if (!await data.hasSensorStamp(row['id'] as String)) {
      await _stampSessionSensor(
        row['id'] as String,
        hrRows,
        window: (startTs, endTs),
      );
    }
    if (wrote && confirm == null && kept) {
      // Retire the fragment(s) this window supersedes, so the athlete isn't
      // asked "did you work out?" about the session they just logged.
      try {
        final sug = await LocalDb.activeWorkoutSuggestions();
        for (final id in supersededSuggestionIds(
          sug,
          startSec: startTs,
          endSec: endTs,
        )) {
          await LocalDb.dismissWorkoutSuggestion(id);
        }
      } catch (_) {
        /* suggestion cleanup is best-effort — the session is already saved */
      }
    }

    return {
      'workout_id': row['id'],
      'unscored': stats.isUnscored,
      'covers_window': _coversWindow(stats, activeSec),
      'hr_samples': stats.hrSampleCount,
    };
  }

  /// Recover minutes the foreground tally missed during a workout (#206).
  /// [reconcileSessionScore] keeps stronger partial totals until coverage
  /// reaches 90%. A full pass can lower a total when its anchors changed.
  ///
  /// Detail reuses the HR rows only while the session window still matches.
  /// `zoneMinutesRebinned` is false whenever this pass kept the live split,
  /// even if it wrote nothing. That split's ceiling may differ from the current
  /// zone bands. It is true if no reconcile ran, because the frozen trace then
  /// supplies bands banked alongside the same minutes.
  @override
  Future<SessionRescore> rescoreSessionFromSubstrate(
    Map<String, dynamic> row,
  ) async {
    final id = row['id'];
    final startTs = (row['start_ts'] as num?)?.toInt();
    final endTs = (row['end_ts'] as num?)?.toInt();
    // A live row is still accumulating; scoring it here would race the tally.
    if (id is! String ||
        startTs == null ||
        endTs == null ||
        endTs <= startTs ||
        (row['status']?.toString() ?? '') != 'done') {
      return (row: row, hrRows: null, zoneMinutesRebinned: true);
    }
    try {
      // Before any estimate is read or banked here, so the one-time clear of
      // pre-guard estimates can never wipe one banked after it.
      await LocalDb.clearPreGuardVo2maxEstimates();
      // Scored by a workout sensor whose flag is now off: what the window
      // holds without it (the band's partial minutes) must not overwrite its
      // stored score, which flag on serves again (rule R6).
      // ponytail: same for a wearable stamp once that wearable is off: the
      // session stays blank even if a band offload later fills its window;
      // rescore it from band rows if that matters.
      if ((await LocalDb.sessionSensorsOf(
        id,
      )).any((s) => !LocalDb.sessionStampSourcesOn.contains(s))) {
        return (row: row, hrRows: null, zoneMinutesRebinned: true);
      }
      // Returned to the caller: `getWorkout` enriches from the SAME 1 Hz window
      // straight after this, and a two-hour session is ~7200 rows to scan twice.
      // Outside its pauses, as the live tally counted it.
      final hrRows = await ManualSessionData.activeHr(row, startTs, endTs);
      final pausedSec = ManualSessionData.pausedSec(row, startTs, endTs);
      // Thinner than the banked trace = the prune cut into the window and only
      // its tail is left; scoring that would overwrite the full-window max and
      // avg HR with the tail's, with no rows left to restore them from.
      final banked = ManualSessionData.bankedSeconds(row);
      if (hrRows.isEmpty) {
        return (row: row, hrRows: hrRows, zoneMinutesRebinned: true);
      }
      if ((banked != null && _coveredSeconds(hrRows, endTs) < banked) ||
          ManualSessionData.headPruned(row, hrRows)) {
        // Null rows: the sweep must not record a refusal as settled.
        return (row: row, hrRows: null, zoneMinutesRebinned: true);
      }
      final profile = Profile.fromMap(data.getProfileMap());
      final hrBpm = [for (final e in hrRows) (e['hr'] as num).toInt()];
      // Hoisted (not just passed inline) so the submax VO2max estimate below
      // can reuse the SAME hrMax/restingHr this session's own zones/TRIMP
      // were scored against, instead of resolving its own answer that could
      // silently disagree with the strain the rest of this pass just wrote.
      final hrMaxForSession = data
          .profileMaxHr(row['device_family'] as String?)
          ?.toDouble();
      final restingHrForSession =
          await _recentRestingHr(startTs) ??
          profile.restingHrManual?.toDouble();
      // Same rule as the save path: the session's own local day's level.
      final quiet = await personalQuietLevelBefore(
        dayLabelOf(DateTime.fromMillisecondsSinceEpoch(startTs * 1000)),
        deviceFamily: row['device_family'] as String?,
      );
      final stats = computeManualSessionStats(
        hrTs: [for (final e in hrRows) (e['rec_ts'] as num).toInt()],
        hrBpm: hrBpm,
        hrCadenceSec: ManualSessionData.cadencesOf(hrRows),
        endSec: endTs,
        pauses: pauseSpansOf(row['pauses_json']),
        profile: profile,
        hrMax: hrMaxForSession,
        restingHr: restingHrForSession,
        zoneSet: await data.zoneSetFor(row['device_family'] as String?),
        quietHrr: quiet.value?.hrr,
        quietSettled: quiet.value?.settled ?? true,
      );
      // The peak is smoothed inside `computeManualSessionStats` now — one
      // definition for the manual save, this re-score and the workout list
      // (#127), instead of the raw peak being re-smoothed here and banked raw
      // everywhere else. Nothing to re-wrap.

      // "Complete" = the whole window was handed over: the seconds the samples
      // stand for (one each at 1 Hz, a minute each for a wearable's minute
      // HR) against the window; 90% absorbs the usual handful of drops.
      final windowSec = endTs - startTs - pausedSec;
      final complete = _coversWindow(stats, windowSec);

      final merged = reconcileSessionScore(
        substrateIsComplete: complete,
        liveStrain: (row['strain'] as num?)?.toDouble(),
        liveCalories: (row['calories'] as num?)?.toDouble(),
        liveMaxHr: (row['max_hr'] as num?)?.toInt(),
        liveZoneMinutes: [
          for (final v in data.decodeList(row['zone_min_json']))
            if (v is num) v.toDouble(),
        ],
        substrate: stats,
      );
      // `avg_hr` is new, so every session scored before it existed has a NULL
      // column and a live substrate that can still fill it. Bailing purely on
      // "the scores did not change" would leave those rows permanently blank
      // once their raw ages out — the exact loss the column was added to stop.
      final needsAvgBackfill =
          stats.avgHr != null && (row['avg_hr'] as num?) == null;
      // Same argument for the frozen trace, and this path is the right one to
      // write it from: it already re-read the exact window and already knows
      // when coverage IMPROVED. Rewrite only when this pass saw MORE seconds
      // than the stored trace was built from — a later pass with a thinner
      // window (a partial re-drain) must never overwrite a fuller trace.
      // In SECONDS covered, not samples: 60 minute-HR samples are an hour,
      // 600 dense ones ten minutes. A trace stored before `trace_seconds`
      // existed was 1 Hz, so its sample count is its seconds.
      Object? storedTrace;
      try {
        final j = row['trace_json'];
        storedTrace = j is String && j.isNotEmpty ? jsonDecode(j) : null;
      } catch (_) {}
      final storedSec =
          (storedTrace is Map
              ? (storedTrace['trace_seconds'] as num?)?.toInt()
              : null) ??
          (row['trace_samples'] as num?)?.toInt();
      // `identical`, not `==`: `reconcileSessionScore` returns one of the two
      // vectors it was handed, so identity IS the answer to which side won —
      // the same test its own `changed` flag is built on.
      final rebinned = identical(merged.zoneMinutes, stats.zoneMinutes);
      // As full as the stored one also counts when the zone minutes are being
      // replaced: the trace carries the edges they were cut at.
      final needsTrace = storedSec == null ||
          stats.coveredSec > storedSec ||
          (stats.coveredSec == storedSec && merged.changed && rebinned);
      // A missing VO2max estimate is backfilled on its own account: enough
      // heart rate can remain for a qualifying km while every score is
      // unchanged, and the estimate would otherwise never be banked (or
      // re-banked after the one-time clear).
      final needsVo2 =
          (row['vo2max_estimate'] as num?) == null &&
          !data.carriedLoad(row) &&
          hrMaxForSession != null &&
          restingHrForSession != null &&
          await LocalDb.sessionHasRoute(id);
      if (!merged.changed && !needsAvgBackfill && !needsTrace) {
        // Nothing to write, but still stamp (backfills sessions scored before
        // the stamp existed). Add-only: the stored scores were kept, so an
        // existing wearable stamp must not be dropped because this window now
        // also holds band rows. Window-guarded inside the write.
        await _stampSessionSensor(
          id,
          hrRows,
          window: (startTs, endTs),
          dropWearable: false,
        );
        // The estimate alone, never the scores: a partial window must not
        // overwrite a stored full-session average.
        double? onlyVo2;
        if (needsVo2) {
          onlyVo2 = await data.submaxVo2maxFromSplits(
            id,
            hrRows: hrRows,
            hrMaxBpm: hrMaxForSession,
            restingHrBpm: restingHrForSession,
          );
          if (onlyVo2 != null) {
            // The row may have been retimed or retyped while the splits ran.
            final now = await LocalDb.session(id);
            if (now != null &&
                (now['start_ts'] as num?)?.toInt() == startTs &&
                (now['end_ts'] as num?)?.toInt() == endTs &&
                !data.carriedLoad(now)) {
              await LocalDb.setSessionVo2max(
                id,
                onlyVo2,
                ifWindow: (startTs, endTs),
              );
            } else {
              onlyVo2 = null;
            }
          }
        }
        return (
          row: onlyVo2 == null ? row : {...row, 'vo2max_estimate': onlyVo2},
          hrRows: hrRows,
          zoneMinutesRebinned: rebinned,
        );
      }

      String? traceJson;
      if (needsTrace) {
        traceJson = await data.sessionTraceJson(
          hrRows,
          hrBpm,
          startTs,
          endTs,
          row['device_family'] as String?,
          pausedSec: pausedSec,
        );
      }

      // `putSession` is INSERT-OR-REPLACE on the whole row, and everything
      // above this point awaited (the substrate reads, the trace's anchors and
      // recovery read), so this re-read sits right before the write. A retime
      // or a `stopWorkout` finalize landing in that window would be silently
      // reverted — old start/end/status written back over the new ones. Re-read
      // and bail if the row moved under us; the next sweep (or the next open)
      // scores the new window.
      final current = await LocalDb.session(id);
      if (current == null ||
          (current['start_ts'] as num?)?.toInt() != startTs ||
          (current['end_ts'] as num?)?.toInt() != endTs ||
          current['status']?.toString() != row['status']?.toString()) {
        // The row moved under us. Return the fresh row but NOT the rows we
        // read — they describe the old window, and `getWorkout` would enrich
        // the new one with them (a negative time-to-peak, zones over the wrong
        // span). The next pass scores the new window.
        return (row: current ?? row, hrRows: null, zoneMinutesRebinned: true);
      }

      final zoneJson = jsonEncode(
        merged.zoneMinutes.any((v) => v > 0)
            ? merged.zoneMinutes
            : const <num>[],
      );
      // Score columns ONLY, via a targeted UPDATE. `putSession` is
      // INSERT-OR-REPLACE over the whole row, so it also rewrites columns this
      // code never looked at — `hrr_bpm` (backfilled by the derive) and `type`
      // (the user's own correction) are both written by narrow UPDATEs that
      // the re-read above cannot detect.
      final written = await LocalDb.setSessionScores(
        id,
        strain: merged.strain,
        calories: merged.calories,
        maxHr: merged.maxHr,
        zoneMinJson: zoneJson,
        avgHr: stats.avgHr,
        traceJson: traceJson,
        traceSamples: needsTrace ? stats.hrSampleCount : null,
        ifWindow: (startTs, endTs),
        // Only a complete substrate that supplied every scalar replaced every
        // stored value; on partial coverage, or where `sub ?? live` kept a
        // stored non-null one (null strain, calories or max hr), wearable-derived
        // numbers can survive, so the wearable stamp has to stay with them.
        stamp: (
          sources: _sessionSensorsOf(hrRows),
          dropWearable:
              complete &&
              (stats.strain != null || row['strain'] == null) &&
              (stats.calories != null || row['calories'] == null) &&
              (stats.maxHr != null || row['max_hr'] == null) &&
              // the other masked columns: stored zones, trace, vo2max and hrr
              // survive this write unless replaced above, so keep the stamp.
              // ponytail: a stored hrr or trace (nearly every finished session)
              // keeps the stamp, so flag off over-masks a band-rescored window;
              // tighten by clearing those columns on a complete rescore.
              (rebinned ||
                  !data
                      .decodeList(row['zone_min_json'])
                      .any((v) => v is num && v > 0)) &&
              (traceJson != null || current['trace_json'] == null) &&
              current['vo2max_estimate'] == null &&
              current['hrr_bpm'] == null,
        ),
      );
      // A retime slipped in after the re-read: it already wrote its own scores
      // for the new window, and these splits belong to the old one.
      if (written == 0) {
        return (
          row: await LocalDb.session(id) ?? current,
          hrRows: null,
          zoneMinutesRebinned: true,
        );
      }
      // CV-01 / TS-07 — freeze the per-km splits on the SAME improvement pass
      // as the trace, and for the same reason: `avg_hr` per split is a join
      // against `decoded_onehz`, which is gone at `rawRetentionDays`, so a
      // split not written inside that window can never be written at all.
      // Forward-only.
      if (needsTrace) await data.persistKmSplits(id, hrRows);
      // VO2max — backfill-only, like `avg_hr`: computed once from a completed
      // km split (a real known distance held over a real known duration) and
      // never recomputed once banked, because the raw substrate it needs ages
      // out in days while the split it was computed from does not change.
      //
      // Not for a session that carried weight. The estimate reads the speed
      // as unloaded, and a pack raises the heart rate at any speed, so a ruck
      // would bank a lower VO2max than the same person has. None is banked.
      // The row's own weight counts too, so a ruck retyped to another activity
      // stays out. Asked of the re-read row: a type or weight corrected while
      // the scoring above ran is the one that counts.
      double? vo2max;
      if ((current['vo2max_estimate'] as num?) == null &&
          !data.carriedLoad(current) &&
          hrMaxForSession != null &&
          restingHrForSession != null) {
        vo2max = await data.submaxVo2maxFromSplits(
          id,
          hrRows: hrRows,
          hrMaxBpm: hrMaxForSession,
          restingHrBpm: restingHrForSession,
        );
        if (vo2max != null) {
          await LocalDb.setSessionVo2max(
            id,
            vo2max,
            ifWindow: (startTs, endTs),
          );
        }
      }
      final updated = {
        ...current,
        'strain': merged.strain,
        'calories': merged.calories,
        'max_hr': merged.maxHr,
        'zone_min_json': zoneJson,
        if (stats.avgHr != null) 'avg_hr': stats.avgHr,
        'trace_json': ?traceJson,
        if (traceJson != null) 'trace_samples': stats.hrSampleCount,
        'vo2max_estimate': ?vo2max,
      };
      return (row: updated, hrRows: hrRows, zoneMinutesRebinned: rebinned);
    } catch (_) {
      // best-effort: the stored row renders
      return (row: row, hrRows: null, zoneMinutesRebinned: true);
    }
  }

  /// Stamps session [id] with the workout sensors whose rows [hrRows] (a
  /// [LocalDb.hrSamplesInRange] read) scored it, if one did: rule R6 serves
  /// its score empty once that sensor's flag is off. A window that is now
  /// band-owned drops the wearable stamp; sensor stamps are kept.
  Future<void> _stampSessionSensor(
    String id,
    List<Map<String, dynamic>> hrRows, {
    required (int, int) window,
    bool dropWearable = true,
  }) => LocalDb.setSessionSensor(
    id,
    _sessionSensorsOf(hrRows),
    ifWindow: window,
    dropWearable: dropWearable,
  );

  List<String> _sessionSensorsOf(List<Map<String, dynamic>> hrRows) {
    // Every on-source whose rows scored the window: the sensor's span is
    // filled by the wearable outside it, so both are stamped. The wearable is
    // stamped only when no band row shares the window; the read already
    // dropped its rows then (`sessionWindowRows`), so seeing them means none.
    final seen = {for (final r in hrRows) r['source']};
    return [
      ...LocalDb.sessionSensorSources.where(seen.contains),
      if (LocalDb.sessionWearableSource != null &&
          seen.contains(LocalDb.sessionWearableSource))
        LocalDb.sessionWearableSource!,
    ];
  }

  /// Sessions this repository has already scored as FINISHED, keyed by id and the
  /// window they had at the time (`id@endTs`).
  ///
  /// The skip cannot key on the window alone: a session that was still `live`
  /// during an earlier sweep is skipped by [rescoreSessionFromSubstrate] (its
  /// tally is still accumulating), and once the frontier moved past its end a
  /// window-only rule would skip it forever after it finished — leaving the
  /// list showing the stale live-tally strain until someone opened it. Keying
  /// on the window too means a retimed session is rescored rather than assumed
  /// settled.
  final Set<String> _rescoredSessions = <String>{};

  /// Re-score recent finished sessions against the substrate now in the DB.
  /// Called after a drain lands, so a workout whose window arrived late is
  /// corrected on the LIST too, not only when its detail screen is opened.
  /// Returns how many rows changed.
  ///
  /// Runs on the DB-owning (main) isolate by necessity — the sqflite handle is
  /// not portable to another isolate — so it is bounded rather than offloaded:
  /// the window is the raw-retention horizon (older windows are pruned and can
  /// never improve) and anything already covered by a previous pass is skipped
  /// outright, which leaves an ordinary drain doing no substrate reads at all.
  @override
  Future<int> rescoreRecentSessions({required int sinceDays}) async {
    await data.clearPreGuardOnce();
    final now = DateTime.now();
    final nowSec = now.millisecondsSinceEpoch ~/ 1000;
    var changed = 0;
    try {
      // Local-midnight bound, not `now - n * 86400`: a DST day is 23 or 25
      // hours, so a flat day-length silently moves the window by an hour.
      final fromTs =
          localDayStartSec(
            dayLabelOf(DateTime(now.year, now.month, now.day - sinceDays)),
          ) ??
          (nowSec - sinceDays * 86400);
      final rows = await LocalDb.sessionsInRange(fromTs, nowSec);
      // Where the durable record frontier stands NOW. A finished session whose
      // window sits behind it has all the substrate it is ever going to get.
      // Falls back to the newest decoded row so an import-only install (no
      // band, so no `rec_ts_hw` cursor) still gets the skip rather than
      // re-scanning every session's window on every pass.
      final frontier =
          await LocalDb.getRecordFrontier() ??
          await LocalDb.lastDecodedRecTs() ??
          0;
      final seen = <String>{};
      for (final r in rows) {
        final id = r['id']?.toString();
        final endTs = (r['end_ts'] as num?)?.toInt();
        final key = (id == null || endTs == null) ? null : '$id@$endTs';
        if (key != null) seen.add(key);
        // Settled: finished, fully covered, and already scored in that state.
        if (key != null &&
            endTs! <= frontier &&
            _rescoredSessions.contains(key)) {
          continue;
        }
        final after = await rescoreSessionFromSubstrate(r);
        // Count only what THIS pass wrote (the bail path returns a re-read row
        // whose values may differ for reasons we had nothing to do with), and
        // count ALL the scored columns — a pass that fixes calories or the zone
        // split without moving strain still changed what the list shows.
        const scored = ['strain', 'calories', 'max_hr', 'zone_min_json'];
        if (after.hrRows != null &&
            scored.any((k) => '${after.row[k]}' != '${r[k]}')) {
          changed++;
        }
        // Record it only once it is genuinely finished AND actually scored: a
        // live row is skipped by the helper and must be revisited after it
        // ends, and a row whose read threw (null rows) would otherwise be
        // written off for the rest of the process on a transient DB error.
        // The insertion condition MUST match the skip condition, `endTs <=
        // frontier` included. Without it, a workout scored while the band had
        // only handed over part of its window got stamped as settled, and the
        // next drain — the one carrying the REST of that window — skipped it.
        // The partial score then stood on the list until someone opened the
        // detail screen, which is exactly the case the sweep exists for.
        // Only a window the BAND fully scored is settled: the frontier is
        // the band's, so an empty read (nothing arrived yet) or one carrying
        // a sensor's or a wearable's rows (they arrive on their own syncs,
        // behind no frontier) is read again next sweep.
        final rows = after.hrRows;
        if (key != null &&
            endTs! <= frontier &&
            rows != null &&
            rows.isNotEmpty &&
            rows.every((e) => e['source'] == null) &&
            (r['status']?.toString() ?? '') == 'done') {
          _rescoredSessions.add(key);
        }
      }
      // Drop anything that aged out of the window so the set can't grow
      // without bound across a long-lived process.
      _rescoredSessions.retainWhere(seen.contains);
    } catch (_) {
      /* best-effort */
    }
    return changed;
  }

  /// Resting HR to price a session starting at [startTs]: the steady median of
  /// the nights before its own day, the same ruler the day's strain and quiet
  /// level use (`ana.steadyRestingHr`, #471). With fewer than three prior
  /// nights it falls back to the newest night in the last week, or null.
  Future<double?> _recentRestingHr(int startTs) async {
    try {
      // 'rhr' is the `metric_series` key the derivation engine writes nightly
      // resting HR under (see _BaselineHistoryCache.keys).
      // Newest night up to the session's own day, within a week of it, so a
      // backdated session never leans on a night that landed after it.
      final day = DateTime.fromMillisecondsSinceEpoch(startTs * 1000);
      final recent = await LocalDb.trailingSeriesValues(
        'rhr',
        1,
        before: dayLabelOf(DateTime(day.year, day.month, day.day + 1)),
        since: dayLabelOf(DateTime(day.year, day.month, day.day - 7)),
      );
      final prior = await LocalDb.trailingSeriesValues(
        'rhr',
        28,
        before: dayLabelOf(day),
      );
      return ana.steadyRestingHr(recent.isEmpty ? null : recent.last, prior);
    } catch (_) {
      return null;
    }
  }
}
