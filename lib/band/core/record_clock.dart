// Whether a band timestamp can be believed, and how the band's clock relates
// to the phone's. Pure: every caller passes both times in.

// Every existing RTC recheck is symptom-triggered (drift detected on the ONE
// GET_CLOCK read at connect, or a defensive SET_CLOCK on StuckStrapDetector
// tripping). A connection that stays open for many hours (iOS's
// bluetooth-central background mode keeps links open indefinitely) had NO
// independent proactive recheck. This re-arms a plain GET_CLOCK on a healthy
// long-lived link; the existing clock_epoch response handler already does
// the drift comparison + bounded SET_CLOCK re-issue, so this only supplies
// the missing periodic trigger, not new drift-correction logic.
const int kRtcReverifyIntervalSeconds = 6 * 3600; // 6h

/// Whether the proactive RTC re-verify is due. Both times are wall seconds:
/// a suspend-paused stopwatch would let a mostly-asleep phone go days without
/// one. A negative elapsed (the phone clock stepped backward) counts as due,
/// otherwise the re-verify would be suspended for the size of the step on top
/// of the interval.
bool rtcReverifyDue(double nowWall, double? lastVerifyWall) {
  if (lastVerifyWall == null) return true;
  final elapsed = nowWall - lastVerifyWall;
  return elapsed < 0 || elapsed >= kRtcReverifyIntervalSeconds;
}

// ── plausibility gates (unix seconds) ────────────────────────────────────────
/// ASSUMES: every source stamps records with an ABSOLUTE wall-clock epoch, so a
/// value under the 2023-11 floor is junk — an unset RTC, a previous owner's
/// garbage, a misread offset. True of WHOOP, which carries a settable RTC.
/// FALSIFIED BY: a source whose time base is uptime-since-boot, a sequence
/// number, or milliseconds — each lands permanently under the floor.
/// WHEN WRONG: every record is refused from decoding. Its bytes land in
/// `raw_archive` and a burst that is ALL below-floor drops is trimmed once
/// they are committed (`TrimAckPolicy`), so nothing is lost and the drain
/// moves on — but no day is ever derived from them.
/// [RecordGate.timeBaseNotWallClock] is what makes that case tellable from a
/// transient wandering clock, which looks identical at the gate.
/// HOW TO CHECK: `gate_dropped_total` climbing while `records_seen` stays flat,
/// with `RecordGate.droppedBelowFloor == RecordGate.dropped`.
// ponytail: an absolute floor, so a relative time base cannot be rescued here
// at all. Upgrade path = the adapter supplies an epoch ANCHOR (the wall time
// its zero corresponds to) and converts BEFORE the gate; the gate itself stays
// absolute, which is the only reason it can still reject a wandering RTC.
const int kMinPlausibleUnix = 1700000000; // 2023-11 floor
const int kFutureMargin = 86400; // +1 day
const int kSessionRangeMargin =
    7 * 86400; // ±7 days around the strap's own range

/// The latest second a stored row may carry and still count as the data edge.
/// Rows banked while the phone clock ran ahead stay stored but must not
/// finalize, prune or evict anything once the clock is right again.
int maxDataEdgeSec() =>
    DateTime.now().millisecondsSinceEpoch ~/ 1000 + kFutureMargin;

/// True iff [ts] (epoch sec) is a believable record time given wall-clock [wallNow]
/// and — when known — the strap's own GET_DATA_RANGE window. An absolute
/// floor/ceiling always applies; if the session range is known we additionally
/// reject records more than 7 days outside it (wandering-clock pollution).
bool isPlausibleUnix(
  int ts,
  int wallNow, {
  int? sessionOldestUnix,
  int? sessionNewestUnix,
}) {
  if (ts < kMinPlausibleUnix || ts > wallNow + kFutureMargin) return false;
  if (sessionOldestUnix != null && sessionNewestUnix != null) {
    if (sessionOldestUnix >= kMinPlausibleUnix &&
        sessionNewestUnix >= sessionOldestUnix) {
      return ts >= sessionOldestUnix - kSessionRangeMargin &&
          ts <= sessionNewestUnix + kSessionRangeMargin;
    }
  }
  return true;
}

