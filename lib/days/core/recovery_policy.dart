// Shared recovery/readiness policy. No database, owner or compute dependency.

/// Readiness is meant to be a stable MORNING score, but a day stays recomputable
/// for ~48 h (`_finalizationSec`) and every re-derive overwrites the persisted
/// readiness scalar. As the night's flash finishes draining and the trailing
/// 28-day baseline shifts, the surfaced value legitimately drifts through the
/// day (#128: "morning it was 49, now 45"). Once today's overnight is genuinely
/// COMPLETE we PIN the first such readiness as the headline so it stops moving.
///
/// "Complete" cannot be "a sleep-bearing row exists" — that is true as soon as
/// the FIRST one lands (mid-drain), so pinning on it could freeze a
/// partial-night value. We instead require the drained data edge to
/// have moved at least this far PAST the sleep offset (wake): the whole sleep
/// window is then decoded and the segmentation-placed wake is settled, so the
/// overnight inputs are final. Same "edge past the window" model finalisation
/// uses, anchored at wake+margin rather than wake+48 h. Conservative but still
/// reached within the first post-wake sync in practice; raise it to trade a
/// slightly later freeze for more safety margin.
const int kHeadlineFreezeMarginSec = 60 * 60;

/// How long after a night's wake we stop waiting for the data edge to pass
/// it. A strap that went quiet right after waking (flat battery, taken off and
/// not recording) never moves the edge again, and the night we hold is then
/// the whole night as far as any sync will ever know.
// ponytail: wall-clock give-up; a persisted "drain complete" marker would be exact.
const int kOvernightGiveUpSec = 12 * 60 * 60;

/// Whether a night whose sleep ends at [sleepOffsetSec] is SETTLED: the drained
/// data edge has moved [kHeadlineFreezeMarginSec] past the wake, so the window
/// is no longer just where the sync happened to stop (#448: mid-drain, the
/// newest record is still inside the night and the stager closes the window at
/// it, so a partial night and its readiness showed as this morning's). Home and
/// the readiness freeze both read this, on the same band-only edge
/// (`LocalDb.lastDecodedRecTs`).
///
/// [nowSec] enables the wall-clock give-up. Only Home passes it: a drain that
/// stalled mid-night looks exactly like a strap that went quiet at wake, and
/// Home recovers on the next derive, but the freeze pins for the whole day, so
/// it waits for the edge.
///
/// A null [sleepOffsetSec] is a night with no window yet. Mid-drain that is
/// usually an edge still before sleep onset, not a night without sleep, so it
/// only settles once the band edge has caught up to [nowSec], or gone quiet
/// for the give-up. A caught-up edge before local noon is still a night that
/// may not have started (awake at 00:30, the coming sleep has no window yet),
/// so "no sleep" waits for noon.
bool overnightSettled({
  required int? sleepOffsetSec,
  required int dataEdgeSec,
  int? nowSec,
}) {
  if (sleepOffsetSec == null) {
    if (nowSec == null) return false;
    final now = DateTime.fromMillisecondsSinceEpoch(nowSec * 1000);
    return (now.hour >= 12 &&
            dataEdgeSec >= nowSec - kHeadlineFreezeMarginSec) ||
        nowSec >= dataEdgeSec + kOvernightGiveUpSec;
  }
  return dataEdgeSec >= sleepOffsetSec + kHeadlineFreezeMarginSec ||
      (nowSec != null && nowSec >= sleepOffsetSec + kOvernightGiveUpSec);
}

/// How long the band's data edge must run past a detected wake before that
/// wake counts as CONFIRMED rather than "where the sync happened to stop".
/// Mid-drain the stager closes the window at the newest record, so a wake
/// sitting at the edge is no wake at all.
// ponytail: fixed 30 min; tune against real drain timings if provisional flickers.
const int kWakeConfirmMarginSec = 30 * 60;

/// A pin is only trusted for the night whose wake is within this of its own.
const int kPinWakeToleranceSec = 60 * 60;

/// A night whose wake is before this local hour, or that slept less than
/// [kMinPinSleepSec], is never frozen: the reported 2-instead-of-28 morning was
/// a pin taken off the first three hours of a night still in progress.
// ponytail: population heuristics; a night-shift sleeper never pins and reads
// the live final value instead, which is the safe side.
const int kMinPinWakeHour = 3;
const int kMinPinSleepSec = 3 * 60 * 60;

/// Today's recovery headline, in the one vocabulary every surface reads.
enum RecoveryState { nightInProgress, provisional, finalReady }

extension RecoveryStateWire on RecoveryState {
  String get wire => switch (this) {
        RecoveryState.nightInProgress => 'night_in_progress',
        RecoveryState.provisional => 'provisional',
        RecoveryState.finalReady => 'final',
      };
}

