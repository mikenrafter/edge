// Detectors for a band link that has gone wrong, how far to escalate, and when
// to restart reconnecting. Pure: the engine feeds in what it saw and acts on
// the answer.

// ── detector 1: marginal radio ───────────────────────────────────────────────
/// A weak BT radio that can't sustain the R10/R11 raw stream: consecutive
/// arm→quick-timeout cycles. Trips once; action = fall back to standard HR only.
class MarginalRadioDetector {
  final int tripThreshold;
  final double quickTimeoutWindow;
  MarginalRadioDetector({
    this.tripThreshold = 2,
    this.quickTimeoutWindow = 20.0,
  });

  int _consecutive = 0;
  bool tripped = false;

  /// Feed a disconnect. Returns true exactly once, on the call that trips.
  bool connectionEnded({
    required bool wasArmed,
    required double? secondsSinceArm,
    required bool timedOut,
  }) {
    final armCausedTimeout =
        wasArmed &&
        timedOut &&
        secondsSinceArm != null &&
        secondsSinceArm <= quickTimeoutWindow;
    if (!armCausedTimeout) {
      _consecutive = 0;
      return false;
    }
    _consecutive++;
    if (!tripped && _consecutive >= tripThreshold) {
      tripped = true;
      return true;
    }
    return false;
  }

  void reset() {
    _consecutive = 0;
    tripped = false;
  }
}

// ── detector 1b: frame corruption ────────────────────────────────────────────
/// [MarginalRadioDetector] only ever sees *timeouts* — a link that stops
/// responding. A degrading radio can instead keep responding promptly while
/// corrupting an increasing fraction of frames (CRC8 length-byte or CRC32
/// payload mismatch in `framing.dart`) — which looks identical to a healthy
/// link on every timeout-based diagnostic. This tracks a rolling window of
/// frame validity and trips once the corruption rate within the window
/// crosses [rateThreshold], driving the SAME standard-HR fallback action as
/// marginal-radio — same remedy (drop the raw live stream, keep 1 Hz decode),
/// independent failure signature. [minSamples] avoids tripping on a tiny,
/// noisy sample right after connect.
class FrameCorruptionDetector {
  final int windowSize;
  final double rateThreshold;
  final int minSamples;

  FrameCorruptionDetector({
    this.windowSize = 50,
    this.rateThreshold = 0.2,
    this.minSamples = 20,
  });

  final List<bool> _window = []; // true = valid frame
  int _invalidInWindow = 0;
  bool tripped = false;

  /// Feed one frame's validity. Returns true exactly once, on the call that
  /// crosses the threshold.
  bool feed(bool valid) {
    _window.add(valid);
    if (!valid) _invalidInWindow++;
    if (_window.length > windowSize) {
      final removed = _window.removeAt(0);
      if (!removed) _invalidInWindow--;
    }
    if (tripped || _window.length < minSamples) return false;
    final rate = _invalidInWindow / _window.length;
    if (rate >= rateThreshold) {
      tripped = true;
      return true;
    }
    return false;
  }

  void reset() {
    _window.clear();
    _invalidInWindow = 0;
    tripped = false;
  }
}

// ── detector 2: post-bond timeout loop (#617) ────────────────────────────────
/// Bond succeeds then dies ~1s later, re-scans, repeats. Consecutive
/// bond→quick-timeout cycles. Trips once; action = surface the re-pair guide.
class PostBondTimeoutLoopDetector {
  final int tripThreshold;
  final double quickTimeoutWindow;
  PostBondTimeoutLoopDetector({
    this.tripThreshold = 2,
    this.quickTimeoutWindow = 8.0,
  });

  int _consecutive = 0;
  bool tripped = false;

  bool connectionEnded({
    required bool wasBonded,
    required double? secondsSinceBond,
    required bool timedOut,
  }) {
    final bondThenQuickTimeout =
        wasBonded &&
        timedOut &&
        secondsSinceBond != null &&
        secondsSinceBond <= quickTimeoutWindow;
    if (!bondThenQuickTimeout) {
      _consecutive = 0;
      return false;
    }
    _consecutive++;
    if (!tripped && _consecutive >= tripThreshold) {
      tripped = true;
      return true;
    }
    return false;
  }

