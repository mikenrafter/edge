// How long a band link may be silent, and what to do about it. Pure: the
// engine feeds in what it measured and acts on the answer.
// Durations are in seconds unless the type says otherwise.

const int kBackfillIntervalSeconds = 900; // re-offload every 15 min (periodic)
const int kKeepAliveIntervalSeconds =
    30; // re-arm realtime, poll battery, watchdog
/// How long an open offload burst may sit silent before its un-committed chunk
/// is abandoned (`BleEngine._armIdleWatchdog` → `DrainController.discardOpenChunk`).
///
/// ASSUMES: a healthy transfer never pauses this long, and abandoning the open
/// chunk costs nothing because the band re-delivers it on the next offload.
/// Both halves are WHOOP's flash-and-trim model — a draining band emits records
/// back-to-back, and un-ACKed flash is kept by contract.
/// FALSIFIED BY: any source whose NORMAL transfer pauses longer — a
/// fetch-by-range device answering one page per request, a rate-limited
/// transport, a band that idles between stored sessions inside one transfer.
/// WHEN WRONG: every attempt discards its own work and restarts, so the device
/// makes ZERO forward progress, permanently. The per-session retry cap
/// (`_maxHistoricalRetriesPerSession`) only hands the same loop to the
/// reconnect path; nothing counts it across sessions and nothing tells the
/// user. It is at least LOUD — `[SYNC] idle watchdog` is logged on every
/// expiry — so it is a stall findable in a log, not a silent one.
/// HOW TO CHECK: two `[SYNC] idle watchdog` lines with no durable commit
/// between them, repeating across reconnects.
// ponytail: one timeout for every source, sized for WHOOP's continuous drain.
// Upgrade path = the adapter declares its own maximum healthy inter-frame pause
// AND whether an abandoned chunk is re-delivered at all. The cross-session
// escalation to hang the "this keeps happening" report on already exists
// ([NoDurableProgressEscalation]); the discard path just does not feed it.
// Until both exist, do not point a slower source at this drain.
const int kBackfillIdleTimeoutSeconds = 60; // strap went silent mid-offload

/// Seconds from a SEND_HISTORICAL_DATA write that SUCCEEDED to the band's first
/// answer for that task (HISTORY_START or HISTORY_COMPLETE; on gen4 any history
/// frame). Past it the task is ended with one abort. [kBackfillIdleTimeoutSeconds]
/// only covers a transfer that went silent; this covers one that never started.
///
/// ASSUMES: a band that accepted the request answers within a couple of
/// seconds — an already-caught-up band logs its `[SYNC] META sub=` HISTORY_COMPLETE
/// about a second after `refresh(...) — sending SEND_HISTORICAL_DATA`. The window
/// is several times that because the clock starts when the write future
/// resolves, the answer is processed behind the serialized offload queue, gen4's
/// latency is unmeasured, and the costs are lopsided: a false expiry costs an
/// abort, a 3 s settle and one retry; a slow one costs a few seconds of latency.
/// FALSIFIED BY: a firmware that legitimately pauses before its first marker
/// (flash maintenance, a long page scan).
/// WHEN WRONG: each request is aborted and retried once; the band keeps its
/// checkpoint, so the cost is latency, never data.
/// HOW TO CHECK: `[SYNC] no answer to SEND_HISTORICAL_DATA` followed by a
/// `META sub=1` for the retry within a few seconds.
const int kHistoryFirstStartTimeoutSeconds = 10;

/// Same-session retries after a first-START timeout. Reset by a real START.
const int kHistoryNoStartRetriesPerSession = 1;

/// Seconds without a history marker from another client's transfer (one this
/// engine did not request) after which that transfer is considered over.
///
/// ASSUMES: the band re-offers an unanswered HISTORY_END every ~2.5 s, so a
/// transfer that is still alive produces a marker well inside this window.
/// FALSIFIED BY: a transfer that pauses longer than this between markers.
/// WHEN WRONG: edge starts its own request into the other client's session —
/// the competing-transfer case this window exists to avoid; still no data is
/// lost, because edge never answers the other client's bursts.
/// HOW TO CHECK: a `refresh(...) — sending SEND_HISTORICAL_DATA` line shortly
/// after a `transfer this app did not request` line with markers continuing.
const int kForeignHistoryQuietSeconds = 10;

/// Seconds another client's transfer may go without PROGRESS (a HISTORY_START
/// or a history record) before it is considered abandoned, however often its
/// HISTORY_END is re-offered. Same bound as our own idle watchdog
/// ([kBackfillIdleTimeoutSeconds]): a band re-offering an END nobody answers
/// (the other client was killed mid-transfer) would otherwise keep the
/// window open — every claim deferred, maintenance paused — for the life of
/// the link.
const int kForeignHistoryStallSeconds = 60;

