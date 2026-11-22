import 'dart:async';
import 'dart:io';
import '../data/db.dart';
import '../sync/import_focus.dart';
import 'derive_outcome.dart';
import 'processing_context.dart';



enum DeriveJobKind { light, heavy }

/// Serializes derive work behind the capture pipeline using durable queued jobs.
///
/// While an offload is active we persist intent in `compute_jobs` and defer the
/// actual derive until capture has settled for a small window. On restart, any
/// interrupted running job is re-queued and resumed.
class DeriveScheduler {
  DeriveScheduler({
    required this.run,
    required this.log,
    required this.onChanged,
    this.lightSettle = const Duration(seconds: 8),
    this.heavySettle = const Duration(seconds: 2),
    this.workoutHoldCap = const Duration(hours: 6),
    this.onQueued,
    this.onWaiting,
    this.retryBackoff = deriveRetryBackoff,
    this.maxAttempts = kDeriveMaxAttempts,
  }) {
    _live.add(this);
  }

  /// Runs one pass and says how it ended. A complete outcome deletes the job;
  /// anything else (or a throw) keeps it for a retry, see [retryBackoff].
  final Future<DeriveOutcome> Function({required DeriveJobKind kind}) run;

  /// How long a job that just failed its Nth attempt waits before the next.
  final Duration Function(int attempts) retryBackoff;

  /// A job that has failed this many attempts is parked as 'failed' (it stays
  /// in the queue table, visible, and is never retried again).
  final int maxAttempts;
  final void Function(String) log;
  final void Function() onChanged;
  final Duration lightSettle;
  final Duration heavySettle;

  /// Measurement taps (see DerivePerf), never behaviour: a job was queued.
  final void Function()? onQueued;

  /// Measurement tap: queued work is waiting. [settling] is true when the
  /// settle timer was armed, false when a hold (offload, workout, background,
  /// manual sync) is what keeps it parked.
  final void Function({required bool settling})? onWaiting;

  /// Ceiling on the live-workout hold. The hold's whole justification is "a
  /// workout is minutes long and its own results are derived at the end
  /// anyway, so deferring costs nothing" — which inverts the moment the user
  /// forgets to finish the session: capture keeps landing records, every
  /// queued job stays parked, today's `day_result` is never built, and Home
  /// spends the day on "Nothing recorded for today — Sync the band" while the
  /// strap is connected and syncing fine. Past the cap the session is treated
  /// as forgotten and held work drains even though it is still live. Six
  /// hours matches `AppState._kMaxLiveWorkoutAgeMs`, the ceiling past which a
  /// live session row from a previous run is already judged "almost certainly
  /// not something the user is still in".
  final Duration workoutHoldCap;

  bool _offloadActive = false;

  /// True while a live workout is running. Held exactly like [_offloadActive].
  ///
  /// Heavy derivation spawns an isolate (roughly doubling peak heap) and hits
  /// the DB hard. Nothing used to stop that landing in the middle of a run or
  /// ride — and the existing foreground/background gate is INVERTED for this
  /// case: with the phone mounted on the bars and the screen awake the app IS
  /// foregrounded, so derives ran at their most expensive possible moment,
  /// competing with the GPS stream, the live map and the BLE drain. A workout
  /// is minutes long and its own results are derived at the end anyway, so
  /// deferring costs nothing — as long as the session actually ends; a
  /// forgotten one is bounded by [workoutHoldCap].
  bool _workoutActive = false;

  /// True once [workoutHoldCap] has elapsed on the CURRENT session's hold.
  /// Cleared on release, so the next session holds again from scratch.
  bool _workoutHoldExpired = false;
  Timer? _workoutCapTimer;

  /// The gate the drain actually checks: live workout, cap not yet blown.
  bool get _workoutHeld => _workoutActive && !_workoutHoldExpired;