  void reset() {
    _consecutive = 0;
    tripped = false;
  }
}

// ── detector 2b: bond-refusal give-up ────────────────────────────────────────
/// A band that keeps REFUSING the bond (link reachable, encryption denied) will
/// never accept commands, so retrying forever just pins the radio and drains the
/// battery. After [giveUpThreshold] consecutive refusals this signals "give up":
/// the caller pauses the auto-reconnect loop and surfaces the re-pair guide
/// instead. Distinct from [PostBondTimeoutLoopDetector] (which watches a
/// bond→instant-timeout loop) — this counts outright refusals of createBond.
/// A single successful bond resets the streak.
class BondRefusalGiveUp {
  final int giveUpThreshold;

  /// How long the auto-reconnect pause lasts before the loop is allowed to try
  /// again (issue #208).
  ///
  /// The pause used to be permanent in practice: it is cleared ONLY inside the
  /// `createBond()` success branch, which lives inside the connect path, which
  /// the pause itself prevents from ever running again. A user who hit five
  /// refusals — a transient stack/OEM condition, not necessarily a broken bond —
  /// had auto-reconnect off for the life of the process, with the Android
  /// foreground service making sure the process never restarted to clear it.
  /// A cooldown keeps the intended behaviour (stop hammering a band that will
  /// not bond) without the dead end.
  final Duration cooldown;

  BondRefusalGiveUp({
    this.giveUpThreshold = 5,
    this.cooldown = const Duration(minutes: 30),
  });

  int _consecutive = 0;
  bool gaveUp = false;
  DateTime? _gaveUpAt;

  int get consecutive => _consecutive;

  /// When the pause was entered, or null if not paused.
  DateTime? get gaveUpAt => _gaveUpAt;

  /// Whether the auto-reconnect pause is still in force at [now]. Once the
  /// cooldown expires the latch clears itself and the streak restarts, so a
  /// band that still refuses simply re-trips after another [giveUpThreshold]
  /// refusals rather than being retried forever.
  bool stillPaused(DateTime now) {
    if (!gaveUp) return false;
    final since = _gaveUpAt;
    // A step back bigger than the cooldown itself means the clock was reset
    // (not a slew); count the cooldown as spent rather than waiting for the
    // clock to catch up. A small step back only stretches the pause by that
    // much.
    if (since != null) {
      final elapsed = now.difference(since);
      if (elapsed >= cooldown || elapsed <= -cooldown) {
        reset();
        return false;
      }
    }
    return true;
  }

  /// Feed a bond refusal/timeout. Returns true EXACTLY ONCE, on the call that
  /// crosses the threshold (the caller then pauses reconnect + surfaces the guide).
  bool bondRefused({DateTime? now}) {
    if (gaveUp) return false;
    _consecutive++;
    if (_consecutive >= giveUpThreshold) {
      gaveUp = true;
      _gaveUpAt = now ?? DateTime.now();
      return true;
    }
    return false;
  }

  /// A bond that succeeded (or a session that got past bonding). Clears the
  /// streak AND the give-up latch so a later refusal run can trip again.
  void bondSucceeded() => reset();

  void reset() {
    _consecutive = 0;
    gaveUp = false;
    _gaveUpAt = null;
  }
}

// ── detector 3: empty-sync tracker ───────────────────────────────────────────
/// ≥3 consecutive COMPLETED offloads that banked no sensor records (console
/// only) ⇒ the strap's clock has lost sync. Trips once per crossing.
class EmptySyncTracker {
  final int threshold;
  EmptySyncTracker({this.threshold = 3});

  int _consecutive = 0;