/// The record frontier (`rec_ts_hw`) as a wall-clock instant for display, or
/// null when it is missing or below the plausible floor. A strap whose RTC was
/// never set banks factory-epoch records; the frontier cursor and `lastRecordAt`
/// guard only `> 0` / `!= null`, so such a frontier reached the devices "last
/// data" line as a 1970/2019 date the records never supported. Applying the
/// same [kMinPlausibleUnix] floor the ingest gate uses keeps that honest.
DateTime? plausibleRecordInstant(int? tsSec) =>
    (tsSec == null || tsSec < kMinPlausibleUnix)
        ? null
        : DateTime.fromMillisecondsSinceEpoch(tsSec * 1000);

/// True when a record frontier exists but its time cannot be trusted: a
/// positive `rec_ts_hw` below the plausible floor, which is what a strap whose
/// RTC was never set banks (factory-epoch records). It means data WAS recorded —
/// so "nothing banked yet" is wrong — but its timestamp is unusable, which is
/// different again from a plausible frontier. [plausibleRecordInstant] returns
/// null for both this and a truly missing frontier; this tells them apart.
bool recordTimestampUntrusted(int? tsSec) =>
    tsSec != null && tsSec > 0 && tsSec < kMinPlausibleUnix;

/// A stricter, single-purpose sanity check for a band-reported "newest
/// record" timestamp (GET_DATA_RANGE's `range_newest`) that sits implausibly
/// far in the future — the signature of a corrupt/never-set strap RTC.
/// Deliberately narrower than [isPlausibleUnix] (which also enforces the
/// historical floor and the strap's own ±7-day session band): this is an
/// EARLY gate on the raw band-reported value itself, before it's trusted
/// enough to tighten the per-record plausibility window for the rest of the
/// session — GET_DATA_RANGE responses are documented to occasionally carry
/// junk at unstable offsets, and today nothing sanity-checks them before they
/// feed [RecordGate]'s session window.
bool isCorruptFutureRtc(int reportedUnix, int wallNow) =>
    reportedUnix > wallNow + kFutureMargin;

// ── clock correlation ────────────────────────────────────────────────────────
/// Correlates the strap's RTC epoch with wall-clock at the instant of GET_CLOCK.
class ClockRef {
  final int device; // strap RTC epoch at correlation time
  final int wall; // wall unix seconds at that same instant
  const ClockRef({required this.device, required this.wall});

  /// How far the strap RTC lags wall-clock (positive = strap behind). This is the
  /// offset used to arm the on-device alarm in the strap's own clock frame; a
  /// caller with no correlation yet should treat it as 0 (`ref?.driftSec ?? 0`).
  int get driftSec => wall - device;
}

// NO RTC SALVAGE PASS. `ClockPolicy.correctRecordTs` used to live here — it
// shifted a gate-dropped record by the strap↔wall offset and SNAPPED the result
// to a 5-minute grid so re-syncs deduped. It never had a caller, and it must
// not get one: our records are 1 Hz, so snapping 300 consecutive seconds onto
// one rec_ts would have decoded_onehz REPLACE 299 of every 300 rows — and then
// the burst ACKs and the band trims the originals. Gate-dropped bytes stay in
// raw_archive as bytes; the day keeps an honest hole.

class ClockPolicy {
  /// Whether a GET_CLOCK `clock_epoch` read may be trusted enough to become
  /// this session's strap-RTC ↔ wall correlation ([ClockRef]).
  ///
  /// `range_newest` (GET_DATA_RANGE) is already guarded by [isCorruptFutureRtc]
  /// before it is allowed to tighten the per-record plausibility window;
  /// `clock_epoch` had NO such gate, even though it feeds something strictly
  /// more dangerous. A corrupt far-future RTC read yields a large NEGATIVE
  /// [ClockRef.driftSec], and [AlarmPayloads.toStrapFrame] arms the wake alarm
  /// at `when - driftSec` — i.e. years in the future, where it silently never
  /// fires. Reject the read instead: with no correlation the alarm falls back
  /// to the raw wall epoch, and the bounded SET_CLOCK retry budget is not
  /// spent chasing a value that was never real.
  static bool acceptsClockRead(int deviceClock, int wallNow) =>
      !isCorruptFutureRtc(deviceClock, wallNow);