  // While the app is backgrounded we must NOT run derivation: a derive pass
  // decodes the retained substrate + runs the metric compute, and doing
  // that on a short background BLE wake trips iOS's CPU watchdog
  // (cpu_resource_fatal) or memory jetsam → the app gets terminated. Capture
  // (persist + ACK) is lightweight and keeps running; the derive intent is
  // durable in compute_jobs, so it simply waits and drains on foreground
  // return. (No OS periodic scheduler backs this up — the old WorkManager
  // registration was deliberately removed, see main.dart — so on Android,
  // where the foreground service gives derivation a real budget, backgrounded
  // derives DO run; their cadence is capped by DeriveDebouncer's background
  // tier, not blocked here.) Held exactly like _offloadActive.
  bool _background = false;

  /// True while the Calculations power mode defers AUTOMATIC passes (Maximum
  /// battery, unplugged, under the OS power saver). Held exactly like
  /// [_offloadActive]: the settle timer is cancelled, queued jobs stay durable,
  /// releasing re-arms. A pass a user asked for does not come through here.
  bool _powerHold = false;

  /// Manual syncs currently holding the scheduler, keyed by the id
  /// [beginManualSync] returned; the value is the [_storedSeq] seen when that
  /// sync's own derive started (null until then). More than one can exist for a
  /// moment: a run the coordinator timed out may still be unwinding when its
  /// replacement starts.
  ///
  /// A manual sync derives the data its download just stored. While it is in
  /// charge, a debounced light derive for that same data would compute it a
  /// second time, so the scheduler stands down: no timer, no drain. The queued
  /// job stays durable and is dropped only if the sync really derived what it
  /// was queued for ([endManualSync] with `absorb`).
  final Map<int, int?> _manualHolds = {};
  int _nextHold = 0;

  /// Bumped by every [markStoredData]. A hold compares it with the value at the
  /// moment its derive started: any change means data landed that derive may
  /// not have read, so its light job must survive.
  int _storedSeq = 0;
  bool get _manualHeld => _manualHolds.isNotEmpty;
  bool _running = false;
  ProcessingContext _runningContext = ProcessingContext.reanalysis;
  ProcessingContext get runningContext => _runningContext;

  /// Manual sync reads the same durable provenance the scheduled job would:
  /// the recent-sync contexts, merged. A queued import or reanalysis job says
  /// nothing about whether the band's new data is fresh, so it neither joins
  /// the merge nor silences it. Each day's own eligibility is still decided in
  /// the engine ([ProcessingContext.forDerivation]), so an imported day stays
  /// silent either way. With no recent-sync job queued the result is silent.
  Future<ProcessingContext> pendingProcessingContext() async {
    final jobs = await LocalDb.computeJobs(state: 'queued', limit: 1000);
    ProcessingContext? merged;
    for (final job in jobs) {
      final next = ProcessingContext.decode(job['processing_context']);
      if (next.origin != ProcessingOrigin.recentSync) continue;
      merged = merged?.merge(next) ?? next;
    }
    return merged ?? ProcessingContext.reanalysis;
  }

  /// [_storedSeq] when the heavy pass now running began; null when none runs.
  /// Owner: this scheduler. [requestHeavy] reads it to tell "asked again about
  /// data this pass already reads" from "data landed after it started".
  int? _heavyStartSeq;
  bool _pendingLight = false;
  bool _pendingHeavy = false;
  Timer? _timer;

  /// Wakes the scheduler when the earliest backed-off retry falls due. Separate
  /// from [_timer] (the settle timer) so a hold that cancels one leaves the
  /// other: a retry that comes due while held simply drains on release.
  Timer? _retryTimer;

  /// Earliest `next_run_at` (epoch ms) among queued jobs that are not due yet.
  int? _nextRetryAt;

  // The in-flight snapshot refresh, and whether another was asked for while
  // it ran. A request that lands mid-refresh can't just return: the caller
  // (an enqueue, say) arms its settle timer off the snapshot it awaited, and
  // the in-flight query may predate its insert — or the in-flight refresh is
  // one that never arms. Either way the job sat queued with no timer until
  // some unrelated event re-armed the scheduler.
  Future<void>? _refreshing;