  /// Feed a HISTORY_COMPLETE. Returns true on the call that crosses the threshold.
  bool recordCompletedSync({
    required bool bankedSensorRecords,
    required bool consoleOnly,
  }) {
    if (!consoleOnly || bankedSensorRecords) {
      _consecutive = 0;
      return false;
    }
    _consecutive++;
    return _consecutive == threshold;
  }

  void reset() => _consecutive = 0;
}

// ── detector 5: stuck strap ──────────────────────────────────────────────────
/// The strap reports newer data than us but our persisted frontier hasn't moved
/// for ≥10 min while the strap is >5 min ahead ⇒ stuck; action = defensive
/// EXIT_HIGH_FREQ_SYNC + SET_CLOCK. Value-typed; caller passes a monotonic `now`.
class StuckStrapDetector {
  final double stuckAfterSeconds;
  final int behindGapSeconds;
  StuckStrapDetector({
    this.stuckAfterSeconds = 600.0,
    this.behindGapSeconds = 300,
  });

  int? _lastFrontierTs;
  double? _lastAdvanceWall;

  bool observe(int? strapNewestTs, int? ourFrontierTs, double now) {
    if (strapNewestTs == null) return false;
    // Nothing banked yet (fresh pair) is a frontier that has never advanced,
    // not an unknown one: a band that holds days of data and sends none of it
    // is the stuck case, and it used to stay invisible forever.
    ourFrontierTs ??= 0;
    if (_lastFrontierTs == null) {
      _lastFrontierTs = ourFrontierTs;
      _lastAdvanceWall = now;
      return false;
    }
    if (ourFrontierTs > _lastFrontierTs!) {
      _lastFrontierTs = ourFrontierTs;
      _lastAdvanceWall = now;
      return false;
    }
    final behind = (strapNewestTs - ourFrontierTs) > behindGapSeconds;
    if (!behind) {
      _lastAdvanceWall = now;
      return false;
    }
    return (now - (_lastAdvanceWall ?? now)) >= stuckAfterSeconds;
  }

  void reset() {
    _lastFrontierTs = null;
    _lastAdvanceWall = null;
  }
}

// ── meta-layer: staleness escalation ─────────────────────────────────────────
/// Every mechanism above (reconnect backoff, keep-alive, periodic backfill,
/// the OS-level wake sources on both platforms) can fail in SEQUENCE with
/// nothing noticing — an aggressive OEM battery killer, a lost race between
/// background wake sources, a band left out of BLE range for days. This is
/// the top-of-the-ladder backstop: watches how long it's been since we last
/// durably banked a record (the `rec_ts_hw` cursor — the same "honest
/// frontier" RecordGate/backfill policies already trust) and escalates in
/// tiers, ultimately driving the one universal backstop on both platforms —
/// a human reopening the app.
enum StalenessTier {
  /// Recently synced — nothing to show.
  fresh,

  /// Quiet in-app signal only (no OS notification) — long enough to be
  /// worth a subtle indicator, not long enough to interrupt the user.
  quiet,

  /// Long enough that a silent failure is more likely than "just hasn't
  /// had new data" — worth an OS notification asking the user to reopen
  /// the app (the only thing that can restart every wake mechanism at once).
  notify,
}

const int kStalenessQuietSeconds = 12 * 3600; // 12h
const int kStalenessNotifySeconds = 48 * 3600; // 48h

/// Tier for [secondsSinceLastRecord] (wall-now minus the `rec_ts_hw` cursor).
/// Pure threshold lookup — callers own actually presenting the signal/
/// notification and any de-duplication/cooldown around repeated firing.
StalenessTier stalenessTierFor(int secondsSinceLastRecord) {
  if (secondsSinceLastRecord >= kStalenessNotifySeconds) {
    return StalenessTier.notify;
  }
  if (secondsSinceLastRecord >= kStalenessQuietSeconds) {
    return StalenessTier.quiet;
  }
  return StalenessTier.fresh;
}