  /// Re-issue SET_CLOCK if the strap clock has drifted > 1 day or is frozen in
  /// the pre-2023 past (an unset RTC).
  static bool shouldSetClock(int deviceClock, int wallNow) {
    final drift = (wallNow - deviceClock).abs();
    return drift > 86400 || deviceClock < kMinPlausibleUnix;
  }

  /// True when the strap RTC reads a PLAUSIBLE absolute time but sits more than
  /// [kFutureMargin] in the FUTURE relative to the phone — the signature of a
  /// PHONE clock running slow (dead-battery reboot, bad NTP, a manual set-back).
  ///
  /// This is the one clock-disagreement we must NOT act on destructively. We
  /// cannot prove which clock is right, but both wrong moves are unsafe:
  ///   - draining now drops the strap's (correctly-stamped, real-now) records as
  ///     "implausibly future", and a mixed-burst ACK then TRIMS them off the
  ///     band — permanent, silent loss; and
  ///   - SET_CLOCK-ing the strap backward to match the slow phone would corrupt
  ///     a correct RTC.
  /// So the caller DEFERS history offload until the clocks agree (the phone
  /// clock almost always self-corrects via NTP within minutes; the strap keeps
  /// every record until then). The `>= kMinPlausibleUnix` guard excludes an
  /// unset/garbage-low RTC (that is a strap problem [shouldSetClock] fixes, not
  /// a phone problem); the strap-BEHIND case is a plausible-past time that is
  /// not dropped as future and is corrected forward by [shouldSetClock].
  /// How long a suspect-clock disagreement may defer history before we stop
  /// believing the phone is the wrong one. A phone that rebooted with a dead
  /// battery re-syncs over NTP within minutes, so a disagreement that survives
  /// this long is a strap RTC that is genuinely running fast — not a slow
  /// phone. Past this the gate stops deferring and the strap clock is corrected
  /// normally, so a bad strap RTC cannot stall history forever.
  static const int suspectGraceSeconds = 12 * 3600;

  /// True once a suspect-clock state has persisted past [suspectGraceSeconds].
  ///
  /// Both arguments are on the elapsed-time scale built by
  /// [suspectElapsedStep], never raw wall clock. The state being timed is "we
  /// do not trust `DateTime.now()`", so timing it with `DateTime.now()` alone
  /// is self-defeating: a phone that steps forward a day over NTP — while
  /// possibly still more than a day behind the strap — would instantly age the
  /// suspicion past the grace window and re-authorize the drain-and-trim this
  /// gate exists to hold back.
  static bool suspectGraceExpired(double? sinceSecs, double nowSecs) =>
      sinceSecs != null && nowSecs - sinceSecs >= suspectGraceSeconds;

  /// Real time that passed between two strap clock reads, for aging the
  /// suspect-clock grace window.
  ///
  /// No single phone-side clock can do this. A `Stopwatch` does not advance
  /// while the phone is suspended (Android CLOCK_MONOTONIC), so on a phone
  /// that sits locked overnight 12 h of grace took several real days, with
  /// history deferred the whole time. The wall clock does advance through
  /// suspend, but it is the clock under suspicion and can step forward.
  ///
  /// The strap RTC keeps ticking through phone suspend and does not move when
  /// the phone's clock does. Taking the smaller of the strap and wall deltas
  /// counts suspended time (both advance through it) while a forward step on
  /// either clock alone is ignored (the other one bounds it). The monotonic
  /// delta is a floor: it never exceeds real elapsed time, so a backward step
  /// on either clock can only slow the window down, never stall it.
  static double suspectElapsedStep({
    required double strapDelta,
    required double wallDelta,
    required double monoDelta,
  }) {
    final clocks = strapDelta < wallDelta ? strapDelta : wallDelta;
    final step = clocks > monoDelta ? clocks : monoDelta;
    return step < 0 ? 0.0 : step;
  }

  static bool phoneClockSuspect(int deviceClock, int wallNow) =>
      deviceClock >= kMinPlausibleUnix &&
      deviceClock > wallNow + kFutureMargin;
}