  Future<void> init() async {
    await LocalDb.recoverComputeJobs();
    await _refreshSnapshot();
    _arm();
  }

  bool get offloadActive => _offloadActive;
  bool get running => _running;
  bool get pendingLight => _pendingLight;
  bool get pendingHeavy => _pendingHeavy;

  Map<String, dynamic> snapshot() => {
        'offload_active': _offloadActive,
        'workout_active': _workoutActive,
        'workout_hold_expired': _workoutHoldExpired,
        'background': _background,
        'running': _running,
        'pending_light': _pendingLight,
        'pending_heavy': _pendingHeavy,
        'manual_sync_hold': _manualHeld,
        'power_hold': _powerHold,
      };

  /// A manual sync takes charge of derivation. Returns the handle to pass to
  /// [markManualDeriveStarted] and [endManualSync]; the caller MUST end it in a
  /// `finally`.
  int beginManualSync() {
    final id = ++_nextHold;
    _manualHolds[id] = null;
    _timer?.cancel();
    _timer = null;
    log('[derive-scheduler] manual sync in charge — holding derive work');
    onChanged();
    return id;
  }

  /// The manual sync's own derive is about to read the database.
  void markManualDeriveStarted(int hold) {
    if (_manualHolds.containsKey(hold)) _manualHolds[hold] = _storedSeq;
  }

  /// Hand derivation back. With [absorb] (the sync's derive completed) a queued
  /// light job is dropped as already done, unless more data was stored after
  /// that derive started. Without it (failed, cancelled) the job stays and runs.
  /// Safe to call twice.
  Future<void> endManualSync(int hold, {required bool absorb}) async {
    if (!_manualHolds.containsKey(hold)) return;
    final startedAt = _manualHolds.remove(hold);
    try {
      if (absorb && startedAt != null && startedAt == _storedSeq) {
        final dropped = await LocalDb.cancelQueuedLightDerive();
        if (dropped > 0) {
          log('[derive-scheduler] manual sync derived this data — '
              'dropped $dropped queued light job(s)');
        }
      }
    } catch (e) {
      log('[derive-scheduler] could not drop absorbed light job: $e');
    } finally {
      await _refreshSnapshot();
      if (!_manualHeld) {
        log('[derive-scheduler] manual sync done — derive may run');
        _arm();
      }
      onChanged();
    }
  }

  void markStoredData() {
    _storedSeq++;
    unawaited(_enqueue(type: 'derive_light', reason: 'stored_data'));
  }

  /// [storedData]: the caller just stored data (a wearable's sync, a banked
  /// workout tail, an import, a drain). It counts as new data for the dedupe
  /// below whichever path stored it, without queueing the light job that
  /// [markStoredData] adds.
  void requestHeavy({String reason = 'capture_settled', bool storedData = false}) {
    if (storedData) _storedSeq++;
    // A heavy pass reads everything stored when it began. Queuing another while
    // it runs, with nothing stored since, only re-reads the same data (and the
    // follow-up's own reconnect asks again: the loop). Data stored after the
    // start still gets its follow-up.
    final started = _heavyStartSeq;
    if (_running && started != null && started == _storedSeq) {
      return;
    }
    // The pass queued for an import ends import focus when it completes. Held
    // here, not read back from the job's reason column: a retry overwrites it.
    if (reason == 'import') _importPassOwed = true;
    unawaited(_enqueue(type: 'derive_heavy', reason: reason));
  }

  /// True from the import's request for a heavy pass until a pass that started
  /// after it completes (or its job is given up). See [ImportFocus].
  bool _importPassOwed = false;

  /// The post-import heavy pass is requested and has not ended yet.
  bool get importPassOwed => _importPassOwed;