/// Whether enough time has passed since the last staleness OS notification to
/// fire another one. Distinct from [stalenessTierFor]'s threshold: a band
/// that stays lost for a week shouldn't get a notification every single
/// background cycle (which can run every ~15 min) — but SHOULD get reminded
/// periodically rather than only once, since a single missed/dismissed
/// notification shouldn't be the only chance to recover. [renotifyAfter]
/// defaults to the same width as the notify threshold itself.
bool shouldRenotifyStaleness(
  DateTime? lastNotifiedAt,
  DateTime now, {
  Duration renotifyAfter = const Duration(seconds: kStalenessNotifySeconds),
}) {
  if (lastNotifiedAt == null) return true;
  return now.difference(lastNotifiedAt) >= renotifyAfter;
}

/// Escalation for a `TrimAckVerdict.blockedNoDurableProgress` loop.
///
/// Refusing the trim is ALWAYS the right call: echoing the token would let the
/// band delete flash we never banked, the one irreversible act in this
/// protocol. But refusing forever means sync silently stops making progress,
/// and nothing surfaced it — `EmptySyncTracker` (→ `syncClockLost`) and
/// `StuckStrapDetector` are both only evaluated in `_onOffloadFinished`, which
/// needs a HISTORY_COMPLETE that this loop never reaches, because the band
/// keeps re-delivering the same un-trimmed chunk.
///
/// Two thresholds, because there are two different questions:
///   * [remedyAfter] refusals in a row ⇒ try the remedy (SET_CLOCK + bounce).
///     The usual cause is a poisoned post-reconnect plausibility window.
///   * [giveUpAfter] remedies that did NOT work ⇒ stop assuming the next
///     SET_CLOCK will fix it and tell the user. Still never ACKs, and later
///     remedies back off exponentially ([nextRemedyThreshold]).
///
/// Counting must span RECONNECTS. The remedy IS a reconnect, so a
/// per-connection reset makes the escalation unreachable — the session is torn
/// down at streak 1 and the next connect zeroes it. Only a successful trim ACK
/// proves the condition is over ([trimAcked]).
class NoDurableProgressEscalation {
  final int remedyAfter;
  final int giveUpAfter;

  /// Cap on how many times the post-give-up refusal threshold doubles.
  final int maxBackoffDoublings;

  NoDurableProgressEscalation({
    this.remedyAfter = 3,
    this.giveUpAfter = 3,
    this.maxBackoffDoublings = 6,
  });

  int _refusals = 0;
  int _remedies = 0;
  bool _gaveUp = false;

  int get refusals => _refusals;
  int get remedies => _remedies;
  bool get gaveUp => _gaveUp;

  /// Refusals needed before the next remedy. Flat [remedyAfter] until the
  /// remedy has failed [giveUpAfter] times; after that it doubles per further
  /// failed remedy, capped by [maxBackoffDoublings]. Without the backoff a loop
  /// already declared unfixable kept writing SET_CLOCK and bouncing the link
  /// every [remedyAfter] refusals for as long as the band stayed in range —
  /// all night on Android, where the foreground service keeps reconnecting —
  /// burning both batteries for no progress. It still retries occasionally,
  /// because a later reconnect can genuinely clear the gate window.
  int get nextRemedyThreshold {
    if (_remedies < giveUpAfter) return remedyAfter;
    var doublings = _remedies - giveUpAfter + 1;
    if (doublings > maxBackoffDoublings) doublings = maxBackoffDoublings;
    return remedyAfter << doublings;
  }

  int? _lastRefusedBurst;

  /// Feed one refused HISTORY_END. Returns true when the caller should run the
  /// remedy (and resets the refusal streak so the next run needs a fresh one).
  ///
  /// [burst] identifies the burst the HISTORY_END closes. A band that hears no
  /// result re-offers the same HISTORY_END about every 2.5 s, and counting each
  /// re-offer turned "3 bursts in a row" into 7.5 s of one burst: the remedy
  /// bounced the link before the reconnect's gate window could clear, give-up
  /// arrived within a minute, and the post-give-up backoff was measured in
  /// re-offers. A repeat of the burst already counted is not a new refusal.
  bool trimRefused({int? burst}) {
    if (burst != null && burst == _lastRefusedBurst) return false;
    _lastRefusedBurst = burst;
    _refusals++;
    if (_refusals < nextRemedyThreshold) return false;
    _refusals = 0;
    _remedies++;
    return true;
  }