/// Where today's night stands: a wake the edge has not yet run
/// [kWakeConfirmMarginSec] past is still in progress; a confirmed wake whose
/// window has not settled ([overnightSettled]) is provisional; settled is
/// final. No window at all and not settled is null: nothing says the user is
/// asleep (an unworn night reads the same until noon), so no state is claimed.
///
/// [drainedEmptyAtSec] is when a connected drain last found the band holding
/// nothing past this row's edge ([LocalDb.drainedEmptyAtFor]). A strap that
/// went quiet at wake never moves the edge again, but a drain that comes back
/// empty [kWakeConfirmMarginSec] after the wake proves there was nothing more
/// to come, so it confirms the wake exactly as the edge would have. It only
/// confirms: settling (and so the readiness pin) still waits on
/// [overnightSettled], unchanged.
RecoveryState? recoveryStateOf({
  required int? wakeSec,
  required int dataEdgeSec,
  int? nowSec,
  int? drainedEmptyAtSec,
}) {
  if (overnightSettled(
      sleepOffsetSec: wakeSec, dataEdgeSec: dataEdgeSec, nowSec: nowSec)) {
    return RecoveryState.finalReady;
  }
  if (wakeSec == null) return null;
  final confirmEdge = drainedEmptyAtSec != null && drainedEmptyAtSec > dataEdgeSec
      ? drainedEmptyAtSec
      : dataEdgeSec;
  return confirmEdge >= wakeSec + kWakeConfirmMarginSec
      ? RecoveryState.provisional
      : RecoveryState.nightInProgress;
}

/// Whether a night is a plausible MAIN night to freeze (see [kMinPinWakeHour]).
bool pinnableNight({required int wakeSec, int? onsetSec}) {
  final wake = DateTime.fromMillisecondsSinceEpoch(wakeSec * 1000);
  if (wake.hour < kMinPinWakeHour) return false;
  return onsetSec == null || wakeSec - onsetSec >= kMinPinSleepSec;
}

/// The frozen morning readiness headline that should be persisted/surfaced for
/// [today], given the current pin and a fresh look at today's live readiness and
/// whether today's overnight is genuinely COMPLETE. Pure so the freeze semantics
/// are unit-tested without the derive/DB machinery.
///
/// - Not yet a complete overnight → no pin (the headline tracks the live value).
/// - First complete overnight → pin the live value.
/// - Later same-day looks → keep the FIRST pin (the whole point: no daytime
///   drift — a re-derive that would RAISE or LOWER the score is ignored).
/// - A new day → the prior day's pin no longer applies; re-pins once the new
///   day's overnight completes.
/// - Same day, but the night's wake [wakeSec] moved a margin or more from the
///   pinned one → a different sleep block is now the night (segmentation only
///   bridges gaps under an hour, so a long mid-night awakening settles the
///   first block, then a later one takes over as main sleep). Re-pins once that
///   night settles; until then the old pin holds.
({String day, int value, int? wakeSec})? nextFrozenHeadline({
  required String today,
  required bool overnightComplete,
  required int? liveReadiness,
  required ({String day, int value, int? wakeSec})? current,
  int? wakeSec,
  int? onsetSec,
}) {
  // A pin with no wake (written by an older build) cannot say which night it
  // is, so a night that does know its wake replaces it once that night settles.
  final sameNight = current != null &&
      current.day == today &&
      (wakeSec == null ||
          (current.wakeSec != null &&
              (wakeSec - current.wakeSec!).abs() < kPinWakeToleranceSec));
  final pinnable =
      wakeSec == null || pinnableNight(wakeSec: wakeSec, onsetSec: onsetSec);
  // A re-derive can shrink the same night below a main night (onset moved);
  // its old pin no longer describes a pinnable night, so it is not held.
  if (sameNight) return pinnable ? current : null; // pinned; hold
  if (overnightComplete && pinnable && liveReadiness != null) {
    // first complete settle of this night → pin
    return (day: today, value: liveReadiness, wakeSec: wakeSec);
  }
  if (current != null && current.day == today) return current;
  return null; // nothing to pin yet for today
}

/// The readiness the ring and the `recovery` chart show for [date]: the
/// frozen morning headline when it is pinned to [date], else the stored
/// per-day composite. NEVER the glass-box score (a deprecated, differently
/// spread model). Null ⇒ not scored ⇒ no finding.
double? servedReadiness(
  String date, {
  ({String day, int value})? pin,
  double? stored,
}) =>
    (pin != null && pin.day == date) ? pin.value.toDouble() : stored;