  /// Hold derivation for the duration of a live workout (see [_workoutActive]).
  /// Queued jobs stay durable and drain the moment the session ends.
  void setWorkoutActive(bool active) {
    if (_workoutActive == active) return;
    _workoutActive = active;
    if (active) {
      _timer?.cancel();
      _timer = null;
      _workoutCapTimer?.cancel();
      _workoutCapTimer = Timer(workoutHoldCap, () {
        _workoutHoldExpired = true;
        log('[derive-scheduler] workout still live past the hold cap — '
            'treating it as forgotten; derive may run');
        onChanged();
        _arm();
      });
      log('[derive-scheduler] workout live — holding derive work');
      onChanged();
      return;
    }
    _workoutCapTimer?.cancel();
    _workoutCapTimer = null;
    _workoutHoldExpired = false;
    log('[derive-scheduler] workout ended — derive may run');
    onChanged();
    _arm();
  }

  void setOffloadActive(bool active) {
    if (_offloadActive == active) return;
    _offloadActive = active;
    if (active) {
      _timer?.cancel();
      _timer = null;
      log('[derive-scheduler] capture active — holding derive work');
      onChanged();
      return;
    }
    log('[derive-scheduler] capture settled — derive may run');
    onChanged();
    _arm();
  }

  /// Foreground/background gate. While backgrounded, derivation is held (heavy
  /// compute on a background BLE wake gets the app killed by the OS). Queued jobs
  /// stay durable and drain when we come back to the foreground.
  void setBackground(bool background) {
    // Only defer derivation on iOS. Android has a foreground service, so we have OS budget.
    final effectiveBackground = Platform.isIOS ? background : false;
    if (_background == effectiveBackground) return;
    _background = effectiveBackground;
    if (_background) {
      _timer?.cancel();
      _timer = null;
      log('[derive-scheduler] backgrounded — deferring derive to foreground');
      onChanged();
      return;
    }
    log('[derive-scheduler] foregrounded — draining deferred derive work');
    onChanged();
    _arm();
  }

  // An enqueue still in its DB await when the owner is disposed would
  // otherwise arm a fresh timer and notify a dead listener.
  bool _disposed = false;
  /// Hold or release automatic passes for the power mode (see [_powerHold]).
  void setPowerHold(bool held) {
    if (_powerHold == held) return;
    _powerHold = held;
    if (held) {
      _timer?.cancel();
      _timer = null;
      log('[derive-scheduler] power mode defers derive work — holding');
      onChanged();
      return;
    }
    log('[derive-scheduler] power hold released — derive may run');
    onChanged();
    _arm();
  }

  /// Anything that keeps a pass from starting, bar the power hold: what the
  /// Eager plug-in sweep (which is not the scheduler's own pass) also waits on.
  bool _sleepEditHeld = false;
  // The official export holds derive work off while it captures and maps (a
  // static: one scheduler per app, and the export screen has no AppState). A
  // pass that races the hold is refused 'busy' without deriving a day, so it is
  // handed back uncounted instead of spending a retry; releasing re-arms.
  static int _exportHolds = 0;
  static int _exportHoldEpoch = 0;
  static final Set<DeriveScheduler> _live = {};
  static bool get exportHeld => _exportHolds > 0;
  static void holdForExport() {
    _exportHolds++;
    _exportHoldEpoch++;
    for (final s in _live) {
      s._timer?.cancel();
      s._timer = null;
    }
  }

  static void releaseForExport() {
    if (_exportHolds > 0) _exportHolds--;
    if (_exportHolds > 0) return;
    for (final s in List.of(_live)) {
      unawaited(s._refreshSnapshot().then((_) => s._arm()));
    }
  }

  void setSleepEditHeld(bool held) {
    _sleepEditHeld = held;
    if (held) { _timer?.cancel(); } else { _arm(); }
  }
  bool get heldBesidesPower =>
      _offloadActive || _background || _workoutHeld || _manualHeld || _sleepEditHeld ||
      exportHeld;

  void dispose() {
    _disposed = true;
    _live.remove(this);
    _timer?.cancel();
    _timer = null;
    _retryTimer?.cancel();
    _retryTimer = null;
    _workoutCapTimer?.cancel();
    _workoutCapTimer = null;
  }