  /// True EXACTLY ONCE, on the remedy that crosses [giveUpAfter] — the caller
  /// then surfaces `syncClockLost`. Latched so it can't re-notify every cycle.
  bool shouldSurfaceGiveUp() {
    if (_gaveUp || _remedies < giveUpAfter) return false;
    _gaveUp = true;
    return true;
  }

  /// A trim ACK: records were banked and the band may advance. The only real
  /// proof the condition is over — clears the streak, the remedy count AND the
  /// give-up latch, so a later run can escalate again.
  void trimAcked() {
    _lastRefusedBurst = null;
    _refusals = 0;
    _remedies = 0;
    _gaveUp = false;
  }
}

// ── reconnect supervision (issue #208) ───────────────────────────────────────

/// Why the supervisor decided to act (for logging — a silent self-heal that
/// nobody can see in a log is how this class of bug hides).
enum ReconnectSupervisorAction {
  /// Nothing to do: connected, unpaired, paused, or a loop is already running.
  none,

  /// No loop is running and we are not connected — start one.
  start,

  /// A loop has been "running" far too long with nothing to show for it; the
  /// in-flight flag is stale (an await that never returned). Clear it and start
  /// a fresh loop.
  restartStale,
}

/// Level-triggered reconnect supervision.
///
/// WHY THIS EXISTS: `_reconnect()` was EDGE-triggered — the only thing that
/// called it was the `connected → disconnected` transition. The loop itself is
/// unbounded and correct, but it sits inside one try/catch, so ANY throw inside
/// it (a foreground-lease acquisition, a claim/teardown error, a stream setup
/// failure) abandoned the loop for good. After that the engine sits at
/// 'disconnected', so the edge can never fire again, and on Android the
/// foreground service guarantees the process never restarts to clear it. That
/// is the reported "shows reconnecting, then disconnected, forever, until you
/// forget the band and re-pair".
///
/// An await that never returns produces the same dead end with the in-flight
/// flag stuck true, which no amount of re-triggering fixes — hence
/// [ReconnectSupervisorAction.restartStale].
///
/// This is the pure decision. The caller runs a timer, feeds it observations,
/// and acts on the verdict.
ReconnectSupervisorAction superviseReconnect({
  required bool paired,
  required bool keepAlive,
  required bool connected,
  required bool loopRunning,
  required bool autoReconnectPaused,

  /// Time since the CURRENT attempt started — not since the loop did. A loop
  /// legitimately runs for hours against a band left at home; an individual
  /// attempt does not.
  required Duration? attemptRunningFor,

  /// Something else is already driving a connect (a user-initiated
  /// `openSession`). Starting a second loop underneath it makes two callers
  /// race the same peripheral and re-run the whole post-connect block.
  bool connectInFlight = false,
  Duration staleAfter = const Duration(minutes: 25),
}) {
  if (!paired ||
      !keepAlive ||
      connected ||
      autoReconnectPaused ||
      connectInFlight) {
    return ReconnectSupervisorAction.none;
  }
  if (!loopRunning) return ReconnectSupervisorAction.start;
  // MUST stay comfortably above the longest legitimate single attempt. The
  // Android OS-autoConnect branch waits up to 15 minutes per pass, so a
  // threshold measured from the LOOP's start (rather than the attempt's) and
  // set at 20 minutes fired mid-way through a perfectly healthy second pass —
  // tearing down a live loop and, worse, letting the abandoned attempt's
  // eventual `disconnect()` cancel the OS pending connect the replacement was
  // waiting on. That turned the supervisor into a cause of the very
  // never-reconnects symptom it exists to cure.
  if (attemptRunningFor != null && attemptRunningFor >= staleAfter) {
    return ReconnectSupervisorAction.restartStale;
  }
  return ReconnectSupervisorAction.none;
}
