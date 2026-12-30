// What the phone asks the band to prompt it for (ENTER_HIGH_FREQ_SYNC).

/// Prompt interval the smart-wake window asks for. gen5 rejects <= 60.
const int kSmartWakePromptIntervalSeconds = 61;

/// How often a backgrounded iOS app asks the band to prompt it. Each
/// HIGH_FREQ_SYNC_PROMPT event is one BLE notification → one process wake →
/// one flash offload (`BleEngine._handleEventInfo`, `BackfillTrigger.strap`).
/// This replaces the 1 Hz realtime-HR stream that used to be held in
/// background purely to keep the process schedulable (~86,400 wakes/day).
/// Equal to [BackfillPolicy.periodicFloorSeconds] so the engine's periodic
/// timer and the prompt coalesce on `_lastBackfillAt` instead of doubling up.
///
/// ASSUMES: the band keeps the link up through this much phone-side silence
/// (no LINK_VALID is written while the process is suspended), and honours a
/// 900 s interval on gen4 (gen5 bounds are > 60 s and < 28800 s duration;
/// gen4 bounds are unknown — protocol `cmdEnterHighFreqSync`).
/// FALSIFIED BY: a band idle policy shorter than the interval, or a band
/// that rejects the interval.
/// WHEN WRONG: a dropped link is re-armed by the restore central and
/// reconnects on the next reachability event (still orders of magnitude
/// cheaper than 1 Hz); a rejected interval means no prompts, and background
/// sync falls back to BG tasks, restore wakes and foreground opens.
/// HOW TO CHECK: `HighFreq prompt received` roughly every 15 min in the
/// sync log with no `Connection dropped` between them.
const int kIosBackgroundPromptIntervalSeconds = 900;

/// Lease requested per ENTER_HIGH_FREQ_SYNC for the background prompt. Under
/// gen5's 28800 s ceiling. Renewed once past half-way by [BandPromptPolicy],
/// driven from the 25-min background tick in `AppState._runPeriodicBackfill`,
/// which fires on the first prompt wake after it falls due.
const Duration kIosBackgroundPromptLease = Duration(hours: 2);

/// Reason string the engine stores for a background lease; the policy uses
/// it to tell its own lease apart from a smart-wake one.
const String kIosBackgroundPromptReason = 'ios_background';

/// One requester's ask: program the band to prompt every [intervalSeconds]
/// for [duration]. [until] is what the engine keeps as `_highFreqUntil` and
/// compares to decide whether a re-apply is a no-op.
class BandPromptRequest {
  final int intervalSeconds;
  final Duration duration;
  final DateTime until;
  final String reason;

  const BandPromptRequest({
    required this.intervalSeconds,
    required this.duration,
    required this.until,
    required this.reason,
  });

  /// The smart-wake window's ask — the values `applyHighFreqWakeWindow` has
  /// always been called with.
  BandPromptRequest.smartWake({
    required DateTime target,
    required Duration lease,
    required String source,
  }) : this(
          intervalSeconds: kSmartWakePromptIntervalSeconds,
          duration: lease,
          until: target,
          reason: source,
        );

  /// The iOS background keep-alive's ask, leased from [now].
  BandPromptRequest.iosBackground(DateTime now)
      : this(
          intervalSeconds: kIosBackgroundPromptIntervalSeconds,
          duration: kIosBackgroundPromptLease,
          until: now.add(kIosBackgroundPromptLease),
          reason: kIosBackgroundPromptReason,
        );

  @override
  bool operator ==(Object other) =>
      other is BandPromptRequest &&
      other.intervalSeconds == intervalSeconds &&
      other.duration == duration &&
      other.until == until &&
      other.reason == reason;

  @override
  int get hashCode => Object.hash(intervalSeconds, duration, until, reason);

  @override
  String toString() =>
      'BandPromptRequest($reason every ${intervalSeconds}s until $until)';
}

/// Decides what the band is asked to prompt. Pure; the caller supplies the
/// smart-wake plan (already reduced to a request or null), whether the app
/// is backgrounded on iOS, and what the engine currently has applied.
class BandPromptPolicy {
  /// Priority: smart wake (61 s, its own lease) > iOS background keep-alive
  /// (900 s, 2 h) > nothing. A running background lease with more than half
  /// of it left is returned unchanged so the engine's "same reason + same
  /// until" guard skips the write; past half-way it is renewed from [now].
  static BandPromptRequest? plan({
    required BandPromptRequest? smartWake,
    required bool iosBackgrounded,
    required String? currentReason,
    required DateTime? currentUntil,
    required DateTime now,
  }) {
    if (smartWake != null) return smartWake;
    if (!iosBackgrounded) return null;
    if (currentReason == kIosBackgroundPromptReason &&
        currentUntil != null &&
        currentUntil.difference(now) > kIosBackgroundPromptLease ~/ 2) {
      return BandPromptRequest(
        intervalSeconds: kIosBackgroundPromptIntervalSeconds,
        duration: kIosBackgroundPromptLease,
        until: currentUntil,
        reason: kIosBackgroundPromptReason,
      );
    }
    return BandPromptRequest.iosBackground(now);
  }
}
