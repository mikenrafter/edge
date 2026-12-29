part of 'app_state.dart';

/// One owner per repository for user-timed workout writes. Confirmation
/// supplies its own transaction and retiming supplies the Health lock.
final class _ManualActivityCommands implements ManualActivityCommands {
  _ManualActivityCommands(this.data);

  final ManualSessionData data;

  @override
  Future<String> confirmWorkout({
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
    return id;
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
    required RetimeWorkout retime,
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
    // The rescore reads only the 1 Hz substrate, which is pruned after
    // `rawRetentionDays` and never existed for an imported session. With none
    // over the new window the replace-write would land every banked figure as
    // null — strain, calories, HR, zones, the frozen trace — and nothing could
    // rebuild them. Refuse before touching the Health store or the row.
    if (_hasBankedScore(existing)) {
      if ((await LocalDb.hrSamplesInRange(startTs, endTs - 1)).isEmpty) {
        throw const ManualWindowException(
          ManualWindowError.scoreNotRecomputable,
        );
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
        final rows = await LocalDb.hrSamplesInRange(oStart, oEnd - 1);
        final ts = [for (final e in rows) (e['rec_ts'] as num).toInt()];
        final c = ManualSessionData.cadencesOf(rows);
        final spans = c.any((v) => v > 1)
            ? sampleSpansSec(ts, capsSec: c, endSec: oEnd)
            : null;
        final covered = spans == null
            ? rows.length
            : spans.fold<int>(0, (a, b) => a + b);
        if (covered < banked) {
          throw const ManualWindowException(
            ManualWindowError.scoreNotRecomputable,
          );
        }
      }
    }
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
    Future<Map<String, dynamic>> write() => _writeManualSession(
      startTs: startTs,
      endTs: endTs,
      existing: existing,
      validateAgainstId: id,
    );
    final oldStart = (existing['start_ts'] as num?)?.toInt();
    final oldEnd = (existing['end_ts'] as num?)?.toInt();
    if (oldStart != null && oldEnd != null) {
      return retime(oldStart, oldEnd, write);
    }
    return write();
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
    final hrRows = await LocalDb.hrSamplesInRange(startTs, endTs - 1);
    final hrTs = [for (final e in hrRows) (e['rec_ts'] as num).toInt()];
    final hrBpm = [for (final e in hrRows) (e['hr'] as num).toInt()];

    final profile = Profile.fromMap(data.getProfileMap());
    // Prefer the measured nightly RHR; fall back to the user-supplied one.
    // Both are real inputs — absent both, strain stays null rather than
    // leaning on a 60 bpm stand-in.
    final restingHr =
        await data.recentRestingHr(startTs) ??
        profile.restingHrManual?.toDouble();

    // WHICH STRAP measured this window. An edit keeps the stamp the row already
    // carries; a hand-entered window has none of its own, so it is read off the
    // substrate it is scored from. Null — an unstamped window (every pre-v41
    // row, every import, every raw replay) — is a refusal, not gen4 by default.
    final deviceFamily =
        (existing?['device_family'] as String?) ??
        await data.windowDeviceFamily(startTs, endTs);
    final quiet = await data.quietLevelBefore(
      dayLabelOf(DateTime.fromMillisecondsSinceEpoch(startTs * 1000)),
      deviceFamily: deviceFamily,
    );

    final stats = computeManualSessionStats(
      hrTs: hrTs,
      hrBpm: hrBpm,
      hrCadenceSec: ManualSessionData.cadencesOf(hrRows),
      endSec: endTs,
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
    var wrote = true;
    if (confirm != null) {
      wrote = await confirm(row);
    } else {
      await LocalDb.putSession(row);
    }

    if (wrote) {
      // ponytail: row and stamp are two txns; a stop between them leaves
      // the stamp missing; the rescore no-change branch only adds missing stamps,
      // so a stale old-window wearable stamp can persist (over-mask only).
      await data.stampSessionSensor(
        row['id'] as String,
        hrRows,
        window: (startTs, endTs),
      );
    } else if (!await data.hasSensorStamp(row['id'] as String)) {
      await data.stampSessionSensor(
        row['id'] as String,
        hrRows,
        window: (startTs, endTs),
      );
    }
    if (wrote && confirm == null) {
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
      'hr_samples': stats.hrSampleCount,
    };
  }
}