/// Silence past which an ACTIVE session tears itself down (`_keepAliveFire`).
///
/// ASSUMES: a healthy link always produces inbound traffic inside two minutes.
/// On WHOOP that holds only because WE manufacture the traffic — the 30 s
/// keep-alive forces a GET_BATTERY_LEVEL once silence passes
/// [kNoStreamPollSilenceSeconds] (or half this fuse, with a live stream armed).
/// So the fuse measures "did our own poll come back", not "is this band alive".
/// FALSIFIED BY: a source with no cheap pollable characteristic, or one that
/// legitimately says nothing between readings — a fetch-by-range band, a sensor
/// that notifies only on a detected beat.
/// WHEN WRONG: the link is bounced every two minutes forever, each bounce
/// costing a reconnect and re-handshake, so the device may never stay up long
/// enough to transfer anything.
/// HOW TO CHECK: `No data for >120s — bouncing the link.` repeating on a ~2 min
/// cadence with no error between the bounces.
// ponytail: the fuse and the keep-alive poll that satisfies it are ONE
// mechanism, and both are WHOOP-shaped. Upgrade path = the adapter declares the
// interval at which a healthy link of its kind produces inbound traffic (none =
// no fuse) and what to poll to provoke it. [isLinkStale] already has the right
// shape — one bar per traffic mode — it just cannot know a second band's modes.
const int kLivenessFuseSeconds = 120; // no data for >fuse ⇒ bounce the link

/// Offline longer than this between sessions restarts the stuck-strap window:
/// a liveness bounce reconnects within seconds, a band out of range for
/// longer wasn't being asked for history.
const int kStuckOfflineResetSeconds = 300;

const int kHistoricalAbortRetryDelaySeconds =
    3; // official app retries 3s after abort

/// iOS can hand back a peripheral that still reports `connected` while its
/// GATT notifications actually died during suspension (the "zombie link" —
/// see `BleEngine._keepAliveFire` and `AppState.openSession`). This is the
/// ONE shared freshness bar for "trust the connected flag or not": under it,
/// treat `sinceLastRx` as proof of a genuinely live link; at/over it, the flag
/// is not to be trusted and the caller must force a real teardown+reconnect
/// instead of doing lightweight work (a catch-up pull, a fast reclaim) over
/// what may be a dead radio session. Deliberately tighter than
/// [kLivenessFuseSeconds] (which decides when an ACTIVE session bounces
/// itself) because every site that reads this is instead deciding whether to
/// trust a connection it did not just watch tick over — a resume, a BG-task
/// wake, a headless entry point.
const int kLinkFreshnessSeconds = 30;

/// The freshness bar when NO live stream is armed (Android background, and iOS
/// background since the band-prompt change, where live is fully off and the
/// only inbound traffic is the keep-alive's forced battery poll — see
/// `BleEngine._keepAliveFire`). The poll lands roughly once
/// per minute (forced past [kNoStreamPollSilenceSeconds] of silence, checked on
/// 30 s ticks), so a healthy quiet link legitimately shows up to ~65 s of
/// silence; judging it by the 30 s streaming bar would tear down a live link on
/// every foreground resume.
const int kLinkFreshnessNoStreamSeconds = 90;

/// Silence threshold past which the keep-alive FORCES a battery poll when no
/// live stream is armed, keeping `sinceLastRx` under
/// [kLinkFreshnessNoStreamSeconds] on a healthy link.
const int kNoStreamPollSilenceSeconds = 45;

/// True when a connection reporting "connected" should NOT be trusted because
/// no data has actually arrived recently. The bar depends on what inbound
/// traffic a healthy link actually produces: [kLinkFreshnessSeconds] while a
/// live stream is armed (≥1 Hz expected), [kLinkFreshnessNoStreamSeconds] when
/// nothing is armed and only poll replies arrive. Pure — callers own the
/// actual teardown/reconnect.
bool isLinkStale(Duration sinceLastRx, {bool liveStreamArmed = true}) =>
    sinceLastRx.inSeconds >=
    (liveStreamArmed ? kLinkFreshnessSeconds : kLinkFreshnessNoStreamSeconds);

/// Silence that counts as evidence the link is dead, for the keep-alive
/// fuse (`BleEngine._keepAliveFire`).
///
/// Silence that accumulated while the process could not run proves nothing:
/// an iOS app suspended between band prompts was not listening. A tick that
/// arrives more than two periods after the previous one is such a resume,
/// and the clock restarts at it — the caller must still probe (it does: the
/// forced battery poll keys off the RAW rx gap), and the NEXT tick judges
/// the reply on the normal bar.
Duration livenessSilence({
  required Duration sinceLastRx,
  required Duration sinceLastTick,
  required Duration tickPeriod,
}) =>
    sinceLastTick > tickPeriod * 2 ? Duration.zero : sinceLastRx;

/// What a resume path (foreground open, BG-task wake) may do with a link
/// that still reports connected.
enum ResumeLinkAction {
  /// Data arrived recently: reuse the link (fast reclaim).
  trust,

  /// Quiet, but no stream was armed so quiet is expected: ask the band
  /// (`BleEngine.probeLink`) and decide on the reply.
  probe,

  /// Quiet with a live stream armed: a stream that stopped is a dead link.
  reconnect,
}

/// [isLinkStale]'s bar, plus the one refinement a suspended process needs:
/// a stale-looking link with NO stream armed is probed rather than torn down.
ResumeLinkAction resumeLinkAction(
  Duration sinceLastRx, {
  required bool liveStreamArmed,
}) {
  if (!isLinkStale(sinceLastRx, liveStreamArmed: liveStreamArmed)) {
    return ResumeLinkAction.trust;
  }
  return liveStreamArmed ? ResumeLinkAction.reconnect : ResumeLinkAction.probe;
}