  Future<void> _enqueue({
    required String type,
    required String reason,
  }) async {
    // Called unawaited: a database error here is logged, never an uncaught
    // async error. The intent is lost only if the write itself failed, and the
    // next stored-data tick enqueues again.
    try {
      await LocalDb.enqueueDeriveJob(type: type, reason: reason,
          processingContext: reason == 'import'
              ? ProcessingContext.historical : ProcessingContext.reanalysis);
    } catch (e) {
      log('[derive-scheduler] could not queue $type: $e');
      return;
    }
    onQueued?.call();
    await _refreshSnapshot();
    _arm();
  }

  void _arm() {
    if (_disposed || _running || heldBesidesPower || _powerHold) {
      if (_pendingLight || _pendingHeavy) onWaiting?.call(settling: false);
      return;
    }
    if (!_pendingLight && !_pendingHeavy) {
      unawaited(_refreshSnapshot());
      return;
    }
    onWaiting?.call(settling: true);
    _timer?.cancel();
    _timer = Timer(_pendingHeavy ? heavySettle : lightSettle, () {
      unawaited(_drain());
    });
    onChanged();
  }

  Future<void> _drain() async {
    if (_running || heldBesidesPower || _powerHold) {
      return;
    }
    _timer?.cancel();
    _timer = null;
    final Map<String, dynamic>? job;
    try {
      job = await LocalDb.takeNextComputeJob();
    } catch (e) {
      log('[derive-scheduler] could not take the next job: $e');
      return;
    }
    if (job == null) {
      await _refreshSnapshot();
      return;
    }
    final id = job['id']?.toString();
    // RE-CHECK THE GATES AFTER ACQUISITION. The checks above happened before a
    // DB round-trip, and a workout can start (or an offload/background flip can
    // land) inside it — at which point running the pass is exactly what the
    // gate exists to prevent. The job is already marked `running` by
    // takeNextComputeJob, so hand it back rather than leaving it claimed.
    if (heldBesidesPower || _powerHold) {
      if (id != null && id.isNotEmpty) {
        await LocalDb.requeueComputeJob(id);
      }
      await _refreshSnapshot();
      return;
    }
    final kind = _parseKind(job['type']?.toString());
    _running = true;
    _runningContext = ProcessingContext.decode(job['processing_context']);
    _heavyStartSeq = kind == DeriveJobKind.heavy ? _storedSeq : null;
    final holdEpoch = _exportHoldEpoch;
    final importPass = kind == DeriveJobKind.heavy && _importPassOwed;
    await _refreshSnapshot();
    // A SECOND RE-CHECK, after the snapshot await: a capture or workout hold
    // that landed during it must stop the pass before it starts (a light pass
    // once began 46 ms after "capture active - holding").
    if (heldBesidesPower || _powerHold) {
      if (id != null && id.isNotEmpty) await LocalDb.requeueComputeJob(id);
      _running = false;
      _runningContext = ProcessingContext.reanalysis;
      _heavyStartSeq = null;
      await _refreshSnapshot();
      return;
    }
    log('[derive-scheduler] running ${kind == DeriveJobKind.heavy ? "heavy" : "light"} pass');
    try {
      // _drain runs unawaited from a timer: a failed pass is recorded on its
      // job and logged, not rethrown into the zone.
      DeriveOutcome? outcome;
      String? thrown;
      try {
        outcome = await run(kind: kind);
      } catch (e) {
        thrown = '$e';
        log('[derive-scheduler] ${kind.name} pass failed: $e');
      }
      var ended = outcome != null && outcome.complete;
      if (outcome?.error == 'busy' &&
          (exportHeld || holdEpoch != _exportHoldEpoch) &&
          id != null &&
          id.isNotEmpty) {
        // The export took the engine between the gate check and the pass: no
        // day was derived, so this is a deferral, not a failed attempt.
        log('[derive-scheduler] export hold took the engine — job handed back');
        await LocalDb.requeueComputeJob(id);
        ended = false;
      } else if (id != null && id.isNotEmpty) {
        ended = await _settleJob(id, job, outcome, thrown);
      }
      if (importPass && ended) {
        _importPassOwed = false;
        ImportFocus.importPassDone();
      }
    } finally {
      _running = false;
      _runningContext = ProcessingContext.reanalysis;
      _heavyStartSeq = null;
      await _refreshSnapshot();
      if (_pendingHeavy || _pendingLight) _arm();
      onChanged();
    }
  }

