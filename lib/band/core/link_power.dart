// How fast the band link should run, and which battery readings are current.

/// How aggressively to run the Android GATT link right now.
///
/// Android exposes three connection-interval presets. `high` is ~11.25 ms with
/// zero slave latency — the phone's controller services ~89 connection events a
/// second, and the host is woken for every one that carries data.
enum LinkPriority { high, balanced, lowPower }

/// Battery poll cadence. The band's battery is a DISPLAY value that moves on the
/// order of hours; nothing in the sync path depends on it. It was being read on
/// every 30 s keep-alive tick — 2,880 radio round-trips a day for a number that
/// changes a few times.
const int kBatteryPollIntervalSeconds = 300;

/// The connection priority the link should be running at.
///
/// WHY THIS EXISTS (issue #200): the engine requested `high` once, at connect
/// setup, "for the drain" — and never stepped back down. Since the connection is
/// deliberately permanent (foreground service + START_STICKY + keep-alive
/// watchdog + CDM presence relaunch), that meant an ~11.25 ms interval held 24/7,
/// including all night with nothing to say. The app also steers users into a
/// battery-optimization exemption, so Doze never damps it either. That
/// configuration — not the timers the reporter suspected — is the dominant
/// drain.
///
/// The rule: pay for a fast interval only while something is actually consuming
/// the link.
///   • an offload in flight → `high` (throughput is the whole point),
///   • a live consumer in the foreground (workout, spot check, breathing) →
///     `high`; the 100 Hz streams need the bandwidth,
///   • foreground, idle → `balanced`,
///   • background with no live consumer → `lowPower`.
///
/// SAFETY: this changes throughput, never correctness. The drain is
/// commit-before-ACK and resumes from a durable cursor, so a slower interval can
/// only make an offload take longer — and an offload always raises the priority
/// back to `high` first. The one real constraint is the liveness fuse
/// ([kLivenessFuseSeconds]): whatever interval we sit at must still let the 1 Hz
/// notify or the keep-alive response arrive inside 120 s, which `lowPower`
/// (~500 ms interval) does with three orders of magnitude to spare.
LinkPriority desiredLinkPriority({
  required bool offloadActive,
  required bool background,
  required bool hasLiveConsumer,
}) {
  if (offloadActive) return LinkPriority.high;
  if (hasLiveConsumer && !background) return LinkPriority.high;
  return background ? LinkPriority.lowPower : LinkPriority.balanced;
}

/// Whether a decoded battery reading describes the band's CURRENT charge.
///
/// Two sources populate the same battery field. A GET_BATTERY_LEVEL response is
/// live by construction — it is answered on the spot and carries no timestamp.
/// A BATTERY_LEVEL event does carry one, and cannot be trusted without it: the
/// band re-serves its whole buffered event log on connect, so a first pair with
/// a long backlog delivers weeks of historical readings at speed. Applied
/// blind, they walk the live indicator through the band's entire battery
/// history before it settles. Same hazard the `charging` flag already guards
/// via [DeviceState.chargingTs].
class BatteryPolicy {
  /// How recent a BATTERY_LEVEL event must be to count as the current charge.
  /// The band emits one roughly every 8 minutes, so a half-hour window keeps
  /// every genuinely live event while rejecting a replayed backlog.
  static const int maxEventAgeSec = 1800;

  /// [tsEpoch] is the event's own strap-clock stamp, or null for a poll
  /// response. The window is symmetric on purpose: a strap RTC running ahead
  /// stamps an event in the FUTURE, and a one-sided age check never looks at
  /// that side — a future-dated replay would sail through and overwrite the
  /// live value. Beyond the window in either direction is a drifting or unset
  /// RTC, refused for the same reason [ClockPolicy] refuses one: with no
  /// accepted event the 30-second poll still owns the value.
  static bool acceptsEventReading(int? tsEpoch, int wallNow) {
    if (tsEpoch == null) return true;
    return (wallNow - tsEpoch).abs() <= maxEventAgeSec;
  }
}
