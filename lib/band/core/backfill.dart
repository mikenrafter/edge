// When to ask the band for stored history, and when to ask again. Pure: every
// caller passes the time in.
import 'dart:math' as math;

const int kHistoricalSendFloorSeconds = 5; // official app floors 0x16 to 5s

// ── periodic-backfill rate policy ────────────────────────────────────────────
enum BackfillTrigger {
  periodic,
  connect,
  foreground,
  manual,
  strap,
  autoContinue,
}

class BackfillPolicy {
  static const double periodicFloorSeconds = 900.0;

  /// The periodic floor equals the timer period, so a tick that fires a few
  /// ms less late than the run it is measured against, or one measured
  /// against a stamp taken just after the timer was armed (the INIT drain),
  /// sees 900 minus a little and gets refused, which pushes the next offload
  /// to ~30 min. This much early is still "the same tick".
  static const double periodicSlackSeconds = 30.0;
  static const double eventFloorSeconds = 90.0;
  static const int emptyBackoffThreshold = 3;
  static const double maxEmptyBackoff = 4.0;

  /// Whether an offload [trigger] should actually run now, given the last run
  /// time and a streak of consecutive empty offloads (exponential backoff once
  /// the streak crosses the threshold). manual/autoContinue are never floored.
  static bool shouldRun(
    BackfillTrigger trigger,
    double now,
    double? lastBackfillAt,
    int emptyStreak,
  ) {
    if (lastBackfillAt == null) return true;
    final elapsed = now - lastBackfillAt;
    // A negative elapsed means `now` is on a different clock than the stamp,
    // or that clock stepped backward. Treat the floor as spent: refusing
    // would hold every floored trigger until the clock caught up again,
    // which after an NTP correction can be hours of a healthy link not
    // syncing.
    if (elapsed < 0) return true;
    final backoff = emptyStreak >= emptyBackoffThreshold
        ? math
              .pow(2.0, (emptyStreak - emptyBackoffThreshold + 1).toDouble())
              .toDouble()
              .clamp(1.0, maxEmptyBackoff)
        : 1.0;
    switch (trigger) {
      case BackfillTrigger.manual:
      case BackfillTrigger.autoContinue:
        return true;
      case BackfillTrigger.connect:
      case BackfillTrigger.foreground:
        return elapsed >= eventFloorSeconds;
      case BackfillTrigger.strap:
        return elapsed >= eventFloorSeconds * backoff;
      case BackfillTrigger.periodic:
        return elapsed >= periodicFloorSeconds * backoff - periodicSlackSeconds;
    }
  }
}

class HistoricalSyncCommandPolicy {
  static double waitSeconds(double? lastSendAt, double now) {
    if (lastSendAt == null) return 0.0;
    final elapsed = now - lastSendAt;
    // clock stepped back: treat the floor as spent, never sleep the step size
    if (elapsed < 0) return 0.0;
    final remain = kHistoricalSendFloorSeconds - elapsed;
    return remain > 0 ? remain : 0.0;
  }
}

/// Run-state for a chain of auto-continued offload rounds.
///
/// Kept separate from [BackfillContinuation] (which is a pure decision) because
/// the ORDER these transitions happen in is itself the thing that goes wrong:
/// a productive round has to clear the unproductive streak BEFORE the gate is
/// consulted, or a streak already at the cap blocks the very round that is
/// making progress.
class AutoContinueRun {
  int _unproductive = 0;
  double? _startedAt;

  int get unproductiveStreak => _unproductive;
  bool get active => _startedAt != null;

  /// Seconds since this run's first auto-continue, or 0 if no run is active.
  double elapsed(double now) => _startedAt == null ? 0 : now - _startedAt!;

  /// Call once per finished round, BEFORE consulting [BackfillContinuation].
  /// A round that banked records and advanced the trim token has proven there
  /// is more to fetch, so it does not spend the budget.
  void observe({required bool productive}) {
    if (productive) _unproductive = 0;
  }

  /// Call when the gate said continue.
  void continued({required bool productive, required double now}) {
    _startedAt ??= now;
    if (!productive) _unproductive++;
  }

  /// Call when the gate said stop — the chain is over, so the next one starts
  /// with a full budget. New runs are still rate-limited by the backfill floor.
  void end() {
    _startedAt = null;
    _unproductive = 0;
  }
}

// ── continuation: re-kick immediately instead of waiting 15 min ──────────────
class BackfillContinuation {
  static const int defaultMaxAutoContinues = 6;
  static const int defaultBehindGapSeconds = 300;

  /// Ceiling on one continuous auto-continue run, seconds. Rounds that are
  /// making progress no longer spend [defaultMaxAutoContinues], so this is what
  /// bounds the run — which is the right unit anyway, because what actually
  /// runs out on a background wake is time, not rounds.
  static const int defaultMaxAutoContinueSeconds = 600;

  /// Whether to immediately re-trigger an offload after a chunk drain / idle cap.
  /// ALL gates must hold: still connected, inside the time ceiling, under the
  /// unproductive-round cap, the trim cursor actually advanced (not spinning on
  /// a frozen cursor), and either the strap is genuinely >5 min ahead of our
  /// frontier OR this session persisted real rows (the strap's reported
  /// "newest" can be stale — #451).
  ///
  /// [consecutiveUnproductiveCount] counts only rounds that banked nothing. A
  /// round that banked records AND advanced the trim token has proven there is
  /// more to fetch, so it must not consume the budget — otherwise a single
  /// background wake stops after [maxAutoContinues] rounds no matter how far
  /// behind the strap is, and the backlog outruns the sync.
  static bool shouldAutoContinue({
    required bool stillConnected,
    required int? strapNewestTs,
    required int? ourFrontierTs,
    required int rowsPersistedThisSession,
    required bool lastTrimAdvanced,
    required int consecutiveUnproductiveCount,
    double elapsedSeconds = 0,
    int maxAutoContinues = defaultMaxAutoContinues,
    int behindGapSeconds = defaultBehindGapSeconds,
    int maxAutoContinueSeconds = defaultMaxAutoContinueSeconds,
  }) {
    if (!stillConnected) return false;
    if (elapsedSeconds >= maxAutoContinueSeconds) return false;
    if (consecutiveUnproductiveCount >= maxAutoContinues) return false;
    if (!lastTrimAdvanced) return false;
    if (strapNewestTs != null && ourFrontierTs != null) {
      if ((strapNewestTs - ourFrontierTs) > behindGapSeconds) return true;
    }
    return rowsPersistedThisSession > 0;
  }
}