  /// Decide the claimed job's fate from how its pass ended: delete it when
  /// complete, otherwise back it off for a retry, parking it as 'failed' once
  /// it has used its attempts. Never throws.
  Future<bool> _settleJob(
    String id,
    Map<String, dynamic> job,
    DeriveOutcome? outcome,
    String? thrown,
  ) async {
    try {
      if (outcome != null && outcome.complete) {
        await LocalDb.completeComputeJob(id);
        return true;
      }
      final reason = thrown ??
          outcome?.error ??
          (outcome != null && outcome.transientFailures > 0
              ? '${outcome.transientFailures} day(s) failed transiently'
              : 'derive failed');
      // The claim already counted this attempt.
      final attempts = (job['attempts'] as num?)?.toInt() ?? 1;
      if (attempts >= maxAttempts) {
        log('[derive-scheduler] giving up after $attempts attempts: $reason');
        await LocalDb.failComputeJob(id, reason);
        return true; // parked: no pass is owed any more
      } else {
        final wait = retryBackoff(attempts);
        log('[derive-scheduler] retrying in ${wait.inSeconds}s '
            '(attempt $attempts of $maxAttempts): $reason');
        await LocalDb.retryComputeJob(id, reason, wait);
      }
    } catch (e) {
      log('[derive-scheduler] could not record the pass result: $e');
    }
    return false;
  }

  /// Wake at the earliest not-yet-due retry so it runs without another trigger.
  /// The wake only re-reads the queue and re-arms through the normal gates.
  void _armRetryTimer(int now) {
    _retryTimer?.cancel();
    _retryTimer = null;
    final at = _nextRetryAt;
    if (at == null) return;
    final ms = at - now;
    _retryTimer = Timer(Duration(milliseconds: ms < 1 ? 1 : ms), () {
      _retryTimer = null;
      unawaited(_refreshSnapshot().then((_) => _arm()));
    });
  }

  DeriveJobKind _parseKind(String? type) {
    switch (type) {
      case 'derive_heavy':
        return DeriveJobKind.heavy;
      case 'derive_light':
      default:
        return DeriveJobKind.light;
    }
  }

  Future<void> _refreshSnapshot() {
    final inFlight = _refreshing;
    if (inFlight != null) {
      _refreshAgain = true;
      return inFlight;
    }
    return _refreshing = _refreshLoop();
  }

  bool _refreshAgain = false;
  Future<void> _refreshLoop() async {
    try {
      do {
        _refreshAgain = false;
        try {
      final jobs = await LocalDb.computeJobs(state: 'queued', limit: 50);
      // A job still waiting out a retry backoff is not drain-now work: counting
      // it would arm the settle timer, take nothing, and spin.
      final now = DateTime.now().millisecondsSinceEpoch;
      int? nextRetry;
      final due = <Map<String, dynamic>>[];
      for (final job in jobs) {
        final at = (job['next_run_at'] as num?)?.toInt();
        if (at == null || at <= now) {
          due.add(job);
        } else if (nextRetry == null || at < nextRetry) {
          nextRetry = at;
        }
      }
      _pendingLight = due.any((job) => job['type']?.toString() == 'derive_light');
      _pendingHeavy = due.any((job) => job['type']?.toString() == 'derive_heavy');
      _nextRetryAt = nextRetry;
      _armRetryTimer(now);

        } catch (e) { log('[derive-scheduler] could not read the job queue: $e'); }
      } while (_refreshAgain && !_disposed);
    } finally { _refreshing = null; onChanged(); }
  }
}

