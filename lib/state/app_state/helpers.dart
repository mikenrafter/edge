part of '../app_state.dart';

// AppState owns the phone-steps and live-step-calibration fields; this part
// holds their private helpers and the library's small adapter/exception types.
extension _AppHelpers on AppState {
  /// Queue derivation for the days a phone read stored. Today is covered by the
  /// light pass; a day BEFORE today that changed needs a heavy one, because the
  /// light pass only targets today or the latest pending day.
  void _queuePhoneDerive(_PhoneReadProgress progress) {
    if (progress.days == 0 ||
        !phoneStepsEnabled ||
        _disposed ||
        ResetGate.active) {
      return;
    }
    _deriveScheduler.markStoredData();
    if (progress.pastDayChanged) _deriveScheduler.requestHeavy();
    notifyListeners();
  }

  Future<int> _readPhoneSteps(
      int days, int token, _PhoneReadProgress progress) async {
    bool stale() =>
        token != _phoneStepsToken ||
        !phoneStepsEnabled ||
        _disposed ||
        ResetGate.active;
    try {
      final r = await _phonePedometer.syncRecent(
        days: days,
        onDayBanked: (day, changed) {
          // A rewrite that left the total alone needs no derive: a resume
          // with nothing moved used to queue a full light pass.
          if (!changed) return;
          progress.days++;
          if (day != todayLabel()) progress.pastDayChanged = true;
          // A day committing after its read was retired is still real.
          if (progress.retired) _queuePhoneDerive(progress);
        },
      );
      if (stale()) {
        // Rows already committed are real even if a newer read took over.
        if (progress.days > 0) _queuePhoneDerive(progress);
        return 0;
      }
      phoneStepsLastSyncedDays = r.daysRead;
      phoneStepsLastTotal = r.totalSteps;
      await _refreshPhoneStepsToday();
      if (stale()) return 0;
      if (progress.days > 0) {
        // Use the normal durable queue: capture, workout and background holds
        // still apply, and a read finishing during derive gets a later pass.
        _queuePhoneDerive(progress);
      }
      notifyListeners();
      return r.daysRead;
    } catch (e) {
      debugPrintSynchronously('[phone_steps] sync: $e');
      return 0;
    }
  }

  Future<List<StepCalibrationRun>> _liveStepCalibrationRuns() async {
    while (true) {
      final cached = _liveStepCalibration;
      if (cached != null) return cached;
      final generation = _liveStepCalibrationGeneration;
      final rows = await (debugReadLiveStepCalibration?.call() ??
          LocalDb.liveStepCalibrationRuns());
      // Invalidated while the read was in flight: these rows may predate the
      // save that invalidated them, so read again rather than hand the caller
      // the previous calibration.
      if (generation != _liveStepCalibrationGeneration) continue;
      return _liveStepCalibration = rows;
    }
  }
}

/// An SET_ALARM write that is on its way to the band (see
/// `AppState._pendingArm`). [confirmedEarly] is set when the band's ALARM_SET
/// (event 56) arrives before the write's reply does.
class _PendingArm {
  _PendingArm(this.epoch, this.generation, this.remoteId);
  final int epoch;
  final int generation;
  final String? remoteId;
  bool confirmedEarly = false;
  bool echoed = false;
}

/// The [AlarmBandWriter] the schedule arm uses, so every SET_ALARM goes through
/// `AppState._writeAlarm` and is registered before it is sent.
class _TrackedAlarmWriter implements AlarmBandWriter, AlarmEchoWriter {
  _TrackedAlarmWriter({required this.set, required this.disable, required this.arm});
  final Future<({DateTime? armed, bool echoed})> Function(DateTime) arm;
  @override
  Future<({DateTime? armed, bool echoed})> armAlarm(DateTime when) => arm(when);
  final Future<DateTime?> Function(DateTime when) set;
  final Future<bool> Function() disable;

  @override
  Future<DateTime?> setAlarm(DateTime when) => set(when);

  @override
  Future<bool> disableAlarm() => disable();
}

/// A kept nap that extended a main sleep re-derives that night like a sleep edit.
class _ActivitiesRefresh implements ActivitiesChangedListener {
  _ActivitiesRefresh(this.app);
  final AppState app;
  @override
  Future<void> activitiesChanged() async {
    unawaited(app.sleepEditRunner.start(restart:true).catchError((Object e)=>app._log('[sleep edit] $e')));
    await app.refreshActivityReviews();
  }
}

class _NapExtendsSleep implements MainSleepExtendedListener {
  _NapExtendsSleep(this.app);
  final AppState app;
  @override
  Future<void> mainSleepExtended(String day) async {
    await app.recalculateSleep(day);
  }
}

/// What "Re-analyze data" did: days derived, days the pass could not derive,
/// and the error when the pass itself failed.
typedef ReanalyzeOutcome = ({int days, int failedDays, String? error});

/// A sleep correction no re-derive can apply, so nothing was written: the
/// day's substrate has been pruned, or ([eveningPruned]) the day is the oldest
/// one kept and the night asked for starts before the midnight prune cut.
class SleepCorrectionUnavailable implements Exception {
  SleepCorrectionUnavailable(this.day, {this.eveningPruned = false});
  final String day;
  final bool eveningPruned;
  @override
  String toString() => eveningPruned
      ? 'the evening before $day is no longer recorded'
      : 'no recordings left to re-analyse $day';
}

/// What one phone step read has stored so far, shared with the timeout that
/// may retire it.
class _PhoneReadProgress {
  int days = 0;
  bool pastDayChanged = false;
  bool retired = false;
}

/// The band picked to replace the paired one IS the paired one. Nothing was
/// touched. Said out loud because returning quietly made the pairing screen
/// report "Paired" for a replacement that never happened.
class SameBandSelectedException implements Exception {
  const SameBandSelectedException();
  @override
  String toString() =>
      'That band is already paired. Choose a different band to replace it.';
}

final class _ReminderScheduleWork implements AsyncWork<void> {
  const _ReminderScheduleWork(this.owner);
  final AppState owner;
  @override
  Future<void> run() => owner._scheduleRemindersOnce();
}

class _AdoptSessionWeighing implements Call0<Future<void>> {
  const _AdoptSessionWeighing(this.app);
  final AppState app;
  @override
  Future<void> call() => app.adoptWeighing();
}
