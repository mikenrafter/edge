import '../../models/sleep_headline.dart';
import '../personal_day_inputs.dart';
import '../personal_day_widgets.dart';
import '../personal_day.dart';
import '../../l10n/date_text.dart';
export '../../l10n/date_text.dart' show prettyDay, monthName, monthShortName, weekdayShortName;
import '../../data/sleep_edit_store.dart';
import 'dart:async';
import '../../data/home_snapshot_store.dart';
import '../read_prefetch.dart';
import '../skeleton/load_memory.dart';
import 'dart:math' as math;
import 'dart:ui' as ui show TextDirection;
import 'package:clock/clock.dart' as pc;
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:provider/provider.dart';
import '../../models/chart_point.dart';
export '../../models/chart_point.dart' show ChartPoint;
import '../../ai/briefing.dart'
    show Briefing, BriefingPeriod, BriefingStore, currentBriefingPeriod, resolveBriefingToShow;
import '../../compute/derive_perf.dart' show RenderLatency;
import '../../compute/findings.dart'
    show
        isRecentFindingDate,
        kReadinessEasyBelow,
        kReadinessGoodFrom,
        kReadinessRestBelow;
import '../../data/day_label.dart';
import '../../compute/onehz_pipeline.dart'
    show readinessInputShortfallNote, readinessUnstableBaselineNote;
import '../../data/db.dart';
import '../../data/journal_fields.dart' show formatMinuteOfDay;
import '../../data/local_repository.dart';
import '../../data/read_paused.dart';
import '../../sync/import_focus.dart';
import '../../l10n/app_localizations.dart';
import '../../l10n/presentation_text.dart';
import '../../l10n/display_text.dart';
import '../../l10n/decimal_text.dart';
import '../../state/locale_controller.dart';
import 'package:intl/intl.dart';
import 'package:openstrap_analytics/onehz.dart'
    show quietHrrMinDays, readinessCompositeMinBaseline;
import '../../models/metric.dart';
import '../../models/payloads.dart' show todayHeadlineOf;
import '../../notify/notification_prefs.dart' show NotificationPrefs;
import '../../gestures/gesture_failures.dart';
import '../../state/app_state.dart';
import '../../state/clock_format.dart' show formatClockOf;
import '../../state/prefs.dart';
import '../../state/units_controller.dart';
import '../../theme/theme_switcher.dart' show themedRoute;
import '../activity/day_strain.dart' show DayStrainDetail;
import '../profile/alarm.dart';
import '../profile/devices.dart';
import '../profile/profile.dart';
import '../profile/settings.dart' show MoreSettings;
import '../profile/wearable_numbers.dart';
import '../ui2.dart';
import '../pull_to_sync.dart';
import '../guides/help_entry.dart';
import '../why_row.dart';
import 'ai_briefing.dart' show AiBriefingScreen;
import 'coach.dart';
import 'detected_activities.dart';
import 'metric_detail.dart';
import 'natural_wake_card.dart';
import 'track_log.dart';
import 'snooze_card.dart';
import '../../alarm/snooze/snooze_controller.dart' show SnoozePhase;
import 'readiness_detail.dart';
import 'sleep_detail.dart';
import 'sleep_tab.dart';
import 'workout_screen.dart';
import 'health_screen.dart';
part 'home_ring_cache.dart';







// HOME — decision-oriented. "What matters today?"
//
// Three rings that decide the day — what the night gave back, what the day has
// cost, what the night was made of — three signals worth a glance under them,
// and the small set of things the app can honestly say are worth doing. The
// hard part is not the circles: readiness exists on 71 % of days and needs
// four prior nights before it exists at all, so what a ring does with nothing
// in it is the design. See [RingTrio]. No insight feed and no general
// health-observation card: those are OBSERVATION, and observation lives on
// Health. A home screen that also observes is a dashboard, and a dashboard is
// what this rebuild is replacing.
//
// ONE NAMED EXCEPTION, and it is deliberately not a crack in that rule: the
// illness watch in the first pressing row. It is not a feed and it cannot grow into one —
// exactly one detector may render here, it renders only when its own state is
// amber or red, and it is silent on every ordinary day. The reason it earns
// Home is timing rather than importance: the watch is at its most useful when
// it first goes amber, and amber has no notification, so before this the
// earliest signal the app produces could only be found by opening Health and
// scrolling. A signal that arrives too late to act on is not worth computing.
// If a second observation ever wants this slot, the answer is no — build the
// feed on Health where the others already live.
//
// This file also carries the plumbing every screen in this folder shares —
// navigation, the repo handle, and the three ways a value arrives from the
// data layer. They live here rather than in a fourth file because there are
// only three of them and they are read together.






// ═══════════════════ shared plumbing ═══════════════════

/// Page padding. The bottom inset clears the shell's floating nav.
const pad = kTabRootPad;

/// Select a domain root when the caller belongs to a shell. Both navigation
/// helpers use this gate; standalone screens keep their pushed fallback.
bool selectShellDestination(BuildContext c, Widget w) {
  final domain = switch (w) {
    HomeScreen() => ShellDomain.today,
    SleepDetail() || SleepTab() => ShellDomain.sleep,
    WorkoutScreen() => ShellDomain.activity,
    HealthScreen() => ShellDomain.health,
    _ => null,
  };
  final nav = ShellNavigation.maybeOf(c);
  if (domain != null && nav != null) {
    nav.selectDomain(domain, date: w is SleepDetail ? w.day : null);
    return true;
  }
  return false;
}

// Each source route owns its pending destination types until they return.
final _openDestinations = Expando<Set<Type>>();

/// Push a detail screen. Every drill-down in ui2 goes through here.
///
/// This was a raw `PageRouteBuilder` with its own fade+slide, which silently
/// killed the iOS edge-swipe-back on all ~20 screens it pushes — a
/// PageRouteBuilder has no interactive back-gesture machinery. The app's own
/// transition is registered in the theme instead (see page_transitions.dart),
/// so a plain route gets the fade-through on Android and the Cupertino slide
/// WITH swipe-back on iOS. [themedRoute] also keeps the pushed screen
/// re-colouring on an appearance change and names the route for Crashlytics.
///
/// Resolves with the route's result, or null when the destination was a shell
/// tab or a repeat tap was ignored.
Future<T?> go<T>(BuildContext c, Widget w) async {
  if (selectShellDestination(c, w)) return null;
  final navigator = Navigator.of(c);
  final source = ModalRoute.of(c) ?? navigator;
  final destinations = _openDestinations[source] ??= <Type>{};
  if (!destinations.add(w.runtimeType)) return null;
  try {
    final page = ShellNavigation.carry(c, w);
    return await navigator.push<T>(themedRoute<T>((_) => page,
      name: w.runtimeType.toString()));
  } finally {
    destinations.remove(w.runtimeType);
  }
}

/// The repo, or null when there is no AppState above us — which is the case in
/// every golden. A screen with no repo renders its absent states, which is
/// exactly what we want a golden to capture.
LocalRepository? repoOf(BuildContext c) {
  try {
    return c.read<AppState>().repo;
  } catch (_) {
    return null;
  }
}

/// Asks the background warmer for an artifact (`beats|<day>`, `circadian`):
/// what a screen with nothing stored does instead of computing in its build
/// path. The returned future completes when the warm has finished or been
/// dropped, and the revision has moved if it stored something. Null in a golden
/// (no AppState to ask).
Future<void> Function(String key)? warmRequesterOf(BuildContext c) {
  try {
    return c.read<AppState>().requestWarm;
  } catch (_) {
    return null;
  }
}

/// The user's unit system, or null in a golden. A screen that cannot reach it
/// renders what the store holds, which is metric.
UnitsController? unitsOf(BuildContext c) {
  try {
    return c.watch<UnitsController>();
  } catch (_) {
    return null;
  }
}

/// "72.4 kg" → `('72.4', 'kg')`. [UnitsController] owns every conversion and
/// hands back one string; this only puts the two halves in the two slots a
/// row has. Never convert in a screen.
(String, String) splitUnit(String s) {
  final i = s.lastIndexOf(' ');
  return i < 0 ? (s, '') : (s.substring(0, i), s.substring(i + 1));
}

/// The band-sync trigger, or null when there is no AppState above us. Every
/// "Sync the band" CTA in this folder goes through here — a call to action
/// with no action behind it is worse than no call to action.
VoidCallback? syncOf(BuildContext c) {
  try {
    final app = c.read<AppState>();
    return app.syncNow;
  } catch (_) {
    return null;
  }
}

/// The failed-gesture store, or null in a golden. The card
/// (gesture_failure_card.dart) listens to it itself, so Home only needs to reach it.
GestureFailureStore? gestureFailuresOf(BuildContext c) {
  try {
    return c.read<AppState>().gestureFailures;
  } catch (_) {
    return null;
  }
}

/// Whether the database had to be rebuilt to start this launch, or null in a
/// golden. Same shape as [repoOf] and [syncOf].
DbRebuild? dbRebuildOf(BuildContext c) {
  try {
    return c.read<AppState>().dbRebuild;
  } catch (_) {
    return null;
  }
}

/// The armed alarm and its state, or null when there is no AppState above us
/// (every golden). Read-only: Home never arms or re-arms anything.
(DateTime?, AlarmArmState)? alarmArmOfContext(BuildContext c) {
  try {
    return c.select<AppState, (DateTime?, AlarmArmState)>(alarmArmOf);
  } catch (_) {
    return null;
  }
}

/// Whether a live workout is open, or false in a golden. `select`, not
/// `watch`: AppState ticks at ~1 Hz while a session is live, and this screen
/// only cares about the bool flipping. The bare-day card branches on it — see
/// [workoutHoldCard].
bool workoutLiveOf(BuildContext c) {
  try {
    return c.select<AppState, bool>((a) => a.activeWorkout != null);
  } catch (_) {
    return false;
  }
}

/// Whether cycle tracking is on, or false in a golden. `select` for the same
/// reason as its neighbours.
bool cycleTrackingOf(BuildContext c) {
  try {
    return c.select<AppState, bool>((a) => a.cycleTrackingEnabled);
  } catch (_) {
    return false;
  }
}

/// Whether a derive job is running or about to (the backlog just landed and
/// today's numbers are being worked out), or false in a golden.
/// How far the data we hold actually reaches — the band's OWN clock on the
/// newest record BANKED, not when the BLE frame arrived and not when the app
/// last talked to the strap. Null in a golden and before any record exists.
///
/// `select`, like its neighbours: this rebuilds when the data edge moves, not
/// on AppState's ~1 Hz heartbeat.
DateTime? lastDataAtOf(BuildContext c) {
  try {
    return c.select<AppState, DateTime?>((a) => a.lastRecordAt);
  } catch (_) {
    return null;
  }
}

/// Records banked but their time untrusted (a never-set strap RTC) — distinct
/// from no data at all. Drives the "clock not set" variant of the sync line.
bool bandRecordTimeUnknownOf(BuildContext c) {
  try {
    return c.select<AppState, bool>((a) => a.bandRecordTimeUnknown);
  } catch (_) {
    return false;
  }
}

/// "Synced through 11:06" — the one line that answers "how far are we?".
///
/// It reads the BAND's clock, so it says how far the DATA reaches. That is a
/// different number from "last contact" and only this one is the question a
/// sync status has to answer: a connection that transfers nothing is not
/// progress, and a status built on contact time would report it as progress.
///
/// [todayId] is the `YYYY-MM-DD` the screen is ALREADY showing, not
/// `DateTime.now()`. A clock read during `build` decides "is this today?" once
/// and then goes stale — sitting on Home across midnight with no new record,
/// last night's 23:50 would keep rendering as a bare "23:50" and read as
/// tonight. Keying off the rendered day cannot contradict the date line
/// directly above it, whatever the hour. Null (no day on screen yet) ⇒ always
/// dated, which is the honest answer when we do not know what "today" is.
///
/// Bare clock time for the day on screen, the full "Fri 4 Sep, 07:12"
/// otherwise — a lone "07:12" against a strap not worn since Friday is the
/// most misleading thing this line could say.
String syncedThroughLabel(DateTime? at, String? todayId,
    [AppLocalizations? l, bool timeUnknown = false]) {
  final when = _throughWhen(at, todayId, l);
  if (when == null) {
    return timeUnknown
        ? (l?.homeSyncedTimeUnknown ?? 'Band data, clock not set')
        : (l?.homeSyncedNever ?? 'No band data yet');
  }
  return l?.homeSyncedThrough(when) ?? 'Synced through $when';
}

/// "Through 11:06": the same fact in less width, for a header line that has
/// other things to carry. Only the lead word goes; the time never does.
String syncedThroughShortLabel(DateTime? at, String? todayId,
    [AppLocalizations? l, bool timeUnknown = false]) {
  final when = _throughWhen(at, todayId, l);
  if (when == null) return syncedThroughLabel(at, todayId, l, timeUnknown);
  return 'Through $when';
}

/// The time part of [syncedThroughLabel]; null when no record exists.
String? _throughWhen(DateTime? at, String? todayId, AppLocalizations? l) {
  if (at == null) return null;
  final today = todayId == null ? null : DateTime.tryParse(todayId);
  final isToday = today != null &&
      at.year == today.year &&
      at.month == today.month &&
      at.day == today.day;
  // The user's 12/24-hour choice, the same clock every other time uses.
  return isToday ? formatClockOf(at) : formatDayTime(at, l);
}

/// The band's battery, straight off the same [DeviceState] devices.dart
/// already reads (`app.device.batteryPct`/`.charging`) — never a second poll.
/// Null when unpaired or the strap hasn't reported a level yet, which this
/// deliberately renders as nothing rather than a placeholder.
(double, bool)? deviceBatteryOf(BuildContext c) {
  try {
    return c.select<AppState, (double, bool)?>((a) {
      final pct = a.device.batteryPct;
      final charging = a.device.charging;
      // Both or neither — a known level with an unknown charging state must
      // not fall back to `false`, which would draw a plain (or worse, red)
      // icon over a charging state we simply haven't heard yet.
      return (pct == null || charging == null) ? null : (pct, charging);
    });
  } catch (_) {
    return null;
  }
}

/// Draining, not charging, at or under the same default the low-battery
/// notification uses ([NotificationPrefs.batteryPctDefault]) — this reads the
/// shared constant rather than the user's live pref, since a color hint on
/// Home is not worth an async prefs read on every build.
bool lowBattery(double pct, bool charging) =>
    // Strict `<`, matching device_alerts.dart's own `fireLow` comparison —
    // the color hint should agree with the alert at the boundary, not just
    // near it.
    !charging && pct < NotificationPrefs.batteryPctDefault;

/// Whether the band link is up, read off the same [DeviceState] the rest of
/// the app uses. Null when there is no AppState above (a golden).
bool? deviceConnectedOf(BuildContext c) {
  try {
    return c.select<AppState, bool>((a) => a.isConnected);
  } catch (_) {
    return null;
  }
}

/// "59% · Connected" with a battery glyph, under the sync line. Connection is
/// said here and only here; the sync line above carries data recency and time.
/// Mirrors devices.dart's `SourceRow` battery chip (same icon swap, same 13px
/// size). The reading is the strap's last report, so it is shown only while
/// connected; with no level yet (or no link) it is the connection alone, never
/// a placeholder. Null with no AppState above.
/// The Natural Wake "I'm up" card and its following gap; neither takes space
/// while idle. Null with no AppState above (a golden).
Widget? _naturalWakeCard(BuildContext c) {
  try {
    final app = c.read<AppState>();
    final wake = app.wake;
    return ListenableBuilder(
      listenable: Listenable.merge([wake, wake.naturalBuzzing, app.snooze.status]),
      builder: (c, _) => ((wake.naturalBuzzing.value || wake.awaitingWakeEpoch != null) &&
          app.snooze.status.value.phase != SnoozePhase.snoozed &&
          app.snooze.status.value.phase != SnoozePhase.reAlarming)
          ? Padding(
              padding: const EdgeInsets.only(bottom: S.x3),
              child: KeyedSubtree(
                key: const ValueKey('card:wake'),
                child: NaturalWakeBuzzingCard(wake: wake),
              ),
            )
          : const SizedBox.shrink(),
    );
  } on ProviderNotFoundException {
    return null;
  }
}

Widget? connectionLine(BuildContext c, [AppLocalizations? l]) {
  final connected = deviceConnectedOf(c);
  if (connected == null) return null;
  final battery = connected ? deviceBatteryOf(c) : null;
  final p = P.of(c);
  final color = battery != null && lowBattery(battery.$1, battery.$2)
      ? p.on(C.red)
      : p.ink3;
  final state = connected
      ? (l?.devicesConnected ?? 'Connected')
      : (l?.devicesNotConnected ?? 'Not connected');
  return Row(mainAxisSize: MainAxisSize.min, children: [
    if (battery != null) ...[
      Icon(battery.$2 ? LucideIcons.batteryCharging : LucideIcons.battery,
          size: 13, color: color),
      const SizedBox(width: 3),
    ],
    Flexible(
      child: Text(
        battery == null ? state : '${battery.$1.round()}% · $state',
        style: F.cap.copyWith(color: color),
      ),
    ),
  ]);
}

/// The rows under the sync row (the app-wide [StatusLine] with Home's sync
/// actions): just the connection line. The avatar is in the title row.
List<Widget> homeHeaderRows(BuildContext c, {AppLocalizations? l}) {
  return [
    // The connection and battery live on AppState.device, independent of
    // HomeData — a load failure or first run must not hide them too. A
    // start-aligned Column, so the line keeps its identity when the day lands.
    if (connectionLine(c, l) case final conn?) ...[
      const SizedBox(height: 2),
      Column(crossAxisAlignment: CrossAxisAlignment.start, children: [conn]),
    ],
  ];
}

/// The profile button in the title row. While a sync runs it gives way to a
/// spinner: same slot, same 40 pt size, same on-colour, so the title row never
/// changes shape and the sync row is left to the status text. Present in every
/// Home state, including before the first read lands.
Widget _homeAvatar(BuildContext c, AppLocalizations? l) {
  final p = P.of(c);
  return syncBusyOf(c)
      ? Pressable(
          semanticLabel:
              '${l?.homeProfileSettings ?? 'Profile and settings'}, syncing',
          onTap: () => go(c, const MoreSettings()),
          child: Container(
            width: 40,
            height: 40,
            decoration:
                BoxDecoration(shape: BoxShape.circle, color: p.fill(C.domHome)),
            child: Center(child: syncBusyMark(p.inkOnFill)),
          ),
        )
      : const ProfileAvatar(accent: C.domHome);
}

/// Whether a sync is running, from the same presentation state the sync line
/// reads. False with no AppState above (a golden).
bool syncBusyOf(BuildContext c) {
  try {
    return c.select<AppState, bool>((a) => a.syncPresentation.busy);
  } catch (_) {
    return false;
  }
}

/// The next armed alarm, or null with none held (or in a golden). May be an
/// instant already past — the sleep ring ignores those.
DateTime? nextAlarmOf(BuildContext c) {
  try {
    final e = c.select<AppState, int?>((a) => a.alarmEpoch);
    return e == null ? null : DateTime.fromMillisecondsSinceEpoch(e * 1000);
  } catch (_) {
    return null;
  }
}

/// The saved expected sleep schedule, or null with none saved (or in a golden).
ExpectedSleepSchedule? sleepScheduleOf(BuildContext c) {
  try {
    return c.select<AppState, ExpectedSleepSchedule?>(
        (a) => a.sleepOperations.schedule);
  } catch (_) {
    return null;
  }
}

bool derivingOf(BuildContext c) {
  try {
    return c.select<AppState, bool>((a) => a.deriving || a.derivePending);
  } catch (_) {
    return false;
  }
}

/// Read a metric envelope. `_scalarMetric` writes the literal string `'—'` for
/// an absent value, so this must never be replaced by `map['value'] as num`.
Metric metricOf(Object? raw) => Metric.parse(raw);

/// WHICH SENSOR counted the steps, in the two words a card has room for — or
/// null when nothing counted (and on days derived before the ladder existed,
/// whose envelopes name no sensor).
///
/// Read off `inputs_used`, which names the sensor rather than the table the
/// count was stored in. The strap's 100 Hz pedometer and its on-chip counter
/// are BOTH "Strap" here: they are genuinely different measurements, but that
/// difference is a density-3 fact and it is spelled out on Nerd stats. What
/// this must never blur is strap versus phone — a card that lets the phone's
/// count read as the wrist's, or the other way round, defeats the whole point
/// of resolving the day per window.
String? stepSensorLabel(Metric m, [AppLocalizations? l]) {
  final used = m.inputsUsed;
  final strap = used.contains('band_pedometer_100hz') ||
      used.contains('band_step_counter');
  final phone = used.contains('phone_pedometer');
  if (strap && phone) return l?.homeStepSensorStrapPhone ?? 'Strap + phone';
  if (strap) return l?.homeStepSensorStrap ?? 'Strap';
  if (phone) return l?.homeStepSensorPhone ?? 'Phone';
  return null;
}

/// The inner object of an envelope whose `value` is a MAP, not a number —
/// every cross-day metric is one of these (`regularity.value.sri`,
/// `sleep_coach.need.value.need_sec`). `Metric.parse` reads those as absent,
/// because a map is not a num, so the object has to come out by hand.
Map<String, dynamic>? envValue(Object? raw) {
  if (raw is! Map) return null;
  final v = raw['value'];
  return v is Map ? v.cast<String, dynamic>() : null;
}

/// The night the overnight block in a `getToday()` result actually came from,
/// when that is NOT today's — otherwise null.
///
/// `getToday` holds the last scored night over until today's settles, which is
/// every morning before the first sync and the whole of any gap after one.
/// Readiness, sleep, resting HR, HRV and skin temperature then all describe
/// that night while steps and active energy describe today.
///
/// WHAT THIS IS STILL FOR, now that no screen prints its numbers as today's
/// (see [overnightMetric]): naming WHICH NIGHT, and opening it. A screen that
/// is explicitly about a dated night — Sleep, with a day stepper over it —
/// wants this, because the night it should open is the last one that scored,
/// not a calendar day with no sleep in it. Every screen resolves that night
/// HERE so Home, Readiness, Sleep and Health cannot each answer "which night?"
/// differently.
String? heldOverNightOf(Map<String, dynamic> today) {
  final st = today['status'];
  if (st is! Map) return null;
  return st['showing_prior_overnight'] == true
      ? st['overnight_day']?.toString()
      : null;
}

/// Why today has no overnight figures, or null when it has its own.
///
/// Two absences that are not interchangeable, both read straight off
/// `status.overnight_state`:
///
///   * `building` — today's records HAVE reached the app and the night has not
///     finished being worked out. It resolves on its own and there is nothing
///     to ask anyone to do.
///   * anything else — nothing from last night has arrived. Syncing is the
///     thing that changes it.
///
/// Prose, not a `key:arg` token, so `whyFromNote` passes it through as the
/// sentence it already is.
String? staleOvernightNote(Map<String, dynamic> today, [AppLocalizations? l]) {
  if (heldOverNightOf(today) == null) return null;
  final st = today['status'];
  return (st is Map ? st['overnight_state']?.toString() : null) == 'building'
      ? l?.homeOvernightBuilding ?? 'Last night is still being worked out.'
      : l?.homeOvernightNothingYet ??
          'Nothing from last night has reached the app yet.';
}

/// An overnight envelope, REFUSED when the night behind it is not today's.
///
/// This reverses a decision that was made deliberately and was wrong on a
/// phone. `getToday` serves the last scored night whenever today's has not
/// settled, and the old argument for printing it was that the number is real
/// and the most recent one there is, so naming its night is enough. It is not:
/// a figure in the today slot is read as today's before anything under it is,
/// so a morning the strap was never worn showed last week's sleep as this
/// morning's, and the caption saying otherwise sat below three rings nobody
/// reads past. A stale number is a worse answer than an honest gap.
///
/// So the numbers stop here and the reason travels in their place. The night
/// itself is not lost — [heldOverNightOf] still names it, and the screens that
/// are ABOUT a dated night still open it.
Metric overnightMetric(Map<String, dynamic> today, Object? raw,
    [AppLocalizations? l]) {
  final why = staleOvernightNote(today, l);
  return why == null ? metricOf(raw) : Metric(note: why);
}

/// A scalar lifted out of an object-valued envelope, wearing that envelope's
/// honesty (tier, confidence, note) so `StatusCard.forMetric` still works on
/// it.
Metric envMetric(Object? raw, num? scalar, {String? unit}) {
  final m = raw is Map ? raw.cast<String, dynamic>() : const <String, dynamic>{};
  final env = Metric.parse({...m, 'value': scalar});
  return scalar == null && env.note == null
      ? Metric(unit: unit, note: m['note']?.toString())
      : Metric(
          value: scalar,
          unit: unit ?? env.unit,
          confidence: env.confidence,
          tier: env.tier,
          inputsUsed: env.inputsUsed,
          note: env.note,
        );
}

/// A `[{t, v}]` point list from `getChart`, timestamps INTACT.
///
/// [seriesOf] drops `t`, and everything downstream then labelled its x axis off
/// the ARRAY INDEX — `'Today'`, `'N days ago'`, weekday letters. `metric_series`
/// stores one row per DERIVED day, not one per calendar day, so after a sync gap
/// the newest stored point is days old and was still being called "Today".
/// Anything that draws a dated axis reads this.
///
/// A point keeps its `from_older_version` (and `older_version_reason`, when the
/// payload has one): the flag is read off the same map as the value.
List<ChartPoint> pointsOf(Object? chart) {
  final pts = chart is Map ? chart['points'] : null;
  if (pts is! List) return const [];
  return [
    for (final e in pts)
      if (e is Map && e['v'] is num && e['t'] is num)
        ChartPoint(
          t: (e['t'] as num).round(),
          v: (e['v'] as num).toDouble(),
          olderVersion: e['from_older_version'] is num
              ? (e['from_older_version'] as num).toInt()
              : null,
          olderReason: e['older_version_reason']?.toString(),
        ),
  ];
}

/// The bare values of a point list, for statistics — a mean, a last reading,
/// an [AxisSpec]. NEVER for a painter: a compacted list is the bug, because it
/// lets 22 stored days masquerade as 30 continuous ones.
List<double> valuesOf(List<ChartPoint> pts) => [for (final p in pts) p.v];

/// [pts] laid out DENSE: one slot per calendar day, [days] slots long, ending
/// today. A day `metric_series` has no row for is `null`, which the painter
/// draws as a break rather than joining across.
///
/// This is the shape every chart in this app takes. `metric_series` gets a row
/// only on a day that derives, so the stored list is already compacted: after a
/// four-day sync gap the newest point sat at the right-hand edge under the
/// label "Today", and the line ran straight through the missing week as though
/// it had been measured.
List<double?> denseDays(List<ChartPoint> pts, int days, {DateTime? asOf}) =>
    [for (final p in denseChartPoints(pts, days, asOf: asOf)) p?.v];

/// The point behind each [denseDays] slot, flag included: a slot's value and
/// its provenance are one object, so they cannot be read from different days.
List<ChartPoint?> denseChartPoints(List<ChartPoint> pts, int days,
    {DateTime? asOf}) {
  final out = List<ChartPoint?>.filled(days, null);
  for (final p in pts) {
    final behind = asOf == null
        ? daysBehind(p.t)
        : calendarDaysBetween(
            DateTime.fromMillisecondsSinceEpoch(p.t * 1000), asOf);
    if (behind == null || behind < 0 || behind >= days) continue;
    out[days - 1 - behind] = p;
  }
  return out;
}

/// Per-slot older version, the same slots as [denseDays]; null where the slot
/// is a current value or a gap.
List<int?> denseOlderVersions(List<ChartPoint> pts, int days) =>
    [for (final p in denseChartPoints(pts, days)) p?.olderVersion];

/// A `[{t, v}]` point list from `getChart` as a plain series.
///
/// Values only — the caller cannot tell WHEN any of them was recorded. Use
/// [pointsOf] for anything that labels, spans or dates the series; this is for
/// sparklines, which claim nothing about time.
List<double> seriesOf(Object? chart) => valuesOf(pointsOf(chart));

/// An x-axis label for a stored point: [todayWord] when the point really is
/// today's, otherwise "N days ago" counted from the point's OWN date.
///
/// The same vocabulary the axes already spoke. What changed is where N comes
/// from: it used to be the point's position in the array, and `metric_series`
/// holds one row per DERIVED day, so a thirty-point series can span two months
/// and both its edges were labelled as though it spanned thirty days.
String axisDay(int? epochSec,
    {String todayWord = 'Today', String unitWord = 'days'}) {
  final behind = daysBehind(epochSec);
  if (behind == null) return '';
  if (behind <= 0) return todayWord;
  // "1 days ago" read as a typo on the card that says "as of ...". The words
  // passed in are English plurals ("days", "nights"), so one drops the s.
  final unit = behind == 1 && unitWord.endsWith('s')
      ? unitWord.substring(0, unitWord.length - 1)
      : unitWord;
  return '$behind $unit ago';
}

/// Whole calendar days between a stored point and today, or null when there is
/// no point. Anything above zero means the number drawn is not today's, and a
/// card that presents it as today's has to say so.
int? daysBehind(int? epochSec) {
  if (epochSec == null) return null;
  return calendarDaysBetween(
      DateTime.fromMillisecondsSinceEpoch(epochSec * 1000), pc.clock.now());
}

/// The withheld-rollup reason inside a `getInsights()` result, or null when the
/// result is real (or simply empty).
Map<String, dynamic>? staleReasonOf(Map<String, dynamic> insights) =>
    insights['stale'] is Map
        ? (insights['stale'] as Map).cast<String, dynamic>()
        : null;

/// The cross-day rollup was WITHHELD: `getInsights` returned the reason it
/// refused instead of the numbers (`LocalRepositoryImpl.crossDayStaleReason`).
///
/// Every screen that reads the rollup renders this rather than quietly showing
/// nothing — "you have no drivers yet" and "we have drivers we will not stand
/// behind" are different states, and the cold-start copy is a wrong answer to
/// the second one.
/// The database could not be opened on this launch and was rebuilt.
///
/// This is the loudest thing this screen can say, and it should be: the old
/// file is parked on disk and only what `salvaged` lists came back. A rebuild
/// the user never hears about is indistinguishable from their data quietly
/// vanishing — which is the one thing a local-first app must never do.
///
/// The counts are stated per table rather than summed. "1,204 rows recovered"
/// reads as reassurance; "nutrition 0" is the sentence that actually tells
/// someone their food log is gone.
StatusCard? dbRebuiltCard(DbRebuild? r, [AppLocalizations? l]) {
  if (r == null) return null;
  final saved = r.salvaged.entries.where((e) => e.value > 0).toList()
    ..sort((a, b) => b.value.compareTo(a.value));
  final lost = r.salvaged.entries.where((e) => e.value == 0).toList();
  final savedList = saved.map((e) => '${e.key} ${thousands(e.value)}').join(' · ');
  final lostList = lost.map((e) => e.key).join(' · ');
  return StatusCard(
    l?.homeDbRebuiltTitle ?? 'Your database was rebuilt',
    '${r.cause}\n\n'
        '${saved.isEmpty ? (l?.homeDbRebuiltNothingRecovered ?? 'Nothing could be read back.') : (l?.homeDbRebuiltRecovered(savedList) ?? 'Recovered: $savedList.')}'
        '${lost.isEmpty ? '' : ' ${l?.homeDbRebuiltEmpty(lostList) ?? 'Empty: $lostList.'}'}'
        '\n\n${l?.homeDbRebuiltKept(r.quarantinePath) ?? 'The original file is kept at ${r.quarantinePath} — nothing was deleted.'}',
    icon: LucideIcons.databaseBackup,
  );
}

/// The bare day during a live workout — missing COMPUTE, not data. A live
/// session holds derivation (`DeriveScheduler.setWorkoutActive`), so nothing
/// lands in `day_result` until it ends: the band keeps recording, the sync
/// keeps landing records, and "Sync the band" is a false answer — the sync
/// completes and changes nothing on this screen. The true remedy is finishing
/// the session, and its bar is pinned right below this card, so the card
/// points there rather than duplicating the door.
StatusCard workoutHoldCard([AppLocalizations? l]) => StatusCard(
      l?.homeWorkoutHoldTitle ?? 'A workout is still running',
      l?.homeWorkoutHoldBody ??
          'Today fills in when you finish the workout.',
      icon: LucideIcons.timer,
    );

StatusCard? staleInsightsCard(
    Map<String, dynamic>? reason, VoidCallback? onSync, [AppLocalizations? l]) {
  final s = reason;
  if (s == null) return null;
  final built = s['built_for_day']?.toString();
  return StatusCard(
    l?.homeInsightsRebuildingTitle ?? 'Updating your trends',
    switch (s['kind']) {
      'algo_version' => l?.homeInsightsRebuildingAlgoVersion ??
          'Updating after the latest app update.',
      'stale' => built == null || built.isEmpty
          ? (l?.homeInsightsStaleOverWeek ??
              'Your trends were last updated over a week ago. Sync the band to bring them up to date.')
          : (l?.homeInsightsStaleOnDay(prettyDay(built, l)) ??
              'Your trends were last updated on ${prettyDay(built, l)}. Sync the band to bring them up to date.'),
      _ => l?.homeInsightsNoVersionStamp ?? 'Your trends are being updated. This takes a minute after a sync.',
    },
    fix: onSync == null ? '' : (l?.homeSyncBand ?? 'Sync the band'),
    icon: LucideIcons.refreshCw,
    onFix: onSync,
  );
}

// ── formatting ──

String hm(num? minutes) {
  if (minutes == null) return '';
  final m = minutes.round();
  final l = lookupAppLocalizations(
    Locale(LocaleController.displayLanguageCode),
  );
  return m < 60
      ? l.supplementMinutesValue('$m')
      : l.supplementHoursMinutesValue(
          '${m ~/ 60}',
          (m % 60).toString().padLeft(2, '0'),
        );
}

/// Binds a run so it cannot wrap internally, in any script. A duration like
/// "2 Std. 34 Min." is one reading; left breakable, a range value such as a
/// sleep stage ("1 Std. 34 Min.-2 Std. 54 Min.") dropped a lone "Min." onto its
/// own line. A word joiner (U+2060) between every character forbids a break at
/// each boundary — including the spaceless ones in CJK units like "分钟", which
/// an ASCII-space guard could not reach (#757). Zero-width, so the text renders
/// unchanged; the dash joining two durations is left un-glued and stays the one
/// place a range may wrap.
String nbsp(String s) => s.runes.map(String.fromCharCode).join('\u2060');

String _compactHm(num? minutes, AppLocalizations? l) {
  if (minutes == null) return '';
  final value = minutes.round();
  return value % 60 == 0
      ? l?.supplementHoursValue('${value ~/ 60}') ?? '${value ~/ 60}h'
      : hm(value);
}

String thousands(num? v) => v == null
    ? ''
    : NumberFormat.decimalPattern(
        LocaleController.displayLanguageCode,
      ).format(v.round());

/// A metric value at the precision its unit actually carries.
///
/// ONE rule, so the same reading is not `71.6` on the detail screen and `72`
/// on the card that links to it. A tenth of a bpm on a nocturnal minimum — or
/// of a millisecond on beat timing recovered from 1 Hz records — is precision
/// the measurement does not have, and a number printing more digits than it
/// knows reads as a more careful measurement than it is. Unitless scores keep
/// a decimal only while they are small enough for one to mean something.
String metricValue(String unit, num? value) {
  if (value == null) return '';
  final v = value.toDouble();
  switch (unit) {
    case 'min':
      return hm(v);
    case 'steps':
    case 'kcal':
      return thousands(v);
    case 'bpm':
    case 'ms':
    case '%':
      return v.round().toString();
    case 'br/min':
    case '°':
      return displayFixed(v, 1);
  }
  if (v.abs() >= 100) return v.round().toString();
  if (v.abs() >= 10) return displayFixed(v, v == v.roundToDouble() ? 0 : 1);
  return displayFixed(v, 1);
}

/// The unit to print BESIDE [metricValue]'s output, which is empty when the
/// format already carries it: `metricValue('min', 443)` is "7h 23m", and a
/// `min` label next to that reads "7h 23m min".
String unitBeside(String unit) => unit == 'min'
    ? ''
    : localizedText(
        lookupAppLocalizations(Locale(LocaleController.displayLanguageCode)),
        unit,
      );

/// Minute-of-day → "10:40 PM".
///
/// ONE clock format in the app. This used to render 24-hour while Wellness
/// rendered the same field 12-hour, so a target bedtime read `22:40` on Home
/// and `10:40 PM` two screens away. Both now go through the journal layer's
/// [formatMinuteOfDay], which follows the user's 12/24-hour choice
/// (`state/clock_format.dart`).
String clock(num? minOfDay) =>
    minOfDay == null ? '' : formatMinuteOfDay(minOfDay.round());

/// Epoch seconds → "11:08 PM" / "23:08" in the device zone.
String clockOfTs(num? ts) {
  if (ts == null) return '';
  return formatClockOf(DateTime.fromMillisecondsSinceEpoch(ts.round() * 1000));
}

/// The readiness band. `readiness_glassbox` carries no label of its own, so the
/// banding is ours and lives in one place — this one.
///
/// [tier] is that same banding in a form the native surfaces can read.
/// `WidgetService.push` publishes it as `readiness_tier` (and [label] as
/// `readiness_band`) so the widget, the Watch and Siri paint it in their own
/// palettes instead of each keeping a private copy of the cut-offs. They did,
/// and a 65 rendered green on the phone, orange on the widget and yellow on
/// the wrist. -1 = not scored.
///
/// THE CUT-OFFS ARE THE SCORE'S OWN QUANTILES, NOT ROUND NUMBERS (issue #250).
/// `readinessComposite` is `100 / (1 + exp(-z̄))` with no scale parameter, and
/// z̄ is a weight-renormalised mean of per-input robust z's — each ~N(0,1)
/// against that person's OWN baseline. So the score is a percentile of self
/// whose CENTRE IS 50 BY CONSTRUCTION: a night exactly at personal median
/// scores 50, and the old 40/60/80 bands filed that median night under "Take it
/// easy". Roughly a quarter of all nights fell under "Rest today" and 1.7 %
/// could ever reach "Good to go" — it needed every input ~1.4 SD above median
/// at once. A warning that fires on the typical night is not a warning.
///
/// z̄'s own SD is NOT 1: averaging the disclosed weights (.40/.30/.20/.10,
/// renormalised over present inputs) gives σ ≈ 0.55-0.60 if the inputs were
/// independent, ~0.70 at the positive correlation HRV/RHR/RR actually have.
/// σ ≈ 0.65 is the middle of that, and the cut-offs below are its quantiles:
///
///   score = 100 / (1 + exp(-0.65 · Φ⁻¹(p)))
///     p=.05 → 26   p=.20 → 37   p=.75 → 61
///
/// (`kReadinessRestBelow` / `kReadinessEasyBelow` / `kReadinessGoodFrom` in
/// findings.dart, shared with the push and the log), which lands 5 % of nights
/// on "Rest today", 15 % on "Take it easy", 55 % on "Steady" and 25 % on
/// "Good to go". The median night is now the neutral band,
/// which is the whole point. Under the old cut-offs the same distribution read
/// 27 / 47 / 25 / 2.
///
/// σ is the one soft number here — it is a property of how correlated a given
/// person's four inputs are, and it moves with how many of them are present.
/// Re-derive it from a real `metric_series` readiness distribution when there
/// is one long enough to measure; do not nudge the cut-offs by feel.
({String label, Color color, int tier}) readinessBand(num? v,
    [AppLocalizations? l]) {
  if (v == null) {
    return (label: l?.homeReadinessNotScored ?? 'Not scored', color: C.n400, tier: -1);
  }
  if (v >= kReadinessGoodFrom) {
    return (label: l?.homeReadinessGoodToGo ?? 'Good to go', color: C.green, tier: 3);
  }
  if (v >= kReadinessEasyBelow) {
    return (label: l?.homeReadinessSteady ?? 'Steady', color: C.green, tier: 2);
  }
  if (v >= kReadinessRestBelow) {
    return (label: l?.homeReadinessTakeItEasy ?? 'Take it easy', color: C.orange, tier: 1);
  }
  return (label: l?.homeReadinessRestToday ?? 'Rest today', color: C.red, tier: 0);
}

/// Glass-box driver keys are the pipeline's own short names.
const driverLabels = {
  'hrv': 'HRV',
  'rhr': 'Resting heart rate',
  'resp': 'Breathing rate',
  'temp': 'Skin temperature',
};

/// A pipeline key the map does not cover is HUMANISED, never printed raw. The
/// glass-box emits whatever inputs the composite used, so a new one used to
/// surface on Home as `resp_rate_slope`.
String driverLabel(Object? key, [AppLocalizations? l]) {
  final k = key?.toString() ?? '';
  final known = switch (k) {
    'hrv' => l?.homeDriverHrv ?? driverLabels['hrv'],
    'rhr' => l?.homeDriverRhr ?? driverLabels['rhr'],
    'resp' => l?.homeDriverResp ?? driverLabels['resp'],
    'temp' => l?.homeDriverTemp ?? driverLabels['temp'],
    _ => null,
  };
  if (known != null) return known;
  if (k.isEmpty) return '';
  final words = k.replaceAll('_', ' ').trim();
  return words.isEmpty
      ? ''
      : '${words[0].toUpperCase()}${words.substring(1)}';
}

/// The three rings, and what each one does when its metric is not there.
///
/// A ring is a shape that always renders, and this data frequently is not
/// there: readiness exists on 71 % of days and needs four prior nights before
/// it exists at all. So the absent states ARE the design here rather than an
/// error branch bolted onto three pretty circles. Each ring has four:
///
///   * MEASURED — an arc, the number, and what the number is out of.
///   * CALIBRATING — a muted arc at nights-banked over nights-needed, with the
///     count under it. Visibly progress towards a real ring; an arc at zero
///     would read as a bad score, which is the lie this exists to avoid. It is
///     drawn only for a `need_baseline` note, the one absence that IS progress.
///   * MEASURED, UNSCALED — sleep with no computed need behind it. The number
///     is real and the fraction is not known, so the track draws empty and the
///     line under it says there is no target yet. Filling it against the
///     hardcoded 480 would be inventing the user's sleep need.
///   * ABSENT — the track alone, the absence in words where the number goes,
///     and the PIPELINE'S OWN reason on a row under the trio which is also the
///     door into the screen that can say more. Three [StatusCard]s is not a
///     home screen; a ring with nothing in it and no reason is worse than one.
///
/// Every ring opens something: recovery → [ReadinessDetail], strain →
/// [DayStrainDetail], sleep → [SleepDetail].
class RingTrio extends StatelessWidget {
  final HomeData d;
  final bool pending, cacheFresh, failed;
  final String? cacheDay;

  /// Push the ring's own screen. Null in a gallery, where there is no navigator
  /// worth pushing onto.
  final void Function(HomeRingKind)? onOpen;

  /// The instant the sleep ring measures an unslept night's estimate from.
  /// Injected by tests; production reads `clock.now()`.
  final DateTime? now;
  final DateTime? since;
  final DateTime? readAt;
  /// Non-null while results are held stale (a hold AND newer recordings than
  /// the result covers): the old line's explanation. Draws the arc, makes the
  /// caption tappable.
  final String? holdText;

  /// What the help strip says instead of the default (the gaps' reasons, then
  /// the "Why?" footer, then the recovery update). The screen sets it for the
  /// states only it knows: first week, loading, calculating, failed.
  final RingHelp? help;

  const RingTrio(
      {super.key,
      required this.d,
      this.pending = false,
      this.failed = false,
      this.cacheFresh = true,
      this.cacheDay,
      this.onOpen,
      this.now,
      this.since,
      this.readAt,
      this.holdText,
      this.help});

  /// Whether ANY of the three has something to draw. When none do, the screen
  /// owes the user one written absence, not three empty circles.
  static bool has(HomeData d, {DateTime? now}) {
    final at = now ?? pc.clock.now();
    return HomeRingKind.values.any((k) => _ringOf(k, d, null, at).why == null);
  }

  /// Whether the sleep ring can estimate tonight's sleep, and so has something
  /// to draw even when nothing else on the day does.
  static bool hasSleepEstimate(HomeData d, {DateTime? now}) =>
      _ringOf(HomeRingKind.sleep, d, null, now ?? pc.clock.now()).estimated;

  @override
  Widget build(BuildContext c) {
    final l = AppLocalizations.of(c);
    final at = now ?? pc.clock.now();
    final locale = l?.localeName ?? Localizations.localeOf(c).toString();
    final cache = cacheDay == null || cacheFresh ? null : HomeRingDetailCache.local.read(cacheDay!, locale);
    if (cacheFresh && cacheDay != null) HomeRingDetailCache.local.record(cacheDay!, locale, d, help, readAt: readAt);
    // Cache supplies the pending layout template, never an exposed ring score:
    // PendingContent suppresses these data leaves until the current read lands.
    final shape = pending && cache != null ? cache.data : d;
    final rings = [for (final k in HomeRingKind.values) _ringOf(k, shape, l, at)];
    final detail = cache?.data ?? d;
    final detailRings = [for (final k in HomeRingKind.values) _ringOf(k, detail, l, at)];
    final gaps = detailRings.where((r) => r.why != null).toList();
    final observation = _HomeScreenState._bodyWatch(c, detail, todayLabel(at));
    final pressing = pressingRings(detail, now: at).take(observation == null ? 2 : 1).toList();
    final older = detail.strain.fromOlderVersion;
    // The shared "Updated 8:12 · 62 → 58" line (Readiness detail and Health print
    // it too): a changed number is explained, as a neutral row.
    final note = recoveryUpdatedLine(detail.readinessUpdate, l);
    // THERE IS NO "THESE TWO ARE FROM SATURDAY" LINE ANY MORE, and there is
    // nothing left for one to explain. Recovery and sleep used to be served
    // from the last scored night whenever today's had not settled, and this
    // card carried one sentence naming that night. Read on a phone, the
    // sentence lost: a number inside a ring is today's, and a caption under
    // three rings does not undo it. The loader refuses the older night now
    // ([overnightMetric]), so a ring with no night behind it is a gap row with
    // the reason in it — same place every other absence on this screen goes.

    // THE CARD'S BOTTOM SLOT: up to two info rows, all in the one style the
    // low-sleep rows set, and nothing at all (no reserved band) when there is
    // nothing to say. Status notes are rows too: why a ring is empty, what is
    // still being read or calculated, first-week guidance. The most useful two
    // win, in this order.
    // With nothing more specific to say, the screen's own status (reading,
    // calculating, failed, "no data for this day", guidance) outranks the
    // per-ring "no reading" reasons, as it did in the old help strip.
    final status = cache == null ? help : cache.help == null ? null : RingHelp(cache.help!);
    final onlyStatus = observation == null && pressing.isEmpty &&
        older == null && note == null && status != null && status.text.isNotEmpty;
    final rows = <Widget>[
      if (detail.sleepProvisional)
        _HomeNoteRow(id: 'provisional:sleep',
          title: l?.homeRingSleep ?? 'Sleep',
          text: recoveryStateWord(detail.recoveryState, l) ??
              l?.homeRecoveryFinishingUp ?? 'Finishing up',
          onTap: _open(HomeRingKind.sleep)),
      ?observation,
      for (final k in pressing)
        _HomeWhyPanel(kind: k, data: detail, onTap: _open(k)),
      // A changed number is explained before an absent ring's reason.
      if (note != null)
        _HomeUpdateNote(line: note, onTap: _open(HomeRingKind.recovery)),
      if (!onlyStatus)
      for (final r in gaps)
        _HomeNoteRow(id: 'gap:${r.kind.name}', title: r.label,
            text: presentationText(l, r.why ?? ''), onTap: _open(r.kind)),
      if (older != null)
        _HomeOlderPanel(version: older, reason: detail.strain.olderVersionReason,
            onTap: _open(HomeRingKind.strain)),
    ];
    if (onlyStatus) {
      rows.add(_HomeNoteRow(id: 'status', text: status.text,
          busy: status.busy && pending && cache == null, onTap: status.onTap));
    }
    final slot = [
      for (final (i, row) in rows.take(2).indexed) ...[
        SizedBox(height: i == 0 ? S.x3 : S.x2),
        if (cache == null) row else Semantics(
          label: _retainedText(l, cache.readAt), child: row),
      ],
    ];

    return Surface(
      elevation: 2,
      child: LayoutBuilder(builder: (c, box) => Column(children: [
        // The "since" line: centred above the rings,
        // its height reserved whether or not the time is known.
        PendingContent(pending: pending && cache == null, child: _sinceLine(c, l, cache == null ? null : (cache.readAt, cache.data.overnightAt, cache.data.activityAt))),
        PendingContent(pending: pending, child: Column(children: [
        // Rows replace columns by locale, text scale and width only, never by
        // the day's data: an empty card and a loaded one are the same layout.
        if (bigText(c))
          // Past ~1.3× a 100 pt column cannot hold the word "Recovery" on one
          // line and there is nowhere for it to wrap to. The ring keeps its
          // size and the type gets the width instead.
          for (var i = 0; i < rings.length; i++) ...[
            if (i > 0) const SizedBox(height: S.x2),
            _RingRow(rings[i], onTap: _open(rings[i].kind)),
          ]
        else
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (var i = 0; i < rings.length; i++) ...[
                if (i > 0) const SizedBox(width: S.x3),
                Expanded(
                    child: _RingColumn(rings[i], onTap: _open(rings[i].kind))),
              ],
            ],
          ),
        ])),
        PendingContent(key: const ValueKey('home-ring-details'), pending: pending && cache == null,
          child: Column(children: slot)),
        if (cache != null && !pending && help != null) ...[
          const SizedBox(height: S.x2),
          _HomeNoteRow(id: 'retained-status', text: help!.text, onTap: help!.onTap),
        ],
      ])),
    );
  }

  /// The height of the caption row: 18 pt at scale 1.0, growing with the text.
  /// Reserved whether or not the time is known or held. The tap target for a
  /// held caption is NOT here (see [_HomeScreenState] `_sinceTarget`).
  static double sinceRowHeight(BuildContext c) =>
      math.max(18.0, MediaQuery.textScalerOf(c).scale(18));

  String _retainedStamp(AppLocalizations? l, DateTime? instant) {
    if (instant == null) return '—';
    final local = instant.toLocal();
    return localizedDateTime(local, l?.localeName ?? 'en', time: formatClockOf(local));
  }

  String _retainedText(AppLocalizations? l, DateTime? readAt) {
    final stamp = _retainedStamp(l, readAt);
    return failed
        ? l?.homeLastKnownFailed(stamp) ?? 'Last known $stamp · update failed'
        : l?.homeLastKnownUpdating(stamp) ?? 'Last known $stamp · updating';
  }

  Widget _sinceLine(BuildContext c, AppLocalizations? l,
      (DateTime?, DateTime?, DateTime?)? retained) {
    final h = sinceRowHeight(c);
    final t = since;
    final p = P.of(c);
    final clock = t == null ? '—' : DateFormat('HH:mm').format(t);
    final saved = retained?.$1;
    final text = retained == null ? l?.homeSinceTime(clock) ?? 'since $clock'
        : _retainedText(l, saved);
    final sourceTimes = retained == null ? null : [retained.$2, retained.$3]
        .whereType<DateTime>().map((t) => _retainedStamp(l, t)).join(', ');
    final semantics = retained == null ? null : l?.homeLastKnownSource(text,
        _retainedStamp(l, saved),
        sourceTimes!.isEmpty ? '—' : sourceTimes)
        ?? '$text. Read ${_retainedStamp(l, saved)}. Calculated ${sourceTimes!.isEmpty ? '—' : sourceTimes}.';
    return SizedBox(
        key: const ValueKey('home-since-line'),
        width: double.infinity,
        height: h + S.x2,
        child: Align(
            alignment: Alignment.center,
            // Centre against the dial, across the card's top padding as
            // well as this slot. Keep the reserved height and tap target.
            child: Transform.translate(
              offset: Offset(0, ((bigText(c) ? S.x2 : 0) - S.x4) / 2),
              child: Row(
                key: const ValueKey('home-since'),
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(child: Text(text, semanticsLabel: semantics, maxLines: 1, overflow: TextOverflow.ellipsis, style: F.over.copyWith(color: p.ink3))),
                ]),
            )));
  }

  VoidCallback? _open(HomeRingKind k) {
    final f = onOpen;
    return f == null ? null : () => f(k);
  }
}

/// Whether the shown results are held stale, and why: a derive hold AND newer
/// recordings than the result covers (exactly the old "Waiting for ..." line's
/// condition). Selects on the scheduler, so the caller rebuilds on a hold change
/// and on nothing else. Returns the old line's explanation, or null.
String? _holdText(BuildContext c, DateTime? since, DateTime? updatedAt) {
  (StaleHold?, DateTime?) h = (null, null);
  try {
    h = c.select<AppState, (StaleHold?, DateTime?)>((a) {
      final x = a.staleHold;
      return (x, x == null ? null : a.lastRecordAt);
    });
  } on ProviderNotFoundException {
    // No AppState (gallery): nothing is held.
  }
  final newest = h.$2;
  if (h.$1 == null || since == null || newest == null || !newest.isAfter(since)) {
    return null;
  }
  return stalenessText(
      updatedAt: updatedAt ?? since,
      recordingsThrough: since,
      newestRecording: newest,
      hold: h.$1,
      l: AppLocalizations.of(c));
}

class _HomeWhyPanel extends StatelessWidget {
  final HomeRingKind kind;
  final HomeData data;
  final VoidCallback? onTap;
  const _HomeWhyPanel({required this.kind, required this.data, this.onTap});

  @override
  Widget build(BuildContext c) {
    final l = AppLocalizations.of(c);
    final state = _ringOf(kind, data, l, DateTime.now());
    final title = switch (kind) {
      HomeRingKind.recovery => l?.homeWhyRecoveryTitle ?? 'Recovery is low',
      HomeRingKind.sleep => l?.homeWhySleepTitle ?? 'Sleep is short of need',
      HomeRingKind.strain => l?.homeWhyStrainTitle ?? 'Strain is above target',
    };
    final body = switch (kind) {
      HomeRingKind.recovery => _recoveryWhy(data, l),
      HomeRingKind.sleep => _sleepWhy(data, l),
      HomeRingKind.strain => _strainWhy(data, l),
    };
    return WhyRow(id: kind.name, title: title, body: body,
        color: state.color, icon: state.icon, onTap: onTap);
  }
}

/// The recovery ring is the composite score. The only driver list on hand,
/// `readiness_glassbox.drivers`, belongs to a different (percentile) score and
/// can come from a rollup up to seven days old, so blaming it for THIS ring on
/// THIS night would be a guess. Nothing in the composite names its own drivers,
/// so the reason is the plain score.
String _recoveryWhy(HomeData d, AppLocalizations? l) {
  final v = (d.readiness.value ?? 0).round();
  return l?.homeWhyRecoveryPlain(v) ?? 'Recovery $v of 100';
}

String _strainWhy(HomeData d, AppLocalizations? l) {
  String n(num v) => v == v.round() ? '${v.round()}' : displayFixed(v, 1);
  final t = d.strainTarget;
  final low = t?['low'], high = t?['high'];
  final range = low is num && high is num ? '${n(low)}–${n(high)}' : n(high as num);
  final s = displayFixed(d.strain.value ?? 0, 1);
  return l?.homeWhyStrainBody(s, range) ??
      'Strain $s, above today’s target of $range.';
}

String _sleepWhy(HomeData d, AppLocalizations? l) {
  final asleep = d.sleepMin.value, need = d.sleepNeedMin.value;
  if (asleep == null || need == null) return l?.homeWhySleepBody ?? 'Your scored sleep was below your need.';
  final gap = (need - asleep).clamp(0, need);
  String hm(num m) => '${m ~/ 60}h ${m.round() % 60}m';
  return l?.homeWhySleepDetail(hm(asleep), hm(gap), hm(need)) ??
      '${hm(asleep)} asleep, ${hm(gap)} under your ${hm(need)} need.';
}

/// A status note in the pressing rows' style: a neutral icon, [title] over
/// [text] (or [text] alone), a spinner for work still running, and a chevron
/// when it opens something.
class _HomeNoteRow extends StatelessWidget {
  final String id, text;
  final String? title;
  final bool busy;
  final VoidCallback? onTap;
  const _HomeNoteRow({required this.id, required this.text, this.title,
      this.busy = false, this.onTap});
  @override
  Widget build(BuildContext c) {
    final p = P.of(c);
    // Work still running is the house InlineLoading, in the same inset row.
    if (busy) {
      return _HomeInsetRow(key: ValueKey('home-note:$id'), onTap: onTap,
          child: InlineLoading(status: text, compact: true));
    }
    return _HomeInsetRow(key: ValueKey('home-note:$id'), onTap: onTap,
      child: Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
        Container(key: ValueKey('home-note-icon:$id'), width: 32, height: 32,
          decoration: BoxDecoration(color: p.ink3.withValues(alpha: .16), shape: BoxShape.circle),
          child: Icon(LucideIcons.info, size: 17, color: p.ink2)),
        const SizedBox(width: S.x2),
        Expanded(child: title == null
            ? Text(text, style: F.body.copyWith(color: p.ink, fontWeight: FontWeight.w600),
                maxLines: 3, overflow: TextOverflow.ellipsis)
            : Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                Text(title!, style: F.body.copyWith(color: p.ink, fontWeight: FontWeight.w600)),
                const SizedBox(height: 2),
                Text(text, style: F.cap.copyWith(color: p.ink2), maxLines: 2, overflow: TextOverflow.ellipsis),
              ])),
        if (onTap != null) Icon(LucideIcons.chevronRight, size: 17, color: p.ink3),
      ]));
  }
}

/// The recovery update note as a neutral row in the pressing style.
class _HomeUpdateNote extends StatelessWidget {
  final String line;
  final VoidCallback? onTap;
  const _HomeUpdateNote({required this.line, this.onTap});
  @override
  Widget build(BuildContext c) {
    final p = P.of(c);
    return _HomeInsetRow(key: const ValueKey('home-update-note'), onTap: onTap,
      child: Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
        Container(key: const ValueKey('home-update-note-icon'), width: 32, height: 32,
          decoration: BoxDecoration(color: p.ink3.withValues(alpha: .16), shape: BoxShape.circle),
          child: Icon(LucideIcons.refreshCw, size: 17, color: p.ink2)),
        const SizedBox(width: S.x2),
        Expanded(child: Text(line, style: F.body.copyWith(color: p.ink, fontWeight: FontWeight.w600),
            maxLines: 2, overflow: TextOverflow.ellipsis)),
        Icon(LucideIcons.chevronRight, size: 17, color: p.ink3),
      ]));
  }
}

class _HomeOlderPanel extends StatelessWidget {
  final int version;
  final String? reason;
  final VoidCallback? onTap;
  const _HomeOlderPanel({required this.version, this.reason, this.onTap});
  @override
  Widget build(BuildContext c) {
    final p = P.of(c);
    final l = AppLocalizations.of(c);
    final why = olderVersionReasonText(l, reason);
    final line = why == null ? (l?.homeOlderVersion(version) ?? 'Version $version') : 'Version $version · $why';
    return _HomeInsetRow(key: const ValueKey('home-older-row'), onTap: onTap,
      child: Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
        Container(key: const ValueKey('home-older-row-icon'), width: 32, height: 32,
          decoration: BoxDecoration(color: p.ink3.withValues(alpha: .16), shape: BoxShape.circle),
          child: Icon(LucideIcons.history, size: 17, color: p.ink2)),
        const SizedBox(width: S.x2),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          Text(l?.homeOlderTitle ?? '* Strain is from an older calculation', style: F.body.copyWith(color: p.ink, fontWeight: FontWeight.w600)),
          const SizedBox(height: 2),
          Text(line, style: F.cap.copyWith(color: p.ink2), maxLines: 2, overflow: TextOverflow.ellipsis),
        ])),
        Icon(LucideIcons.chevronRight, size: 17, color: p.ink3),
      ]));
  }
}

class _HomeInsetRow extends StatelessWidget {
  final Widget child;
  final VoidCallback? onTap;
  const _HomeInsetRow({super.key, required this.child, this.onTap});
  @override
  Widget build(BuildContext c) {
    final p = P.of(c);
    final panel = Container(padding: const EdgeInsets.fromLTRB(12, 12, 10, 12),
      decoration: BoxDecoration(color: p.card2, borderRadius: R.rMd), child: child);
    return onTap == null ? panel : Pressable(onTap: onTap, child: panel);
  }
}

/// "Updated 8:12 · 2 → 28" off a `todayHeadlineOf` `recovery_update`, or null.
String? recoveryUpdatedLine(Object? update, AppLocalizations? l) {
  if (update case {
    'from': final int from,
    'to': final int to,
    'at': final int at,
  }) {
    final time = formatClockOf(DateTime.fromMillisecondsSinceEpoch(at));
    return l?.homeRecoveryUpdated(time, from, to) ??
        'Updated $time · $from → $to';
  }
  return null;
}

/// The short line every screen showing today's recovery puts beside it when
/// it is not simply final: still asleep, finishing up, or changed since shown.
/// Read off one `todayHeadlineOf` result so Home, Readiness and Health agree.
String? recoveryStateLine(Map<String, dynamic> head, AppLocalizations? l) =>
    recoveryStateWord(head['recovery_state'], l) ??
    recoveryUpdatedLine(head['recovery_update'], l);

/// Which ring. The three the app can stand behind on a home screen: what the
/// night gave back, what the day has cost, and what the night was made of.
enum HomeRingKind { recovery, strain, sleep }

/// The two most urgent rings with readings the Home card can explain.
List<HomeRingKind> pressingRings(HomeData d, {DateTime? now}) {
  final ranked = <(HomeRingKind, int)>[];
  final recovery = d.readiness.value;
  if (recovery != null && d.readiness.fromOlderVersion == null && d.recoveryState != 'provisional' &&
      d.recoveryState != 'night_in_progress') {
    if (recovery < 26) {
      ranked.add((HomeRingKind.recovery, 3));
    } else if (recovery <= 36) {
      ranked.add((HomeRingKind.recovery, 2));
    }
  }
  final sleep = d.sleepMin.value, need = d.sleepNeedMin.value;
  if (!d.sleepProvisional && sleep != null && d.sleepMin.fromOlderVersion == null && need != null && need > 0 && sleep / need < .85) {
    ranked.add((HomeRingKind.sleep, sleep / need < .70 ? 3 : 2));
  }
  final strain = d.strain.value;
  final high = d.strainTarget?['high'];
  if (strain != null && d.strain.fromOlderVersion == null && high is num && strain > high) {
    ranked.add((HomeRingKind.strain, 1));
  }
  const order = {HomeRingKind.recovery: 0, HomeRingKind.sleep: 1, HomeRingKind.strain: 2};
  ranked.sort((a, b) => b.$2.compareTo(a.$2) != 0
      ? b.$2.compareTo(a.$2)
      : order[a.$1]!.compareTo(order[b.$1]!));
  return [for (final item in ranked.take(2)) item.$1];
}

/// One ring's resolved state — the only place a metric becomes a shape.
class _RingState {
  final HomeRingKind kind;
  final String label, value, sub;
  /// Shorter wordings of [sub], widest first, that keep its meaning (the
  /// estimate marker, the default-target qualifier). The caption tries
  /// [sub], then each of these, and takes the first that fits.
  final List<String> alts;
  final IconData icon;
  final Color color;
  final int? olderVersion;
  final String? olderReason;

  /// What to sweep, 0…1 — null when there is nothing honest to sweep.
  final double? frac;

  /// The arc is calibration progress, not the metric, and is drawn muted.
  final bool calibrating;

  /// Nights banked / nights needed, set only while [calibrating] — the
  /// dashed ring divides itself into exactly [need] beads and fills [have]
  /// of them, rather than approximating that count from [frac].
  final int? have, need;

  /// The absence's reason, as the pipeline gave it. Non-null only when the
  /// ring is [absent].
  final String? why;

  /// The sleep ring's arcs when a night is scored: stage arcs, or one solid
  /// arc. Null for every other ring and state.
  final List<SleepArc>? arcs;

  /// An ESTIMATE of tonight's sleep, not a reading: drawn in the muted ink,
  /// never a stage colour, and never solid.
  final bool estimated;

  const _RingState(
    this.kind,
    this.label,
    this.icon,
    this.color, {
    required this.value,
    this.sub = '',
    this.alts = const [],
    this.frac,
    this.calibrating = false,
    this.have,
    this.need,
    this.why,
    this.provisional = false,
    this.arcs,
    this.estimated = false,
    this.olderVersion,
    this.olderReason,
    this.dash = false,
  });

  /// An absence drawn as a dash in the value slot (the reason is in the help
  /// strip), so the slot is the same height as a number's.
  final bool dash;

  /// A number that may still move (the night is still draining), drawn grey.
  final bool provisional;

  /// A number the ring is actually reporting. Calibration is progress, not a
  /// reading, so it is not one.
  bool get measured => why == null && !calibrating && !estimated;

  /// Whether the value is a number to set in numerals (a reading or an
  /// estimate) rather than an absence in words.
  bool get showsNumber => why == null && !calibrating;

  Color arc(P p) =>
      calibrating || estimated || provisional ? p.ink3 : p.on(color);
  Color ink(P p) => measured && !provisional ? p.on(color) : p.ink3;

  String get spoken => [
        label,
        showsNumber ? value : value.toLowerCase(),
        if (sub.isNotEmpty) sub,
        ?why,
      ].join('. ');
}

_RingState _ringOf(
    HomeRingKind k, HomeData d, AppLocalizations? l, DateTime now) {
  switch (k) {
    case HomeRingKind.recovery:
      final v = d.readiness.value;
      final band = readinessBand(v, l);
      if (d.wakeObserved && d.readiness.value == null) {
        return _RingState(k, l?.homeRingRecovery ?? 'Recovery',
          LucideIcons.batteryCharging, C.green, value: '—',
          why: l?.personalDayNotScored ?? "Last night isn't scored yet");
      }
      if (d.recoveryState == 'night_in_progress') {
        return _RingState(k, l?.homeRingRecovery ?? 'Recovery',
            LucideIcons.batteryCharging, C.green,
            value: l?.homeRecoverySleeping ?? 'Sleeping…',
            why: l?.homeRecoveryAfterWake ??
                'Recovery is scored after you wake.');
      }
      if (d.recoveryState == 'provisional' && v != null) {
        return _RingState(k, l?.homeRingRecovery ?? 'Recovery',
            LucideIcons.batteryCharging, band.color,
            value: '${v.round()}',
            sub: l?.homeRecoveryFinishingUp ?? 'Finishing up',
            // Recovery is a bounded 0-100 score: out of range is bad data,
            // not overflow, so it never spirals.
            frac: (v / 100).clamp(0.0, 1.0),
            provisional: true);
      }
      return v == null
          ? _gap(k, l?.homeRingRecovery ?? 'Recovery', LucideIcons.batteryCharging,
              C.green, d.readiness, l?.homeReadinessNotScored ?? 'Not scored', l,
              // The same shortfall sentence the Readiness detail screen's
              // banner shows, off the SAME stored diagnostic — _gap's own
              // whyFromNote(m.note) doesn't recognise the need_inputs:
              // convention this composite uses (only need_baseline:), so
              // without this it fell through to the generic "nothing
              // recorded says why" even with a real, known reason on hand.
              // metricName: 'recovery' — this ring is labelled "Recovery",
              // not "Readiness", and the sentence should say what the ring
              // itself says. The second translator covers the z-cap absence
              // shape readinessInputShortfallNote alone doesn't (PR #510).
              fallbackWhy: readinessInputShortfallNote(d.absentDiag,
                      metricName: 'recovery') ??
                  readinessUnstableBaselineNote(
                      d.absentDiag?['note']?.toString(),
                      metricName: 'recovery') ??
                  '')
          : _RingState(k, l?.homeRingRecovery ?? 'Recovery',
              LucideIcons.batteryCharging, band.color,
              value: '${v.round()}', sub: band.label, frac: (v / 100).clamp(0.0, 1.0));
    case HomeRingKind.strain:
      final v = d.strain.value;
      // 0–21 is the scale's own ceiling, not a target invented here.
      return v == null
          ? _gap(k, l?.homeRingStrain ?? MetricLabels.strain, LucideIcons.zap, C.purple,
              d.strain, l?.homeRingNoStrain ?? 'No strain', l, unit: 'days')
          : _RingState(k, l?.homeRingStrain ?? MetricLabels.strain, LucideIcons.zap, C.purple,
              value: displayFixed(v, 1), sub: l?.homeStrainOf21 ?? 'of 21',
              // Bounded 0-21 scale: out of range is bad data, not overflow.
              frac: (v / 21).clamp(0.0, 1.0),
              olderVersion: d.strain.fromOlderVersion, olderReason: d.strain.olderVersionReason);
    case HomeRingKind.sleep:
      final label = l?.homeRingSleep ?? 'Sleep';
      if (d.wakeObserved && d.sleepMin.value == null) {
        return _RingState(k, label, LucideIcons.moon, C.blue, value: '—',
          why: l?.personalDayNotScored ?? "Last night isn't scored yet");
      }
      // A baseline still filling is progress, not an absence, and is drawn
      // exactly as before: dashed, ahead of any estimate.
      if (d.sleepMin.value == null &&
          baselineCountsFromNote(d.sleepMin.note) != null) {
        return _gap(k, label, LucideIcons.moon, C.blue, d.sleepMin,
            l?.homeRingNoSleep ?? 'No sleep', l);
      }
      final m = sleepRingModel(
        now: now,
        wakeObserved: d.wakeObserved,
        dayMode: d.personalMode,
        personalBoundary: d.personalDay != null,
        durationMin: d.sleepMin.value,
        stages: d.sleepStages,
        needMin: d.sleepNeedMin.value,
        coachBedtimeMinOfDay: d.bedtime.value,
        schedule: d.sleepSchedule,
        nextAlarm: d.nextAlarm,
        learnedOnsetMin: d.learnedOnsetMin,
        learnedWakeMin: d.learnedWakeMin,
        cycleLenMin: d.cycleLenMin,
      );
      switch (m.phase) {
        case SleepRingPhase.slept:
          final target = hm(m.targetMin);
          return _RingState(k, label, LucideIcons.moon, C.blue,
              value: hm(m.asleepMin),
              // The target is the learned need, or the 8 h default — and the
              // default says so. It is never passed off as this user's need.
              sub: m.targetIsDefault
                  ? (l?.homeSleepPctOfDefault(m.pct!, target) ??
                      '${m.pct}% of $target (default)')
                  : (l?.homeSleepPctOf(m.pct!, target) ??
                      '${m.pct}% of $target'),
              alts: m.targetIsDefault
                  ? [
                      l?.homeSleepPctDefaultCompact(
                              m.pct!, _compactHm(m.targetMin, l)) ??
                          '${m.pct}% of ${_compactHm(m.targetMin, l)} · default target',
                      l?.homeSleepPctDefaultTight(
                              m.pct!, _compactHm(m.targetMin, l)) ??
                          '${m.pct}% of default ${_compactHm(m.targetMin, l)}',
                    ]
                  : [
                      l?.homeSleepPctCompact(
                              m.pct!, _compactHm(m.targetMin, l)) ??
                          '${m.pct}% of ${_compactHm(m.targetMin, l)}',
                    ],
              frac: m.sweep,
              arcs: m.arcs,
              provisional: d.sleepProvisional);
        case SleepRingPhase.estimate:
          final est = hm(m.estimateMin);
          return _RingState(k, label, LucideIcons.moon, C.blue,
              value: est,
              // The ring is filled against the target, so the default says
              // so here too — it is never passed off as this user's need.
              sub: m.targetIsDefault
                  ? (l?.homeSleepOnTrackDefault(
                          m.cycles!, est, hm(m.targetMin)) ??
                      'on track for ${m.cycles} '
                          '${m.cycles == 1 ? 'cycle' : 'cycles'}, $est'
                          ' · target ${hm(m.targetMin)} (default)')
                  : (l?.homeSleepOnTrack(m.cycles!, est) ??
                      'on track for ${m.cycles} '
                          '${m.cycles == 1 ? 'cycle' : 'cycles'}, $est'),
              // "~" marks an estimate in every compact form.
              alts: m.targetIsDefault
                  ? [
                      l?.homeSleepEstimateDefaultCompact(
                              m.cycles!, _compactHm(m.estimateMin, l)) ??
                          '~${m.cycles} cycles · ${_compactHm(m.estimateMin, l)} · default target',
                      l?.homeSleepEstimateDefaultTight(
                              m.cycles!, _compactHm(m.estimateMin, l)) ??
                          '~${m.cycles} cycles · ${_compactHm(m.estimateMin, l)} · default goal',
                      // When even the tight wording needs more than three
                      // lines: drop the duration, never the qualifiers.
                      l?.homeSleepEstimateDefaultMin(m.cycles!) ??
                          '~${m.cycles} cycles · default goal',
                    ]
                  : [
                      l?.homeSleepEstimateCompact(
                              m.cycles!, _compactHm(m.estimateMin, l)) ??
                          '~${m.cycles} cycles · ${_compactHm(m.estimateMin, l)}',
                      l?.homeSleepEstimateBare(m.cycles!) ?? '~${m.cycles} cycles',
                    ],
              frac: m.sweep,
              estimated: true);
        case SleepRingPhase.none:
          return _gap(k, label, LucideIcons.moon, C.blue, d.sleepMin,
              l?.homeSleepNoEstimate ?? 'No estimate', l,
              fallbackWhy: l?.homeSleepNoEstimateWhy ??
                  'No sleep scored yet, and no alarm or typical wake time '
                      'to estimate from.');
      }
  }
}

/// The absent half: calibrating when the note says the gate is a baseline
/// still filling, otherwise the absence and its reason.
_RingState _gap(HomeRingKind k, String label, IconData icon, Color color,
    Metric m, String word, AppLocalizations? l,
    {String unit = 'nights', String fallbackWhy = ''}) {
  final counts = baselineCountsFromNote(m.note);
  if (counts != null) {
    return _RingState(k, label, icon, color,
        value: l?.homeCalibrating ?? 'Learning your usual',
        sub: unit == 'days'
            ? (l?.homeCalibratingDays(counts.have, counts.need) ??
                '${counts.have} of ${counts.need} days')
            : (l?.homeCalibratingNights(counts.have, counts.need) ??
                '${counts.have} of ${counts.need} nights'),
        frac: (counts.have / counts.need).clamp(0.0, 1.0),
        calibrating: true,
        have: counts.have,
        need: counts.need);
  }
  return _RingState(k, label, icon, color,
      value: word,
      dash: true,
      // THE PIPELINE'S REASON FIRST. A sentence written here by someone who
      // never saw the day is the fallback, and where there is neither the ring
      // says it does not know rather than guessing a cause.
      why: whyFromNote(m.note, unit: unit) ??
          (fallbackWhy.isNotEmpty
              ? fallbackWhy
              : (l?.homeGapNoReason ?? 'No reading.')));
}

/// The scored night split by stage, in the hypnogram's own colours — or null
/// when the night is one solid arc (stage totals absent) or not a night.
List<RingArc>? _stageArcs(_RingState r, P p) {
  final arcs = r.arcs;
  if (arcs == null || arcs.every((a) => a.kind == SleepArcKind.solid)) {
    return null;
  }
  final cols = Hypnogram.cols(p);
  return [
    for (final a in arcs)
      RingArc(
          // A provisional night is a figure that can still move, so its stage
          // arcs wear the same muted ink as the solid provisional arc and as
          // the recovery ring in the same state. The FRACTIONS are the night's
          // own and stay put: only the colour says "not settled yet".
          r.provisional
              ? p.ink3
              : cols[switch (a.kind) {
                  SleepArcKind.deep => SleepStage.deep,
                  SleepArcKind.rem => SleepStage.rem,
                  SleepArcKind.light => SleepStage.light,
                  _ => SleepStage.awake,
                }]!,
          a.fraction),
  ];
}

/// The dial itself. An empty [frac] draws the track and nothing else — which is
/// exactly what [Ring] already does with a zero sweep.
class _Dial extends StatelessWidget {
  final _RingState r;
  final double stroke, icon;

  const _Dial(this.r, {required this.stroke, required this.icon});

  @override
  Widget build(BuildContext c) {
    final p = P.of(c);
    return Stack(alignment: Alignment.center, children: [
      CustomPaint(
        size: Size.infinite,
        // Calibrating draws as discrete dashes filling in night by night;
        // a finished (or absent-but-not-calibrating) ring draws the
        // continuous arc, solid only once it is an actual measurement.
        painter: r.calibrating
            // One dash per night the baseline needs, not a fixed count —
            // "6 of 14" draws as 14 divisions with 6 filled.
            ? DashedRing(r.frac ?? 0, r.arc(p), p.track,
                stroke: stroke, segments: r.need ?? 24)
            : _stageArcs(r, p) != null
            ? StageRing(_stageArcs(r, p)!, p.track,
                stroke: stroke, t: animate(c, 1), background: p.card)
            : Ring(r.frac ?? 0, r.arc(p), p.track,
                stroke: stroke,
                t: animate(c, 1),
                solid: r.measured,
                background: p.card),
      ),
      Icon(r.icon, size: icon, color: r.ink(p)),
    ]);
  }
}

/// The default: three across, the number under the ring rather than inside it.
/// Inside is where a duration overflows its own circle at the first
/// accessibility step, and nothing about "7h 45m" gets shorter.
/// What a [RingTrio]'s help strip says, and where it goes when tapped.
class RingHelp {
  final String text;
  final VoidCallback? onTap;

  /// The status of something still being read or calculated: drawn with a
  /// small spinner ([InlineLoading], compact) instead of the info icon.
  final bool busy;
  const RingHelp(this.text, {this.onTap}) : busy = false;
  const RingHelp.busy(this.text)
      : onTap = null,
        busy = true;
}

class _RingColumn extends StatelessWidget {
  final _RingState r;
  final VoidCallback? onTap;

  const _RingColumn(this.r, {this.onTap});

  @override
  Widget build(BuildContext c) => Pressable(
        onTap: onTap,
        semanticLabel: r.spoken,
        child: Column(children: [
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 96),
            child: AspectRatio(
              aspectRatio: 1,
              child: _Dial(r, stroke: 7, icon: 20),
            ),
          ),
          const SizedBox(height: S.x3),
          _RingText(r, align: TextAlign.center),
        ]),
      );
}

/// The accessibility layout: ring left, type in the width it needs.
class _RingRow extends StatelessWidget {
  final _RingState r;
  final VoidCallback? onTap;

  const _RingRow(this.r, {this.onTap});

  @override
  Widget build(BuildContext c) => Pressable(
        onTap: onTap,
        semanticLabel: r.spoken,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: S.x2),
          child: Row(children: [
            SizedBox(
              width: 56,
              height: 56,
              child: _Dial(r, stroke: 5, icon: 15),
            ),
            const SizedBox(width: S.x3),
            Expanded(child: _RingText(r, align: TextAlign.start)),
          ]),
        ),
      );
}

/// The caption's render settings, resolved once from the context so the text
/// that is MEASURED and the Text that is BUILT can not disagree: the same
/// DefaultTextStyle merge, bold-text setting, locale, scaler and width basis.
class _CaptionSpec {
  final TextStyle style;
  final TextAlign align;
  final int? maxLines;
  final TextScaler scaler;
  final Locale? locale;
  final ui.TextDirection dir;
  final TextWidthBasis basis;
  final TextHeightBehavior? heightBehavior;

  const _CaptionSpec._(this.style, this.align, this.maxLines, this.scaler,
      this.locale, this.dir, this.basis, this.heightBehavior);

  factory _CaptionSpec.of(BuildContext c, Color color, TextAlign align,
      int? maxLines) {
    final d = DefaultTextStyle.of(c);
    var st = d.style.merge(F.cap.copyWith(color: color));
    if (MediaQuery.boldTextOf(c)) {
      st = st.merge(const TextStyle(fontWeight: FontWeight.bold));
    }
    return _CaptionSpec._(
        st,
        align,
        maxLines,
        MediaQuery.textScalerOf(c),
        Localizations.maybeLocaleOf(c),
        Directionality.of(c),
        d.textWidthBasis,
        d.textHeightBehavior);
  }

  bool fits(String text, double width) {
    final tp = TextPainter(
      text: TextSpan(text: text, style: style),
      textAlign: align,
      textDirection: dir,
      textScaler: scaler,
      locale: locale,
      maxLines: maxLines,
      textWidthBasis: basis,
      textHeightBehavior: heightBehavior,
    )..layout(maxWidth: width);
    final ok = !tp.didExceedMaxLines;
    tp.dispose();
    return ok;
  }

  double height(String text, double width) {
    final tp = TextPainter(
      text: TextSpan(text: text, style: style),
      textAlign: align,
      textDirection: dir,
      textScaler: scaler,
      locale: locale,
      textWidthBasis: basis,
      textHeightBehavior: heightBehavior,
    )..layout(maxWidth: width);
    final h = tp.height;
    tp.dispose();
    return h;
  }

  Text build(String text, {bool bounded = true}) => Text(text,
      style: style,
      textAlign: align,
      maxLines: bounded ? maxLines : null,
      overflow: TextOverflow.clip);
}

class _RingText extends StatelessWidget {
  final _RingState r;
  final TextAlign align;

  const _RingText(this.r, {required this.align});

  @override
  Widget build(BuildContext c) => LayoutBuilder(
      builder: (c, box) => _build(c, box.maxWidth));

  Widget _build(BuildContext c, double colWidth) {
    final p = P.of(c);
    final cross = align == TextAlign.center
        ? CrossAxisAlignment.center
        : CrossAxisAlignment.start;
    return Column(crossAxisAlignment: cross, children: [
        PendingStatic(
          child: Text(r.label.toUpperCase(),
          style: F.over.copyWith(color: p.ink3), textAlign: align,
          ),
        ),
        const SizedBox(height: S.x1),
        // An absence is a dash in the numeral slot (never a zero, never a
        // number): the slot is the same height as a reading's, so the rings
        // card is the same card first launch and loaded, and the reason is in
        // the help strip under the rings. Words that are not an absence
        // ("Sleeping…", "Learning your usual") keep the sentence weight.
        // No reserved numeral height either: a wrapped numeral takes what it
        // needs, an unwrapped one leaves no gap under it.
        Wrap(alignment: align == TextAlign.center ? WrapAlignment.center : WrapAlignment.start, crossAxisAlignment: WrapCrossAlignment.center, children: [Text(
          r.dash ? '—' : presentationText(AppLocalizations.of(c), r.value),
          style: r.dash
              ? F.n24.copyWith(color: p.ink3)
              : r.showsNumber
                  ? F.n24.copyWith(color: r.provisional ? p.ink3 : p.ink)
                  : F.body.copyWith(color: p.ink2),
          textAlign: align,
        ), OlderVersionMark(id: 'strain', version: r.olderVersion, reason: r.olderReason, speak: false)]),
        // No reserved caption lines: an empty caption takes no space, so the
        // card has no blank band under the rings.
        if (r.sub.isNotEmpty) const SizedBox(height: 2),
        if (r.sub.isNotEmpty)
          LayoutBuilder(builder: (c, box) {
                  final l = AppLocalizations.of(c);
                  // The two-line bound is the centred column's; the big-text
                  // row has the width it needs and wraps without a limit.
                  final spec = _CaptionSpec.of(c, p.ink3, align,
                      align == TextAlign.center ? 3 : null);
                  final forms = [
                    presentationText(l, r.sub),
                    for (final a in r.alts) presentationText(l, a),
                  ];
                  // Measure every wording, widest first. The columns are only
                  // used when the worst-case tight wording fits them
                  // (the tightest wording is expected to fit three lines).
                  for (final f in forms) {
                    if (spec.maxLines == null || spec.fits(f, box.maxWidth)) {
                      return spec.build(f);
                    }
                  }
                  // Past even the tightest wording (320 pt at 1.3x in es, de,
                  // ru): show it whole on extra lines — never cut a qualifier.
                  return spec.build(forms.last, bounded: false);
          }),
      ],
    );
  }
}

// ═══════════════════ the screen ═══════════════════

/// The night's stage totals off a `getDaySleepV2` map, or null when it carries
/// none of them. Individual stages stay null when the pipeline had no figure —
/// the ring splits only when Deep, REM and Light are all there.
SleepStageMin? sleepStagesOf(Map<String, dynamic> night) {
  int? m(String k) => (night[k] as num?)?.round();
  final s = SleepStageMin(
      deep: m('deep_min'),
      rem: m('rem_min'),
      light: m('light_min'),
      awake: m('awake_min'));
  return s.deep == null && s.rem == null && s.light == null && s.awake == null
      ? null
      : s;
}

/// The learned sleep need and the coach bedtime out of `getInsights()`, shared
/// by every loader so a dated view cannot forget them (it did, and drew an
/// empty bar under a night that had a need).
({Metric need, Metric bedtime}) sleepCoachOf(Map<String, dynamic> insights) {
  final coach = insights['sleep_coach'];
  final needEnv = coach is Map ? coach['need'] : null;
  final bedEnv = coach is Map ? coach['bedtime'] : null;
  final needSec = envValue(needEnv)?['need_sec'] as num?;
  return (
    // sleep_coach.need is the COMPUTED need. `sleep.need_min` is a hardcoded
    // 480 and must never be shown as "your sleep need".
    need: envMetric(needEnv, needSec == null ? null : needSec / 60,
        unit: 'min'),
    bedtime: envMetric(
        bedEnv, envValue(bedEnv)?['bedtime_min_of_day'] as num?),
  );
}

class HomeData {
  final PersonalDay? personalDay;
  final PersonalDayMode personalMode;
  final bool wakeObserved;
  final List<PersonalDay> personalCycles;
  final String? name;
  final String? dayId;
  final Metric readiness;
  final List<Map<String, dynamic>> drivers;
  final Metric sleepMin, rhr, steps, calories, caloriesTotal;

  /// The day's 0–21 strain, read from the same `getToday` bundle the Workout
  /// tab reads. Nothing on this screen computes it.
  final Metric strain;

  final int stepGoal;
  final Metric sleepNeedMin;
  final Metric bedtime;
  final Map<String, dynamic>? strainTarget;

  /// The scored night's stage totals (`getDaySleepV2`): the sleep ring splits
  /// its arc by these. Null when none were loaded; fields inside are null when
  /// the pipeline had no figure.
  final SleepStageMin? sleepStages;

  /// Settings > expected sleep schedule, when saved.
  final ExpectedSleepSchedule? sleepSchedule;

  /// The next armed alarm (a future instant), when one is set.
  final DateTime? nextAlarm;

  /// Median local clock minute-of-day of the user's recent onsets / wakes.
  final int? learnedOnsetMin, learnedWakeMin;

  /// The user's own sleep-cycle length, minutes. Null until a persisted
  /// per-user value exists, which means the 90 min assumption.
  // TODO(sleep-ring): populate from a persisted per-user cycle length when one exists.
  final int? cycleLenMin;

  /// Non-null when the cross-day rollup was withheld rather than absent — see
  /// [staleInsightsCard]. Drivers, sleep need and bedtime are all empty in that
  /// case, and the screen owes the user the reason.
  final Map<String, dynamic>? insightsStale;

  /// When the rows behind the rings were computed, and which day each belongs
  /// to — what "As of" says while a newer result is being calculated. The
  /// overnight pair (recovery, sleep) is null whenever the night on file is not
  /// today's ([heldOverNight]): those numbers are refused above and a time
  /// must not bring them back. Null with no row at all; never "now".
  final DateTime? overnightAt, activityAt;
  final SleepEditView? sleepEdit;
  final String? overnightDay, activityDay;

  /// The last night that scored, when that is NOT today's — so the screen can
  /// say WHERE THE DATA STOPS on a day it has nothing of its own.
  ///
  /// It is no longer where readiness, sleep or resting heart rate come from:
  /// [overnightMetric] refuses those at the loader, and this is what is left
  /// of the held-over night once its numbers are gone. Its one job on this
  /// screen is the sentence in the nothing-today card — "the last night this
  /// app scored was Saturday" is a fact about coverage, not a reading dressed
  /// as one.
  final String? heldOverNight;

  /// The illness watch's own state — 'green' / 'amber' / 'red', or null before
  /// it has the 7 nights of baseline it needs. Home renders it only when it is
  /// amber or red; see the exception noted at the top of this file.
  final String? illnessState;

  /// The night the watch is ABOUT, and how far that night sat from this user's
  /// own baseline. `z` belongs to the latest night alone and can be negative
  /// while the run is still up, so the copy says which direction rather than
  /// implying the run reversed.
  final String? illnessDay;
  final double? illnessZ;

  /// The `readiness_absent_diag` block off today's bundle — null unless
  /// [readiness] is absent. Read through [ReadinessData.readAbsentDiag], the same
  /// repository read readiness_detail.dart uses: this card's "not scored"
  /// explanation has to be built from the SAME diagnostic that screen's does,
  /// or the two can disagree.
  final Map<String, dynamic>? absentDiag;

  /// `todayHeadlineOf`'s recovery_state for today (null for a past day):
  /// night_in_progress → no number, provisional → greyed number, final.
  final String? recoveryState;

  /// `{from, to, at}` when today's final recovery changed after it was shown.
  final Map<String, dynamic>? readinessUpdate;

  /// The data was read before the freshness refresh ran (see
  /// [LocalRepository.getTodayStored]); today's figures are absent, not yet
  /// worked out. The screen asks for the refresh after this frame.
  final bool refreshPending;

  /// Detected activities waiting for review, read WITH the day so the
  /// "Detected activities" card is in its landed shape on the first paint
  /// rather than popping in above the rings a moment later. Null when the
  /// read failed or was not made; the card then reads the count itself.
  final int? pendingActivities;

  /// The count read with the day threw. The card shows its failed shape from
  /// the first paint instead of reading again on its own: that second read
  /// fails the same way a frame later and lands the card mid-screen, moving
  /// everything under it.
  final bool pendingActivitiesFailed;

  /// The active wearable's cells for this day, read with the day so its card
  /// starts in its final place instead of landing above the rings after the
  /// first paint. Null: no active wearable, no cells, or the read failed
  /// (nothing is drawn, as before).
  final WearableDay? wearable;

  const HomeData({this.personalDay,
    this.personalCycles = const [],
    this.personalMode = PersonalDayMode.calendarOffset,
    this.wakeObserved = false, this.sleepProvisional = false,
    this.name,
    this.dayId,
    this.readiness = Metric.empty,
    this.drivers = const [],
    this.sleepMin = Metric.empty,
    this.rhr = Metric.empty,
    this.steps = Metric.empty,
    this.calories = Metric.empty,
    this.caloriesTotal = Metric.empty,
    this.strain = Metric.empty,
    this.stepGoal = kDefaultStepGoal,
    this.sleepNeedMin = Metric.empty,
    this.bedtime = Metric.empty,
    this.strainTarget,
    this.sleepStages,
    this.sleepSchedule,
    this.nextAlarm,
    this.learnedOnsetMin,
    this.learnedWakeMin,
    this.cycleLenMin,
    this.heldOverNight,
    this.illnessState,
    this.illnessDay,
    this.illnessZ,
    this.insightsStale,
    this.absentDiag,
    this.recoveryState,
    this.readinessUpdate,
    this.sleepEdit,
    this.overnightAt,
    this.activityAt,
    this.overnightDay,
    this.activityDay,
    this.refreshPending = false,
    this.pendingActivities,
    this.pendingActivitiesFailed = false,
    this.wearable,
  });

  static HomeData fromPublishedOverview(String day, Map<String, dynamic> overview) =>
      HomeData(dayId: day, sleepEdit: SleepEditView.of(overview['sleep_edit']), readiness: metricOf(overview['readiness']),
          rhr: metricOf(overview['resting_hr']));

  /// The overnight-owned figures of a `getToday` payload, through the ONE
  /// mapping both a normal load and an import-time publish use: a night that
  /// is not today's is refused ([overnightMetric]) and a provisional recovery
  /// shows its own number ([todayHeadlineOf]).
  static ({
    Metric sleepMin,
    Metric readiness,
    Metric rhr,
    String? recoveryState,
    Map<String, dynamic>? update,
  }) _overnightOf(Map<String, dynamic> today, AppLocalizations? l) {
    final daily = today['daily'];
    final sleep = today['sleep'];
    Object? d(String k) => daily is Map ? daily[k] : null;
    final head = todayHeadlineOf(today);
    final state = head['recovery_state'] as String?;
    final duration = sleep is Map ? sleep['duration_min'] : null;
    final asleep = sleep is Map
        ? combinedSleepAsleepMin(sleep.cast<String, dynamic>()) : null;
    return (
      sleepMin: overnightMetric(today, duration is Map
          ? {...duration, 'value': asleep} : asleep, l),
      readiness: state == 'provisional'
          ? metricOf(d('readiness_provisional'))
          : overnightMetric(today, d('readiness'), l),
      rhr: overnightMetric(today, d('resting_hr'), l),
      recoveryState: state,
      update: (head['recovery_update'] as Map?)?.cast<String, dynamic>(),
    );
  }

  /// Today, from the model the engine published during an import: the same
  /// mapping as [load] for everything the payload carries.
  static HomeData fromPublishedToday(Map<String, dynamic> today,
      [AppLocalizations? l]) {
    final daily = today['daily'];
    Object? d(String k) => daily is Map ? daily[k] : null;
    final o = _overnightOf(today, l);
    final status = today['status'] as Map?;
    return HomeData(
      sleepEdit: SleepEditView.of(today['sleep_edit']),
      dayId: status?['today_day']?.toString(),
      heldOverNight: heldOverNightOf(today),
      readiness: o.readiness,
      recoveryState: o.recoveryState,
      readinessUpdate: o.update,
      rhr: o.rhr,
      sleepMin: o.sleepMin,
      strain: metricOf(d('strain')),
      steps: metricOf(d('steps')),
      calories: metricOf(d('calories')),
      caloriesTotal: metricOf(d('calories_total')),
      stepGoal: (today['step_goal'] as num?)?.toInt() ?? kDefaultStepGoal,
    );
  }

  /// The three illness fields, replaced together. Test-facing sugar, and they
  /// travel as a set on purpose — they are read as one envelope, and setting
  /// one without the others describes a state the pipeline cannot produce.
  HomeData copyOrIllness(String? state, String? day, double? z) => _copy(
        illnessState: state,
        illnessDay: day,
        illnessZ: z,
        nextAlarm: nextAlarm,
      );

  /// The same data with the armed alarm and saved schedule replaced — both
  /// live on AppState, not in the repository, so the screen lays them over
  /// what loaded.
  HomeData withSleepInputs(
          {DateTime? alarm, ExpectedSleepSchedule? schedule}) =>
      _copy(
        illnessState: illnessState,
        illnessDay: illnessDay,
        illnessZ: illnessZ,
        nextAlarm: alarm,
        sleepSchedule: schedule,
      );

  HomeData _copy({
    required String? illnessState,
    required String? illnessDay,
    required double? illnessZ,
    required DateTime? nextAlarm,
    ExpectedSleepSchedule? sleepSchedule,
  }) =>
      HomeData(
        personalDay: personalDay, personalMode: personalMode, wakeObserved: wakeObserved, personalCycles: personalCycles,
        name: name,
        sleepEdit: sleepEdit,
        dayId: dayId,
        readiness: readiness,
        drivers: drivers,
        sleepMin: sleepMin,
        sleepProvisional: sleepProvisional,
        rhr: rhr,
        steps: steps,
        calories: calories,
        caloriesTotal: caloriesTotal,
        strain: strain,
        stepGoal: stepGoal,
        sleepNeedMin: sleepNeedMin,
        bedtime: bedtime,
        strainTarget: strainTarget,
        sleepStages: sleepStages,
        sleepSchedule: sleepSchedule ?? this.sleepSchedule,
        nextAlarm: nextAlarm,
        learnedOnsetMin: learnedOnsetMin,
        learnedWakeMin: learnedWakeMin,
        cycleLenMin: cycleLenMin,
        heldOverNight: heldOverNight,
        illnessState: illnessState,
        illnessDay: illnessDay,
        illnessZ: illnessZ,
        insightsStale: insightsStale,
        absentDiag: absentDiag,
        recoveryState: recoveryState,
        readinessUpdate: readinessUpdate,
        overnightAt: overnightAt,
        activityAt: activityAt,
        overnightDay: overnightDay,
        activityDay: activityDay,
        refreshPending: refreshPending,
        pendingActivities: pendingActivities,
        pendingActivitiesFailed: pendingActivitiesFailed,
        wearable: wearable,
      );

  /// A day OTHER than today, for the Home day switcher.
  ///
  /// Deliberately thin next to [load]: everything [load] does beyond the six
  /// headline numbers below (frozen-morning-headline pin, the illness watch,
  /// sleep coach need/bedtime, readiness drivers, the stale-rollup notice) is
  /// about the ambiguity of an in-progress "today" — a past day already
  /// settled, so there is nothing there to resolve. Reuses the same
  /// date-parameterized getters the strain/sleep detail screens already read
  /// ([LocalRepository.getDayStrain]/[getDaySleepV2]) plus the one figure
  /// neither carries ([getDayOverview]'s readiness/resting_hr).
  static Future<HomeData> loadForDay(LocalRepository repo, String date,
      [AppLocalizations? l]) async {
    if (Prefs.personalDayEnabled) {
      return _personal(repo, const HomeData(), date, l);
    }
    return _loadCalendarForDay(repo, date, l);
  }

  static Future<HomeData> _loadCalendarForDay(LocalRepository repo, String date,
      [AppLocalizations? l]) async {
    // Started first, awaited last: the first paint waits for the slowest read,
    // not the sum. `_wearableOf` swallows a failed read (null), so leaving it
    // un-awaited on an early throw is safe.
    final wearable = _wearableOf(repo, date);
    final profile = await repo.getProfile();
    final (overview, strain, sleep) = await repo.sharingDayReads(InlineAsyncWork(() async => (
      await repo.getDayOverview(date),
      await repo.getDayStrain(date),
      await repo.getDaySleepV2(date),
    )));
    final readiness = metricOf(overview['readiness']);
    // Same lookup [load] does for today, for the same reason: the ring's
    // shortfall explanation needs the stored diagnostic, and a day the
    // switcher stepped onto can be absent too, not just today (PR #510).
    final absentDiag = readiness.value != null
        ? null
        : await ReadinessData.readAbsentDiag(repo, date);
    // Historical rings use the learned need returned with that night's read,
    // never today's coach estimate. The repository omits an unlearned need.
    final need = metricOf(sleep['need_min']);
    final pending = await _pendingActivitiesOf(repo);
    return HomeData(
      name: profile['name']?.toString(),
      dayId: date,
      sleepEdit: SleepEditView.of(overview['sleep_edit']),
      readiness: readiness,
      absentDiag: absentDiag,
      rhr: metricOf(overview['resting_hr']),
      strain: _dayMetric(strain, 'strain'),
      steps: _dayMetric(strain, 'steps'),
      calories: _dayMetric(strain, 'calories'),
      caloriesTotal: _dayMetric(strain, 'calories_total'),
      sleepMin: metricOf(combinedSleepAsleepMin(sleep)),
      sleepNeedMin: need,
      sleepStages: sleepStagesOf(sleep),
      stepGoal: (profile['step_goal'] as num?)?.toInt() ?? kDefaultStepGoal,
      pendingActivities: pending.count,
      pendingActivitiesFailed: pending.failed,
      wearable: await wearable,
    );
  }

  /// The active wearable's day for [wearable]; null when the read throws.
  static Future<WearableDay?> _wearableOf(
      LocalRepository repo, String date) async {
    try {
      return await repo.wearableDay(date);
    } catch (_) {
      return null;
    }
  }

  /// The review count for [pendingActivities], or [pendingActivitiesFailed]
  /// when the read throws.
  static Future<({int? count, bool failed})> _pendingActivitiesOf(
      LocalRepository repo) async {
    try {
      return (count: await repo.pendingActivityCount(), failed: false);
    } catch (_) {
      return (count: null, failed: true);
    }
  }

  /// [stored]: read what is persisted and do not wait for the freshness
  /// refresh (first paint); [refreshPending] then says whether one is owed.
  static Future<HomeData> load(LocalRepository repo, [AppLocalizations? l,
      bool stored = false]) => repo.sharingDayReads(
        InlineAsyncWork(() async {
          final base = await _loadShared(repo, l, stored);
          return !Prefs.personalDayEnabled ? base
              : _personal(repo, base, todayLabel(pc.clock.now()), l, current: true);
        }));

  static Future<HomeData> _personal(LocalRepository repo, HomeData base,
      String date, AppLocalizations? l, {bool current = false}) async {
    // CLAIM(home-steps-mode) [owner m301, superseding m294's wake-to-wake
    // reads]: Home reads and steps the selected mode, the same cycles the Day
    // screen shows, so the bar never skips a day the timeline has.
    final view = await readPersonalDay(repo, date, now: pc.clock.now(), current: current);
    final score = view?.day.scoreDay;
    final chosen = score == null ? const HomeData()
      : score == base.dayId ? base : await _loadCalendarForDay(repo, score, l);
    return HomeData(
      dayId: view?.day.label ?? date, personalDay: view?.day,
      personalMode: view?.mode ?? PersonalDayMode.wakeToWake,
      personalCycles: view?.cycles ?? const [],
      wakeObserved: view?.awake ?? false, name: base.name ?? chosen.name,
      readiness: chosen.readiness, sleepMin: chosen.sleepMin, rhr: chosen.rhr,
      strain: chosen.strain, steps: chosen.steps, calories: chosen.calories,
      caloriesTotal: chosen.caloriesTotal, stepGoal: chosen.stepGoal,
      sleepStages: chosen.sleepStages, sleepNeedMin: base.sleepNeedMin.isEmpty
        ? chosen.sleepNeedMin : base.sleepNeedMin,
      bedtime: base.bedtime, sleepSchedule: base.sleepSchedule,
      nextAlarm: base.nextAlarm, learnedOnsetMin: base.learnedOnsetMin,
      learnedWakeMin: base.learnedWakeMin, cycleLenMin: base.cycleLenMin,
      sleepProvisional: chosen.sleepProvisional, sleepEdit: chosen.sleepEdit,
      recoveryState: chosen.recoveryState, absentDiag: chosen.absentDiag,
      pendingActivities: base.pendingActivities, pendingActivitiesFailed: base.pendingActivitiesFailed,
      refreshPending: base.refreshPending, wearable: chosen.wearable,
      overnightAt: chosen.overnightAt, activityAt: chosen.activityAt,
      overnightDay: score, activityDay: score,
    );
  }

  static Future<HomeData> _loadShared(LocalRepository repo, AppLocalizations? l,
      bool stored) async {
    // Started first, awaited last (see loadForDay).
    final wearable = _wearableOf(repo, todayLabel());
    final today = await (stored ? repo.getTodayStored() : repo.getToday());
    final cd = await repo.getInsights();
    final profile = await repo.getProfile();

    final daily = today['daily'];
    Object? d(String k) => daily is Map ? daily[k] : null;

    final gb = cd['readiness_glassbox'];
    final gbDrivers = gb is Map ? gb['drivers'] : null;

    final coach = sleepCoachOf(cd);

    final strain = today['coach'];

    final heldOver = heldOverNightOf(today);

    // Same envelope Health reads. The watch runs on NOCTURNAL RESTING HEART
    // RATE ALONE — it has never been given a temperature series — so nothing
    // here may imply a second signal.
    final illness = today['illness'];
    final status = today['status'] as Map?;

    final over = _overnightOf(today, l);
    final provisionalSleep = provisionalSleepOf(today);
    final sleepProvisional = over.sleepMin.value == null &&
        provisionalSleep.value != null;
    final sleepMin = sleepProvisional ? provisionalSleep : over.sleepMin;

    // Stage totals of TODAY'S OWN night only: a held-over night is refused
    // above, and its stages must not turn up under today's ring.
    SleepStageMin? stages;
    if (sleepMin.value != null) {
      final night = (sleepProvisional ? (status?['today_day']) :
          (status?['overnight_day'] ?? status?['today_day']))?.toString();
      if (night != null) {
        try {
          stages = sleepStagesOf(await repo.getDaySleepV2(night));
        } catch (_) {
          stages = null;
        }
      }
    }

    // Typical onset/wake for the unslept estimate. The saved schedule and the
    // armed alarm are AppState's and are laid over this by the screen
    // ([HomeData.withSleepInputs]); a failed read here is simply absent.
    ({int? onsetMin, int? wakeMin}) learned = (onsetMin: null, wakeMin: null);
    try {
      learned = learnedClockMinutes(await repo.sleepWindows(days: 14));
    } catch (_) {}

    // The three that come off the OVERNIGHT block. Gated, so a night that is
    // not today's cannot arrive wearing today's clothes — see
    // [overnightMetric]. Steps, active energy and strain are today's own and
    // are read straight.
    // ONE headline source (todayHeadlineOf): the state Coach and the widgets
    // read too. A provisional night shows its own number, greyed.
    final recoveryState = over.recoveryState;
    final readiness = over.readiness;
    final absentDiag = readiness.value != null
        ? null
        : await ReadinessData.readAbsentDiag(
            repo, (today['status'] as Map?)?['today_day']?.toString());
    final pending = await _pendingActivitiesOf(repo);

    return HomeData(
      name: profile['name']?.toString(),
      dayId: status?['today_day']?.toString(),
      sleepEdit: SleepEditView.of(today['sleep_edit']),
      heldOverNight: heldOver,
      illnessState: illness is Map ? illness['state']?.toString() : null,
      illnessDay: illness is Map ? illness['date']?.toString() : null,
      illnessZ: illness is Map ? (illness['z'] as num?)?.toDouble() : null,
      readiness: readiness,
      absentDiag: absentDiag,
      recoveryState: recoveryState,
      readinessUpdate: over.update,
      drivers: [
        for (final e in (gbDrivers is List ? gbDrivers : const []))
          if (e is Map) e.cast<String, dynamic>(),
      ],
      strain: metricOf(d('strain')),
      sleepMin: sleepMin,
      sleepProvisional: sleepProvisional,
      sleepStages: stages,
      learnedOnsetMin: learned.onsetMin,
      learnedWakeMin: learned.wakeMin,
      rhr: over.rhr,
      steps: metricOf(d('steps')),
      calories: metricOf(d('calories')),
      caloriesTotal: metricOf(d('calories_total')),
      stepGoal: (today['step_goal'] as num?)?.toInt() ?? kDefaultStepGoal,
      sleepNeedMin: coach.need,
      bedtime: coach.bedtime,
      strainTarget: strain is Map && strain['strain_target'] is Map
          ? (strain['strain_target'] as Map).cast<String, dynamic>()
          : null,
      insightsStale: staleReasonOf(cd),
      overnightAt:
          heldOver == null ? computedAtOf(status?['overnight_computed_at']) : null,
      overnightDay:
          heldOver == null ? (status?['overnight_day'])?.toString() : null,
      activityAt: computedAtOf(status?['activity_computed_at']),
      activityDay: status?['activity_day']?.toString(),
      refreshPending: status?['refresh_pending'] == true,
      pendingActivities: pending.count,
      pendingActivitiesFailed: pending.failed,
      wearable: await wearable,
    );
  }


  /// Whether [sleepMin] is TODAY'S OWN night still arriving: the band has a
  /// scored night for today, the drain has not yet run past its wake, and the
  /// figure can still move (#638). The number is drawn greyed and the card says
  /// so; recovery is still withheld entirely until the night settles.
  final bool sleepProvisional;
}

Metric _dayMetric(Map<String, dynamic> row, String key) {
  final m = metricOf(row[key]);
  final provenance = row['from_older_version'];
  final p = provenance is Map ? provenance[key] : null;
  if (m.value == null || p is! Map || p['version'] is! num) return m;
  return Metric(value: m.value, unit: m.unit, confidence: m.confidence,
      tier: m.tier, label: m.label, inputsUsed: m.inputsUsed, beta: m.beta,
      note: m.note, fromOlderVersion: (p['version'] as num).toInt(),
      olderVersionReason: p['reason']?.toString());
}

/// How long until the next whole minute after [now], in (0, 60 s].
///
/// Taken from the UTC instant, never from local wall-clock fields: a minute
/// boundary is the same instant in every whole-, half- and quarter-hour zone,
/// but `DateTime(y, m, d, h, min + 1)` in the repeated fall-back hour resolves
/// to the FIRST occurrence of that wall time, an hour in the past — a negative
/// delay, a zero-delay Timer, and a setState loop.
@visibleForTesting
Duration nextMinuteTickDelay(DateTime now) {
  const minuteUs = 60 * 1000000;
  final us = now.toUtc().microsecondsSinceEpoch;
  final next = DateTime.fromMicrosecondsSinceEpoch(
      us - us % minuteUs + minuteUs,
      isUtc: true);
  return next.difference(now.toUtc());
}

class HomeScreen extends StatefulWidget {
  /// Injected only by goldens; production always loads.
  final HomeData? data;

  /// Hour of day, injected only by goldens. The greeting reads the clock, so a
  /// golden baked in the evening fails the next morning on nothing but the
  /// word "evening" — a test that breaks by being run at a different time is
  /// noise that trains you to regenerate without looking.
  final int? hour;

  /// Whether a workout is live, injected only by tests/goldens — production
  /// reads it off AppState via [workoutLiveOf].
  final bool? workoutLive;

  /// The wall clock, injected only by tests: the instant the sleep ring
  /// estimates from, and the day the illness watch ages against (a test of
  /// "a day later" needs to move it). Production reads `clock.now()`.
  final DateTime? now;

  const HomeScreen(
      {super.key, this.data, this.hour, this.workoutLive, this.now});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen>
    with RevisionReload, WidgetsBindingObserver, PausedReadReload<HomeScreen>
    implements TrackLogObserver {
  @override
  Future<void> trackLogged() => _load();
  HomeData? _d;
  DateTime? _recordingsThrough;
  bool _loading = true;
  int _dataGeneration = HomeSnapshotStore.generation;
  DateTime? _readAt;

  /// The day requested by the switcher, or null for "today" — the same
  /// null-means-today convention [_load] and [HomeData.load] already used
  /// before there was a switcher.
  String? _day;
  /// The personal cycle Home shows when it is not the current one (a cycle id);
  /// [_day] then holds that cycle's calendar day for the day-keyed readers.
  String? _cycleId;

  /// `availableDays()` — newest first — for [DayNav]. Refetched with every
  /// load: cheap, and a switcher stepping onto a day that just finished
  /// deriving must see it show up without a relaunch.
  List<String> _days = const [];

  /// The load THREW. Distinct from "there is nothing yet": a decode or a locked
  /// database is a read problem, and telling a user with three months of
  /// history that their band has never produced data is the wrong answer to it.
  bool _failed = false;
  bool _paused = false;

  /// Fires on each minute boundary so the sleep ring's estimate (wake minus
  /// now) does not freeze at the minute the screen was built.
  Timer? _tick;

  /// Test-facing: how many times the tick fired, and the delay last armed.
  @visibleForTesting
  int debugTickCount = 0;
  @visibleForTesting
  Duration? debugLastTickDelay;

  void _armTick() {
    _tick?.cancel();
    final delay = nextMinuteTickDelay(pc.clock.now());
    debugLastTickDelay = delay;
    _tick = Timer(delay, () {
      if (!mounted) return;
      debugTickCount++;
      setState(() {});
      _armTick();
    });
  }

  /// Nothing to keep fresh while the app is in the background; it catches up
  /// the moment it is back.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      if (mounted) setState(() {});
      _armTick();
    } else {
      _tick?.cancel();
      _tick = null;
    }
  }

  @override
  void dispose() {
    stopWatchingPausedRead();
    WidgetsBinding.instance.removeObserver(this);
    _tick?.cancel();
    Prefs.personalDayRevision.removeListener(_personalDayChanged);
    HomeSnapshotStore.changes.removeListener(_storeChanged);
    _lifecycle?.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    Prefs.personalDayRevision.addListener(_personalDayChanged);
    HomeSnapshotStore.changes.addListener(_storeChanged);
    watchPausedRead();
    WidgetsBinding.instance.addObserver(this);
    _armTick();
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadSince());
    if (widget.data != null) {
      _dataGeneration = HomeSnapshotStore.generation;
      _readAt = pc.clock.now();
      _d = widget.data;
      _loading = false;
      return;
    }
    _lifecycle = AppLifecycleListener(
        onHide: _onHide, onRestart: _onReturnFromBackground);
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  /// [Prefs.personalDayShape] the selected day was read under.
  String _shape = Prefs.personalDayShape;

  void _personalDayChanged() {
    // CLAIM(home-keeps-day) [owner m301]: the revision also fires when a read
    // learns the totals choice. That must not move Home off the day the user
    // picked; only a different on/off or mode (other cycle ids) does.
    if (_shape != Prefs.personalDayShape) {
      _shape = Prefs.personalDayShape;
      _day = null;
      _cycleId = null;
    }
    if (widget.data == null) { _load(); }
    else if (mounted) { setState(() {}); }
  }

  void _storeChanged() {
    if (!mounted) return;
    setState(() {
      _d = null;
      _recordingsThrough = null;
      _readAt = null;
      _loading = true;
      _failed = false;
    });
    // A repo setter invalidates before installing its new repo. Read next frame.
    if (widget.data == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _load();
      });
    }
  }

  /// The "since hh:mm" time. Read on its own, never as part of the main model:
  /// during import focus it is paused (ReadPaused) and that means "unknown"
  /// (the overlay hides), not "today cannot be drawn". Focus end reloads.
  Future<void> _loadSince() async {
    final repo = repoOf(context);
    final day = widget.data?.dayId ?? _day ?? todayLabel();
    if (repo == null) return;
    final generation = HomeSnapshotStore.generation;
    DateTime? through;
    try {
      through = (await pausedRead(repo.dayRecordingsThrough(day))).value;
    } catch (_) {
      return; // unreadable: leave what is shown
    }
    if (mounted && generation == HomeSnapshotStore.generation && identical(repo, repoOf(context)) && day == (widget.data?.dayId ?? _day ?? todayLabel()) && through != _recordingsThrough) {
      setState(() => _recordingsThrough = through);
    }
  }

  @override
  void didUpdateWidget(covariant HomeScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.data != oldWidget.data && widget.data != null) {
      _dataGeneration = HomeSnapshotStore.generation;
      _readAt = pc.clock.now();
      _d = widget.data;
      _loading = false;
      _loadSince();
    }
  }

  /// Today and yesterday, plus the older day already on screen (so the
  /// stepper still has a place to step back from).
  List<String> _focusDays(String? shown) {
    final today = todayLabel();
    return [
      today,
      dayLabelBefore(today, 1)!,
      if (shown != null && shown != today && shown != dayLabelBefore(today, 1))
        shown,
    ];
  }

  @override
  bool get pausedContent => _paused;

  @override
  Future<void> reloadPausedRead() async {
    _loadSince();
    if (!mounted || widget.data != null) return;
    setState(() { _loading = true; _paused = false; });
    await _load();
  }

  /// Focus began under a loaded Home: the list shrinks and an older day's
  /// numbers go at once; today and yesterday re-read from what is published.
  @override
  void focusStarted() {
    if (widget.data != null) return;
    _days = _focusDays(_day);
    _load();
  }

  /// A model was published: today or yesterday on screen (or pending) refresh.
  @override
  void published() {
    final today = todayLabel();
    final shown = _day ?? today;
    if (widget.data == null &&
        (shown == today || shown == dayLabelBefore(today, 1))) {
      _load();
    }
  }

  /// Handed its data (golden, gallery) — the screen just renders what it has.
  @override
  bool get revisionReloads => widget.data == null;

  /// Home used to load once post-frame and never listen, so the "Sync the
  /// band" button it renders could not change what the screen showed: the
  /// offload landed, the derive ran, and Home kept saying "Nothing derived
  /// yet" until the app was relaunched.
  @override
  void reload() {
    if (absorbRevision()) return;
    _latency.revisionBumped();
    _refresh.reset();
    _refreshGaveUp = false;
    trackReload(_load);
  }

  /// Revision -> first commit that consumed it, logged by AppState. Only a
  /// revision-driven load is timed; the first load and the day switcher are
  /// not revisions.
  final RenderLatency _latency = RenderLatency(
    nowMs: () => DateTime.now().millisecondsSinceEpoch,
  );

  void _recordRender() {
    final ms = _latency.committed();
    if (ms == null) return;
    try {
      context.read<AppState>().recordHomeRender(ms);
    } catch (_) {}
  }

  Future<void> _load() async {
    final repo = repoOf(context);
    if (repo == null) {
      if (mounted) setState(() => _loading = false);
      return;
    }
    // CLAIM(home-cache-freshness): every read qualifies retained judgments
    // before its first await [home_cache_warm_reload_test].
    // CLAIM(home-reload-keeps-values) [owner m385]: placeholders only when
    // there is nothing of this day to show (first read, day switch, store
    // swap, invalidated snapshot). An update keeps what is drawn.
    if (mounted) {
      setState(() {
        _loading = _d == null || _dataGeneration != HomeSnapshotStore.generation;
        _failed = false;
      });
    }
    final generation = HomeSnapshotStore.generation;
    bool current() => HomeSnapshotStore.generation == generation &&
        identical(repo, repoOf(context));
    final t = beginRead(#home);
    final releasePrefetch = ReadPrefetch.shared.visibleRead('home');
    try {
      final day = _day;
      final cycleId = _cycleId;
      final l = AppLocalizations.of(context);
      final focus = ImportFocus.active.value;
      final today = todayLabel();
      Object? published(String? dd, String model) {
        if (!focus || dd == null) return null;
        final m = ImportFocus.days.value[dd];
        return m == null ? null : m[model];
      }

      final publishedToday =
          !Prefs.personalDayEnabled && (day == null || day == today)
            ? published(today, 'getToday') : null;
      final publishedOverview = !Prefs.personalDayEnabled
          ? published(day, 'getDayOverview') : null;
      final d = publishedToday is Map<String, dynamic>
          ? HomeData.fromPublishedToday(publishedToday, l)
          : publishedOverview is Map<String, dynamic>
              ? HomeData.fromPublishedOverview(day!, publishedOverview)
              : cycleId == null && (day == null || day == today)
                  ? await HomeData.load(repo, l, true)
                  : await HomeData.loadForDay(repo, cycleId ?? day!, l);
      // During focus only today and yesterday are on offer, in every case.
      final List<String> days = focus
          ? _focusDays(day)
          : await repo.availableDays();
      if (stillNewest(#home, t) && current()) {
        _dataGeneration = generation;
        _readAt = pc.clock.now();
        setState(() => (_d = d, _days = days, _loading = false, _failed = false,
            _paused = false));
        _recordRender();
        final target = day ?? todayLabel();
        final details =
            <String, AsyncWork<Object?>>{
              'sleep': InlineAsyncWork(() => repo.getDaySleepV2(target)),
              'recovery': InlineAsyncWork(() => repo.getDayHrv(target)),
              'strain': InlineAsyncWork(() => repo.getDayStrain(target)),
            }.entries.toList()..sort(
              (a, b) =>
                  (LoadMemory.local.estimate('${b.key}:milliseconds') ?? 0)
                      .compareTo(
                        LoadMemory.local.estimate('${a.key}:milliseconds') ?? 0,
                      ),
            );
        unawaited(
          ReadPrefetch.shared.warm(
            'home',
            details.map((e) => e.value).toList(),
            busy: () =>
                !mounted ||
                !TickerMode.valuesOf(context).enabled ||
                ModalRoute.of(context)?.isCurrent == false ||
                ImportFocus.active.value ||
                context.read<AppState>().deriving ||
                context.read<AppState>().derivePending,
          ),
        );
        _loadSince();
        _refresh.afterPaint(repo, d.refreshPending).then((landed) {
          if (!mounted || !current()) return;
          if (landed) {
            _load();
          } else if (d.refreshPending) {
            setState(() => _refreshGaveUp = true);
          }
        });
      }
    } on ReadPaused {
      if (stillNewest(#home, t) && current()) {
        // A paused day shows NO numbers: whatever was on screen belonged to
        // another day, or to before the pause.
        setState(() => (_d = null, _loading = false, _failed = false,
            _paused = true, _days = _focusDays(_day)));
      }
    } catch (_) {
      if (stillNewest(#home, t) && current()) {
        setState(() => (_loading = false, _failed = true));
        // Nothing usable was rendered: drop the pending measurement rather
        // than time a later retry from this bump.
        _latency.committed();
      }
    } finally {
      releasePrefetch();
    }
  }

  /// The freshness refresh `getToday` used to run before the first paint. The
  /// repository joins overlapping calls into one run, and `_refreshing` keeps
  /// this screen from asking twice; it is cleared in `finally` so a failed
  /// refresh cannot stop the next load from asking again. On landing, read
  /// again: the stored row now names today.
  final _refresh = TodayRefreshLatch();

  /// The refresh was asked and did not land (it failed, or the read after it
  /// is still pending): stop holding the building state and say what is
  /// absent. Cleared by every reload, which asks again.
  bool _refreshGaveUp = false;

  /// Another day. The switcher never strands you off the record — [DayNav]
  /// already restricts the arrows to [_days] — so this just re-loads for it.
  void _goDay(String day) {
    setState(() {
      final at = widget.now ?? pc.clock.now();
      final cycle = _d?.personalCycles.where((c) => c.id.value == day).firstOrNull;
      final current = Prefs.personalDayEnabled &&
          (day == todayLabel(at) || cycle?.contains(at) == true);
      _cycleId = Prefs.personalDayEnabled && !current ? (cycle?.id.value ?? day) : null;
      _day = !Prefs.personalDayEnabled ? homeSwitcherDay(day, now: widget.now)
          : current ? null : cycle?.scoreDay ?? cycle?.label ?? day;
      _d = null;
      _recordingsThrough = null;
      _loading = true;
    });
    _load();
  }



  int? _seenWakeEvidence;
  void _watchWakeEvidence(BuildContext c) {
    if (!Prefs.personalDayEnabled || widget.data != null) return;
    try {
      final revision = c.select<AppState, int>((a) => a.wakeEvidenceRevision);
      final changed = _seenWakeEvidence != null && _seenWakeEvidence != revision;
      _seenWakeEvidence = revision;
      if (changed) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _load();
        });
      }
    } catch (_) { /* A standalone gallery has no AppState. */ }
  }

  @override
  Widget build(BuildContext c) {
    _watchWakeEvidence(c);
    final p = P.of(c);
    final l = AppLocalizations.of(c);
    final loaded = _dataGeneration == HomeSnapshotStore.generation ? _d : null;
    // ONE SCREEN FOR EVERY STATE. No day yet (the first read is out, it failed,
    // or there is no repository) is the loaded screen with nothing in it, not a
    // different screen: the same cards in the same places, drawn empty. Each
    // card is keyed `card:<name>` so a layout check can hold them still.
    final d = loaded ?? const HomeData();
    final g = homeGreeting(widget.hour ?? DateTime.now().hour, l);

    // Nothing measured at all. It is also where a day of NO WEAR lands, because
    // the overnight block no longer borrows an older night to fill the rings
    // with. Those are two different days and the copy splits them on the one
    // fact that tells them apart: whether this install has ever scored a night.
    final noData = d.readiness.isEmpty &&
        d.sleepMin.isEmpty &&
        d.strain.isEmpty &&
        d.rhr.isEmpty &&
        d.steps.value == null &&
        d.calories.isEmpty;

    // Whether the switcher is showing today or a day stepped back onto —
    // gates the plan/live-workout copy below, which is about what to DO
    // today and reads as a stale instruction on a day already in the past.
    final isToday = _cycleId == null && (_day == null || _day == todayLabel());
    // The alarm is AppState's. Only TODAY's rings estimate toward it.
    final ringData =
        isToday ? d.withSleepInputs(
                alarm: nextAlarmOf(c) ?? d.nextAlarm,
                schedule: sleepScheduleOf(c) ?? d.sleepSchedule)
            : d;
    // A day with no measured data is not bare when tonight's estimate can be
    // made: a saved schedule or an armed alarm is something to show.
    final bare =
        noData && !(isToday && RingTrio.hasSleepEstimate(ringData, now: widget.now));
    // The stored row is another day's and today's refresh is still out: today
    // is being worked out, not empty. "No nights scored yet" here would be a
    // false empty state.
    final building = bare &&
        isToday &&
        widget.data == null &&
        d.refreshPending &&
        !_refreshGaveUp;

    // Until recovery can score for the first time: what arrives when.
    // Also while the readiness note still counts nights: missed nights push
    // the first score past the day-15 the count alone would show.
    final recoveryNightsLeft = needMoreNightsFromNote(d.readiness.note);
    final firstWeeks = isToday &&
        widget.data == null &&
        d.readiness.isEmpty &&
        (_days.length <= readinessCompositeMinBaseline ||
            recoveryNightsLeft != null);

    // The first-week guidance, counts from the analytics gates (never
    // invented). It is the longest thing the help strip says, so it is also
    // what the strip reserves room for in every other state.
    final strainDay = quietHrrMinDays + 1;
    final guidance = recoveryNightsLeft != null
        ? (l?.homeHelpFirstWeekCounting(
                l.homeRecoveryStartsIn(recoveryNightsLeft), strainDay) ??
            'Your first week: wear it to sleep. Recovery starts in '
                '$recoveryNightsLeft ${recoveryNightsLeft == 1 ? 'night' : 'nights'}'
                ', strain from day $strainDay.')
        : (l?.homeHelpFirstWeek(readinessCompositeMinBaseline + 1, strainDay) ??
            'Your first week: wear it to sleep. Recovery from night '
                '${readinessCompositeMinBaseline + 1}, strain from day $strainDay.');

    // WHAT THE HELP STRIP UNDER THE RINGS SAYS. It replaces the cards that
    // used to stand in for the rings (reading, failed, calculating, workout
    // hold, nothing yet, first weeks): the rings are always drawn, and this is
    // their one line of status or guidance. Null leaves the ring's own default
    // (the gaps' reasons, the "Why?" footer, the recovery update).
    RingHelp? help;
    if (_paused) {
      // Nothing is read: a paused day is neither a spinner nor an empty day.
      help = RingHelp(isToday ? pausedTodayText(c) : pausedOlderDaysText(c));
    } else if (loaded == null && _loading) {
      help = RingHelp.busy(l?.loadingHomeToday ?? 'Reading today');
    } else if (loaded == null && _failed) {
      help = RingHelp(
          '${isToday ? (l?.homeLoadFailedTitle ?? 'Today could not be read') : (l?.homeDayLoadFailedTitle(prettyDay(_day, l)) ?? '${prettyDay(_day, l)} could not be read')} · '
          '${l?.homeTryAgain ?? 'Try again'}', onTap: () {
        setState(() => (_loading = true, _failed = false));
        _load();
      });
    } else if (bare) {
      help = building
          ? RingHelp.busy(derivingOf(c)
              ? (l?.loadingCalculatingToday ?? 'Calculating today')
              : (l?.loadingWaitingToCalculateToday ??
                  'Waiting to calculate today'))
          : !isToday
              ? RingHelp('${l?.homeNoDataThisDayTitle ?? 'No data for this day'}. '
                  '${l?.homeNoDataThisDayBody ?? 'Nothing was recorded on this day.'}')
              : (widget.workoutLive ?? workoutLiveOf(c))
                  ? RingHelp('${l?.homeWorkoutHoldTitle ?? 'A workout is still running'}. '
                      '${l?.homeWorkoutHoldBody ?? 'Today fills in when you finish the workout.'}')
                  : derivingOf(c)
                      ? RingHelp.busy(l?.homeAnalyzingTitle ??
                          'Crunching last night\'s numbers')
                      : firstWeeks
                          ? RingHelp(guidance)
                          : RingHelp(d.heldOverNight == null
                              ? '${l?.homeNothingDerivedTitle ?? 'No nights scored yet'}. '
                                  '${l?.homeNothingDerivedBody ?? 'Wear the band tonight and open the app in the morning.'}'
                              : '${l?.homeNothingTodayTitle ?? 'Nothing recorded for today'}. '
                                  '${l?.homeNothingTodayBody(prettyDay(d.heldOverNight, l)) ?? 'Last scored night: ${prettyDay(d.heldOverNight, l)}.'}');
    } else if (!RingTrio.has(ringData, now: widget.now)) {
      // Some measurement exists but no ring can draw: say why, and the strip
      // is the door to the Readiness screen that can say more.
      final need = needMessageFromNote(d.readiness.note);
      final shortfall = need == null
          ? readinessInputShortfallNote(d.absentDiag) ??
              readinessUnstableBaselineNote(d.absentDiag?['note']?.toString())
          : null;
      help = RingHelp(
          need != null
              ? (l?.homeReadinessNeedBody(need) ??
                  '$need to know what normal looks like for you.')
              : shortfall ??
                  whyFromNote(d.readiness.note) ??
                  (l?.homeReadinessNoReason ?? 'No reading.'),
          onTap: () => go(c, ReadinessDetail(day: d.personalDay?.scoreDay ?? d.personalDay?.label ?? (isToday ? null : _day))));
    } else if (firstWeeks && d.drivers.isEmpty) {
      help = RingHelp(guidance);
    }

    // No sync button on this card either: Home's one sync control is the
    // only place Home starts a sync.
    final stale = staleInsightsCard(d.insightsStale, null, l);
    // Above the greeting, not below it: if the app had to rebuild the database
    // to start, that outranks anything else this screen has to say today.
    final rebuilt = dbRebuiltCard(dbRebuildOf(c), l);

    Widget card(String name, Widget child) =>
        KeyedSubtree(key: ValueKey('card:$name'), child: child);

    final String? held = isToday
        ? _holdText(c, _recordingsThrough,
            ringData.overnightAt ?? ringData.activityAt)
        : null;

    final pilotHeader = HomeHeaderOpening.enabledIn(c);
    final navDay = d.personalDay?.id.value ?? _cycleId ?? _day ?? d.dayId;
    final navDays = Prefs.personalDayEnabled
        ? d.personalCycles.reversed.map((cycle) => cycle.id.value).toList()
        : _days;
    final navLabels = personalDayNavLabels(d.personalCycles, d.personalMode, l);

    return DayNavigationFrame(selectedDay: _cycleId ?? _day ?? todayLabel(),
      onSelect: _goDay,
      child: PullToSync(reload: _load, child: tabRootList(
        physics: PullToSync.physics, padding: pad.copyWith(
        bottom: pad.bottom + DayNavigationFrame.clearance), children: [
      if (pilotHeader)
        card('header', HomeHeader(
          tab: HomeHeaderTab.today,
          day: navDay,
          dateLabel: d.personalDay?.label ?? _day ?? d.dayId,
          days: navDays,
          labels: navLabels,
          onDay: _goDay,
          now: widget.now,
          greeting: widget.hour == null ? null : g.word,
        ))
      else ...[
        if (d.sleepEdit case final status? when !status.isNone)
          SleepEditStatus(status: status),
        card('header', Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ScreenTitle(
              d.name == null || d.name!.isEmpty ? g.word : '${g.word}, ${d.name}',
              shortTitle: g.word,
              avatar: _homeAvatar(c, l),
            ),
            const HeaderRows(),
          ],
        )),
      ],
      const SizedBox(height: S.x5),
      // ── conditional cards, UNDER the header ──
      //
      // A rebuilt database can come and go.
      // The header is the same box in every state, so neither may sit above
      // it: that moved the title and first content against every other tab,
      // and left the first card flush
      // against the safe area.
      ?rebuilt,

      if (pilotHeader) ...[
        if (d.sleepEdit case final status? when !status.isNone)
          SleepEditStatus(status: status),
      ] else
        card('daynav', DayNav(day: navDay, days: navDays, labels: navLabels,
          onDay: _goDay, alwaysShow: true)),
      // (Held: the gap is inside the rings wrapper below, so the caption's tap
      // target can start at the day bar's edge.)
      if (held == null) const SizedBox(height: S.x3),
      // ── the three rings ──
      //
      // Recovery, strain and sleep, each a door into its own screen, ALWAYS
      // drawn: with nothing to show they are empty rings with a dash, and the
      // strip under them says why and what arrives when. They used to be
      // replaced by a status card, which made first launch a different layout
      // from the loaded one. The pipeline records why readiness came back
      // absent; that diagnostic is one tap away on the Readiness screen.
      _sinceWrap(
        c,
        held,
        since: _recordingsThrough,
        card(
        'rings',
        RingTrio(
          d: ringData,
          pending: _loading,
          failed: _failed,
          cacheDay: widget.data?.dayId ?? _day ?? todayLabel(),
          cacheFresh: loaded != null && !_loading && !_failed,
          readAt: _readAt,
          now: widget.now,
          since: _recordingsThrough,
          holdText: held,
          help: help,
          onOpen: (k) => go(
              c,
              switch (k) {
                HomeRingKind.recovery => ReadinessDetail(day: d.personalDay?.scoreDay ?? d.personalDay?.label ?? (isToday ? null : _day)),
                HomeRingKind.strain => DayStrainDetail(day: d.personalDay?.scoreDay ?? d.personalDay?.label ?? (isToday ? null : _day)),
                // The night the ring was drawn from, not last night. Today
                // stays null even after the switcher steps back onto it:
                // today's ring is the held-over night, and only the default
                // pick resolves to that one.
                HomeRingKind.sleep => SleepDetail(day: d.personalDay?.scoreDay ?? d.personalDay?.label ?? (isToday ? null : _day)),
              }),
        ),
      ),
      ),
      if (!bare) ...[
        // Right under the rings: a failed gesture comes first, the newest
        // undismissed one, one card at a time.
        if (gestureFailuresOf(c) case final failures?)
          GestureFailureCard(store: failures),
      ],
      const SizedBox(height: S.x3),
      // Natural Wake waits for "I'm up" directly above the activity review.
      // Home owns the following gap; an idle card contributes no space.
      ?snoozeCardFor(c),
      ?_naturalWakeCard(c),
      // Always there: "Review activities" with the count when something waits
      // (activities, marked moments, assumed water), else "Breakdown of your
      // day". It is the way into the day, so it has no second door below.
      if (!ImportFocus.active.value) card('detected', _detectedActivities(d, _day)),
      if (!ImportFocus.active.value)
        // CLAIM(personal-calendar-write): logs belong to the calendar instant
        // chosen in the logger [review_r1_test.dart], independent of navigation.
        if (d.personalDay != null || Prefs.personalDayEnabled)
          TrackQuickLog.at(initialAt: widget.now, observer: this)
        else
          TrackQuickLog(date: _day ?? d.dayId, observer: this),
      // Community asks: eligible or not, never part of the first-launch layout.
      if (!bare) const CommunityNudge(key: ValueKey('card:nudge')),

      // ── the rollup was withheld, not absent ──
      if (stale != null) ...[const SizedBox(height: S.x3), card('stale', stale)],

      // ── at a glance ──
      // In every state, the alarm first: resting HR, steps and energy are real
      // from night one, and until then each tile is a dash with the line that
      // says what fills it.
      card('glance',
          Section(l?.homeAtAGlance ?? 'At a glance',
              _glance(c, d, isToday: isToday))),

      // ── today's plan: only what the app can actually stand behind ──
      // Skipped on a past day — "3,000 steps left" or "aim for 11.4
      // strain" about a day already over is an instruction, not a fact.
      if (isToday)
        card('plan',
            Section(l?.homeTodaysPlan ?? "Today's plan", _plan(c, p, d))),

      // The coach, set up or not, on every ordinary or bare today. Not while
      // today is building: the figures landing above would push it down.
      if (isToday && !building) ...[
        const SizedBox(height: S.x4),
        card('coach', coachChip(c)),
      ],

      // The active wearable's day, cell by cell. LAST, because it exists only
      // on an install with an active wearable and arrives with the day read:
      // anywhere above the rings it would push the rings (drawn from the first
      // paint) down when it landed. At the foot it moves nothing. Nothing on a
      // WHOOP-only install, nor when the screen is handed its data.
      if (widget.data == null)
        card(
          'wearables',
          WearableCells.seeded(kHomeWearableRows,
              date: isToday ? null : _day,
              initialDevice: d.wearable == null
                  ? null
                  : wearableName(d.wearable!.adapterId),
              initialCells: d.wearable?.cells ?? const {}),
        ),
      const HelpEntry(topic: GuideTopic.today),
    ])),
    );
  }

  /// "Review activities" / "Breakdown of your day", handed the count read with
  /// the day so it is in its landed shape on the first paint. Keyed by what it
  /// copies once, so a new count (a reload after a review) needs a new card.
  static Widget _detectedActivities(HomeData d, String? day) =>
      DetectedActivitiesCard(
          key: ValueKey<(int?, bool, String?)>(
              (d.pendingActivities, d.pendingActivitiesFailed, day)),
          pendingCount: d.pendingActivities,
          loadFailed: d.pendingActivitiesFailed,
          day: day);

  /// The illness watch, on Home, at amber as well as red.
  ///
  /// Returns null on every ordinary day — green, or no state at all because the
  /// CUSUM has not got its 7 nights yet. Absence here is silence, not a card
  /// explaining that nothing is wrong: "you are not getting sick" is not an
  /// observation worth a slot, and a watch that renders daily stops being read.
  ///
  /// The tap goes to the resting-heart-rate chart rather than Health's copy of
  /// this card, because the chart is the EVIDENCE — the watch reads that one
  /// series, so the honest answer to "why are you telling me this" is to show
  /// it. Health keeps its own fuller card; this is not a duplicate route to the
  /// same words, it is a shorter road to the number underneath them.
  ///
  /// [today] is the WALL-CLOCK day at build time, not the loaded payload's: a
  /// payload loaded yesterday and rebuilt today with no new sync has aged a
  /// day all the same.
  static Widget? _bodyWatch(BuildContext c, HomeData d, String today) {
    final state = d.illnessState;
    if (state == null || state == 'green') return null;
    // The watch publishes the newest SETTLED night, which after days off the
    // wrist is days old, and the red title carries no date. Same freshness
    // rule as the push: older verdicts live in Observations, not on Home.
    final day = d.illnessDay;
    if (day == null || !isRecentFindingDate(day, today: today)) return null;
    final l = AppLocalizations.of(c);

    final sameNight = day == today;
    final z = d.illnessZ;

    return WhyRow(
        id: 'observation', color: state == 'red' ? C.red : C.orange, icon: LucideIcons.heartPulse,
        title: state == 'red'
            ? (l?.homeIllnessRedTitle ?? 'Recent nights add up to a raised resting heart rate')
            : sameNight
                ? (l?.homeIllnessAmberSameNight ?? 'Last night sat outside your normal range')
                : (l?.homeIllnessAmberOtherNight(prettyDay(d.illnessDay, l)) ??
                    '${prettyDay(d.illnessDay, l)} sat outside your normal range'),
        body:
          '${z == null ? (l?.homeIllnessBodyNoZ ?? 'Your resting heart rate has been above your usual over recent nights. A pattern, not a cause.') : (z >= 0 ? (l?.homeIllnessBodyAbove ?? 'Recent nights put your resting heart rate above your usual. That night was above it too. A pattern, not a cause.') : (l?.homeIllnessBodyBelow ?? 'Recent nights together put your resting heart rate above your usual, though that night alone was below it. A pattern, not a cause.'))} ${l?.homeIllnessAdvice ?? 'Worth noting if it continues past a couple of days.'}',
        onTap: () => go(c, const MetricDetail('resting_hr')),
      );
  }

  /// The rings card, wrapped when the results are held: a Stack of (the gap
  /// above the card + the card) and a transparent 44 pt target at its top. The
  /// wrapper owns the whole target, so nothing clips its hit test; it starts at
  /// the day bar's edge and ends two points above the dials. Row and target grow
  /// together with the text scale.
  Widget _sinceWrap(BuildContext c, String? hold, Widget card,
      {DateTime? since}) {
    if (hold == null || since == null) return card;
    final l = AppLocalizations.of(c);
    final row = RingTrio.sinceRowHeight(c);
    final text = l?.homeSinceTime(DateFormat('HH:mm').format(since)) ??
        'since ${DateFormat('HH:mm').format(since)}';
    return Stack(children: [
      Column(children: [const SizedBox(height: S.x3), card]),
      Positioned(
          key: const ValueKey('home-since-target'),
          top: 0,
          left: S.x4,
          right: S.x4,
          height: row + 26,
          child: Pressable(
              semanticLabel: '$text. $hold',
              onTap: () => _explain(c, hold),
              child: const SizedBox.expand())),
    ]);
  }

  void _explain(BuildContext c, String hold) => showDialog<void>(
      context: c,
      builder: (dc) => AlertDialog(
            content: Text(hold),
            actions: [
              TextButton(
                  onPressed: () => Navigator.of(dc).pop(),
                  child: Text(MaterialLocalizations.of(dc).okButtonLabel)),
            ],
          ));

  Widget _glance(BuildContext c, HomeData d, {required bool isToday}) {
    final l = AppLocalizations.of(c);
    Widget detail(String key) => isToday || _day == null
        ? MetricDetail(key) : metricDayScreen(key, _day!);
    final cards = <Widget>[];
    // Every tile reserves two caption lines, so a tile that is a dash today and
    // a reading tomorrow is the same box both ways.
    const lines = 2;

    // The next alarm is not a reading of the day, so only today carries it —
    // "Tomorrow 07:30" under a day already over would be about a different day.
    // First, in every state: "Not set / Set an alarm" is a real answer.
    if (isToday) {
      if (alarmArmOfContext(c) case final (DateTime?, AlarmArmState) a) {
        cards.add(alarmGlanceCard(c, a.$1, a.$2));
      }
    }

    // Resting heart rate comes off the SAME overnight block readiness does, and
    // it cannot be an older night — the loader refuses those — so every tile in
    // this row is today's and none of them needs a date.
    final notRecorded = l?.dayTimelineNotRecorded ?? 'Not recorded';
    final fillsNight = isToday ? (l?.homeGlanceFillsNight ?? 'Fills after a scored night') : notRecorded;
    final fillsMove = isToday ? (l?.homeGlanceFillsMove ?? 'Fills as you move') : notRecorded;
    cards.add(d.rhr.isEmpty
        ? SignalCard(LucideIcons.heart, C.red, l?.homeHeartRate ?? 'Heart rate', '—',
            reserveUnit: 'bpm',
            sub: fillsNight,
            subMinLines: lines,
            onTap: () => go(c, detail('resting_hr')))
        : SignalCard(LucideIcons.heart, C.red, l?.homeHeartRate ?? 'Heart rate',
            '${d.rhr.value!.round()}',
            unit: 'bpm',
            sub: l?.homeRestingSub ?? 'Resting',
            subMinLines: lines,
            onTap: () => go(c, detail('resting_hr'))));
    // Zero steps is a real reading — an unmoved counter — and renders as 0.
    // Only a counter that never reported is a dash.
    cards.add(SignalCard(
      LucideIcons.footprints,
      C.green,
      l?.homeSteps ?? MetricLabels.steps,
      d.steps.value == null ? '—' : thousands(d.steps.value),
      // The sensor rides the line that is already there rather than adding a
      // row: the day is resolved per window now, so "8,412" can be the strap's
      // count, the phone's, or both, and the card has to say which. The split
      // behind a mixed day is on Nerd stats, one tap down.
      sub: d.steps.value == null
          ? fillsMove
          : [
              if (d.stepGoal > 0)
                l?.homeStepsPercentGoal(
                        ((d.steps.value! / d.stepGoal) * 100).clamp(0, 999).round()) ??
                    '${((d.steps.value! / d.stepGoal) * 100).clamp(0, 999).round()}% of goal',
              ?stepSensorLabel(d.steps, l),
            ].join(' · '),
      subMinLines: lines,
      onTap: () => go(c, detail('steps')),
      // The ring's 20 pt slot is kept when there is no ring, so the tile is the
      // same height with and without it.
      trailing: d.steps.value == null || d.stepGoal <= 0
          ? const SizedBox(width: 20, height: 20)
          : SizedBox(
              width: 20,
              height: 20,
              child: CustomPaint(
                painter: Ring(d.steps.value! / d.stepGoal, C.green,
                    P.of(c).track,
                    stroke: 3, solid: true, background: P.of(c).card),
              ),
            ),
    ));
    cards.add(d.calories.isEmpty
        ? SignalCard(LucideIcons.flame, C.orange,
            l?.homeActiveEnergy ?? 'Active energy', '—',
            sub: fillsMove,
            subMinLines: lines,
            onTap: () => go(c, detail('calories')))
        : SignalCard(LucideIcons.flame, C.orange,
            l?.homeActiveEnergy ?? 'Active energy',
            thousands(d.calories.value),
            unit: 'kcal',
            sub: d.caloriesTotal.value == null
                ? (l?.homeCaloriesEstimated ?? 'Estimated')
                : (l?.homeCaloriesTotal(thousands(d.caloriesTotal.value)) ??
                    '${thousands(d.caloriesTotal.value)} total'),
            subMinLines: lines,
            // Each figure carries its OWN provenance: the active number beside
            // the unit, the total on the caption it is printed in.
            olderId: 'calories',
            olderVersion: d.calories.fromOlderVersion,
            olderReason: d.calories.olderVersionReason,
            olderTotalVersion: d.caloriesTotal.value == null
                ? null
                : d.caloriesTotal.fromOlderVersion,
            olderTotalReason: d.caloriesTotal.olderVersionReason,
            onTap: () => go(c, detail('calories'))));

    return Column(children: [
      for (var i = 0; i < cards.length; i += 2) ...[
        if (i > 0) const SizedBox(height: S.x3),
        // IntrinsicHeight, because `stretch` inside a ListView asks for an
        // infinite height. The two cards in a row must match: a short card
        // beside a tall one reads as a layout bug, not as less data. An odd
        // last card takes the whole width rather than half of it with a hole.
        if (i + 1 >= cards.length)
          cards[i]
        else
          IntrinsicHeight(
            child:
                Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Expanded(child: cards[i]),
              const SizedBox(width: S.x3),
              Expanded(child: cards[i + 1]),
            ]),
          ),
      ],
    ]);
  }


  Widget _plan(BuildContext c, P p, HomeData d) {
    final l = AppLocalizations.of(c);
    final rows = <Widget>[];

    // THREE FIXED ROWS, in every state: movement, training, sleep. A row with
    // nothing to say is a dash, so the card is the same card first launch and
    // loaded. (It used to hold only the rows that had something, or a status
    // card when none did.)
    final stepsLeft = d.steps.value == null
        ? null
        : (d.stepGoal - d.steps.value!).round();
    final movement = l?.homeMovement ?? 'Movement';
    if (stepsLeft != null && stepsLeft > 0) {
      rows.add(_row(
          p,
          LucideIcons.footprints,
          C.green,
          l?.homeStepsLeft(thousands(stepsLeft)) ?? '${thousands(stepsLeft)} steps left',
          movement,
          l?.homeGoalSteps(thousands(d.stepGoal)) ?? 'Goal ${thousands(d.stepGoal)}',
          false));
    } else if (stepsLeft != null) {
      rows.add(_row(p, LucideIcons.footprints, C.green,
          l?.homeStepGoalMet ?? 'Step goal met',
          movement, l?.actionDone ?? 'Done', true));
    } else {
      rows.add(_row(p, LucideIcons.footprints, C.green, '—', movement, '', false));
    }

    final target = d.strainTarget;
    if (target != null && target['value'] is num) {
      final aim = target['value'] as num;
      // The strain ring is on this screen now, so a row still saying "aim for
      // 11.4" beside a ring reading 14.2 is a plan the day already overtook.
      // Same shape the step goal above it has always had.
      final met = (d.strain.value ?? -1) >= aim;
      rows.add(_row(
          p,
          LucideIcons.zap,
          C.purple,
          met
              ? (l?.homeStrainTargetMet ?? 'Strain target met')
              : (l?.homeAimForStrain(displayFixed(aim, 1)) ??
                  'Aim for ${displayFixed(aim, 1)} strain'),
          // Built on a wearable's estimated TRIMP: say so.
          [
            l?.homeTraining ?? 'Training',
            if (target['estimated'] == true) l?.wearableEstimated ?? 'Estimated',
          ].join(' · '),
          met
              ? (l?.actionDone ?? 'Done')
              : '${_fixed1OrEmpty(target['low'])}–'
                  '${_fixed1OrEmpty(target['high'])}',
          met));
    } else {
      rows.add(_row(p, LucideIcons.zap, C.purple, '—',
          l?.homeTraining ?? 'Training', '', false));
    }

    final need = d.sleepNeedMin.value;
    if (need != null) {
      rows.add(_row(
          p,
          LucideIcons.bedDouble,
          C.blue,
          l?.homeSleepNeedRow(hm(need)) ?? '${hm(need)} of sleep',
          l?.homeTonight ?? 'Tonight',
          d.bedtime.value == null
              ? (l?.homeNeed ?? 'Need')
              : (l?.homeBedTime(clock(d.bedtime.value)) ?? 'Bed ${clock(d.bedtime.value)}'),
          false));
    } else {
      rows.add(_row(p, LucideIcons.bedDouble, C.blue, '—',
          l?.homeTonight ?? 'Tonight', '', false));
    }

    final planBody = Surface(
      pad: const EdgeInsets.symmetric(horizontal: S.x4, vertical: S.x2),
      child: Column(children: [
        for (var i = 0; i < rows.length; i++) ...[
          if (i > 0) Divider(color: p.line, height: 1),
          rows[i],
        ],
      ]),
    );

    return Column(children: [
      planBody,
      const SizedBox(height: S.x3),
      _briefingDoor(c, d),
    ]);
  }

  /// The only quick way into [AiBriefingScreen] used to be the notification
  /// that fires when a briefing is ready — dismiss or miss it, and the
  /// screen was two non-obvious taps deep behind Coach's overflow menu
  /// instead (see EDGE-14). Shown unconditionally, not gated on AI/BYOK
  /// being configured: the screen itself already has a graceful
  /// "no model set up" state with its own way to fix that, so gating here
  /// would just duplicate that door rather than simplify anything.
  /// Re-run on every call rather than cached by the caller: Home is kept
  /// alive by the shell's `IndexedStack` (see revision.dart), so a build can
  /// sit for hours without rerunning. Resolving once at build time and
  /// capturing the result in the row's `onTap` closure would let a stale
  /// morning/evening decision — or a briefing written in the background
  /// after that build — survive across the 17:00 boundary until Home
  /// happens to rebuild for an unrelated reason.
  ({BriefingPeriod period, Briefing? briefing}) _resolveBriefingNow(HomeData d) {
    final period = currentBriefingPeriod(DateTime.now());
    return resolveBriefingToShow(
      period,
      BriefingStore.read(period, day: d.dayId),
      BriefingStore.read(BriefingPeriod.morning, day: d.dayId),
    );
  }

  Widget _briefingDoor(BuildContext c, HomeData d) {
    final l = AppLocalizations.of(c);
    final cached = _resolveBriefingNow(d).briefing;
    return detailLinkRow(
      c,
      LucideIcons.sparkles,
      l?.homeBriefingTitle ?? 'Briefing',
      cached?.oneLiner == 'Nothing stood out tonight.'
          ? uiText(c, cached!.oneLiner)
          : cached == null
              ? (l?.homeBriefingSubtitleEmpty ?? 'Tap to write today\'s summary')
              // An asterisk when the note drew on an older calculation; the
              // footnote on the briefing itself names the version.
              : '${cached.oneLiner}${cached.olderVersions.isEmpty ? '' : '*'}',
      () async {
        // Resolved fresh at tap time via _resolveBriefingNow, not read from
        // the value above — see that method's doc for why.
        //
        // Writing a briefing (BriefingStore.write, in briefing_engine.dart)
        // does not bump AppState.insightsRevision, so RevisionReload's
        // automatic reload never fires for it — awaiting the route and
        // reloading on return is the only way this row picks up a briefing
        // written during the visit instead of showing stale/empty text until
        // some UNRELATED revision bump happens to refresh Home.
        await go(c, AiBriefingScreen(period: _resolveBriefingNow(d).period));
        if (mounted) reload();
      },
    );
  }

  Widget _row(P p, IconData i, Color col, String title, String kind,
          String meta, bool done) =>
      Padding(
        padding: const EdgeInsets.symmetric(vertical: S.x3),
        child: Row(children: [
          Container(
            width: 34,
            height: 34,
            decoration:
                BoxDecoration(color: p.wash(col), borderRadius: R.rSm),
            child: Icon(i, size: 16, color: p.on(col)),
          ),
          const SizedBox(width: S.x3),
          Expanded(
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(kind, style: F.over.copyWith(color: p.ink3)),
                  const SizedBox(height: 2),
                  Text(title, style: F.body.copyWith(color: p.ink)),
                ]),
          ),
          const SizedBox(width: S.x2),
          Text(meta,
              textAlign: TextAlign.right,
              style: F.cap.copyWith(
                  color: done ? p.on(C.green) : p.ink3,
                  fontWeight: done ? FontWeight.w600 : FontWeight.w400)),
        ]),
      );


  /// Brings Home back to today when the app returns from the background.
  /// See [_onReturnFromBackground].
  AppLifecycleListener? _lifecycle;

  /// Today's label, the wall time and a running stopwatch, all taken as the
  /// app went to the background (see [homeAwayFor]). The label catches
  /// midnight.
  String? _dayAtHide;
  DateTime? _hiddenAt;
  final Stopwatch _away = Stopwatch();

  void _onHide() {
    _dayAtHide = todayLabel(widget.now ?? debugHomeWallClock());
    _hiddenAt = debugHomeWallClock();
    _away
      ..reset()
      ..start();
  }

  /// COMING BACK LATER MEANS TODAY. Home is kept alive in the tab stack, so a
  /// day stepped back onto used to survive the app going to the background —
  /// overnight, too — and the next morning opened on that old day while every
  /// detail screen behind it opened on today. A quick trip to another app and
  /// back keeps the day (see [homeReturnsToToday]). `onRestart` fires only on
  /// the way back from hidden (backgrounded), not for Control Center or a
  /// permission sheet, which leave the app merely inactive.
  ///
  /// It also reloads when the switcher was already on today: a day that rolled
  /// over while the app was backgrounded moves no database revision, so
  /// nothing else would re-read it.
  ///
  /// A past day on screen is dropped before the read, not after it: kept, its
  /// rings would sit under today's header while the read runs, and stay there
  /// for good if the read failed, since the error card only shows with no day.
  void _onReturnFromBackground() {
    if (!mounted) return;
    final hiddenAt = _hiddenAt;
    final wall = hiddenAt == null
        ? Duration.zero
        : debugHomeWallClock().difference(hiddenAt);
    final away = homeAwayFor(wall: wall, monotonic: _away.elapsed);
    _away.stop();
    _hiddenAt = null;
    final back = homeReturnsToToday(
        dayAtHide: _dayAtHide,
        dayNow: todayLabel(widget.now ?? debugHomeWallClock()),
        away: away);
    _dayAtHide = null;
    // A past day kept after a short absence needs no read here: if its data
    // changes, the database revision reloads it like any other day.
    if (_day != null && !back) return;
    setState(() {
      _day = null;
      _cycleId = null;
      if (_d?.dayId != todayLabel(widget.now)) {
        _d = null;
        _loading = true;
      }
    });
    _load();
  }
}

/// The coach's one door on Today. It used to be an icon that appeared only
/// once a model was configured, so a new user never learned there was a
/// coach. Not set up, the chip says what it is for and opens the setup.
Widget coachChip(BuildContext c) {
  final p = P.of(c);
  final l = AppLocalizations.of(c);
  final ready = coachReady(c);
  final text = ready
      ? (l?.homeAskCoach ?? 'Ask the coach')
      : (l?.homeCoachSetUpChip ?? 'Set up the coach');
  return Align(
    alignment: Alignment.centerLeft,
    child: Pressable(
      semanticLabel: text,
      onTap: () => go(c, ready ? const CoachScreen() : const CoachSetup()),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: S.x4, vertical: S.x3),
        decoration:
            BoxDecoration(color: p.wash(kCoachAccent), borderRadius: R.rPill),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(LucideIcons.sparkles, size: 16, color: p.on(kCoachAccent)),
          const SizedBox(width: S.x2),
          Flexible(
            child: Text(text,
                style: F.cap.copyWith(
                    color: p.on(kCoachAccent), fontWeight: FontWeight.w600)),
          ),
        ]),
      ),
    ),
  );
}


/// The card Home shows instead of "Sync the band" when no band is paired, or
/// null when one is (or there is no AppState above us). Onboarding's "Skip for
/// now" opens the app with nothing paired; a sync then returns at once, the
/// tap grace held "Connecting to your band" up for 20 s over nothing, and
/// nothing on Home pointed at pairing.
Widget? noBandCard(BuildContext c, AppLocalizations? l) {
  try {
    if (c.read<AppState>().isPaired) return null;
  } catch (_) {
    return null;
  }
  return StatusCard(
    l?.devicesNoBandPaired ?? 'No band is paired',
    l?.pairingSkipNote ??
        'The app opens without a band. Nothing is measured until one is paired.',
    fix: l?.devicesPairABand ?? 'Pair a band',
    icon: LucideIcons.watch,
    onFix: () => goto(c, const RePair()),
  );
}

/// TODAY'S OWN NIGHT while its drain is still arriving (#638), or an empty
/// metric when `getToday` did not send one.
///
/// `getToday` withholds today's overnight block until it settles (#448), which
/// is what keeps a partial night's readiness off this screen. Sleep is a
/// different question: the Sleep tab has always shown that same stored row, so
/// Home was the only surface that said nothing for an hour after waking — or
/// twelve, when the band stopped recording at wake. The repository serves that
/// night's sleep summary on its own key while it is provisional, and nothing on
/// the recovery side reads it, so readiness, HRV and resting HR stay withheld
/// exactly as #578 left them.
Metric provisionalSleepOf(Map<String, dynamic> today) {
  final b = today['sleep_provisional'];
  if (b is! Map || b['provisional'] != true) return Metric.empty;
  final asleep = combinedSleepAsleepMin(b.cast<String, dynamic>());
  final duration = b['duration_min'];
  return Metric.parse(duration is Map ? {...duration, 'value': asleep} : asleep);
}

/// Epoch seconds → "11:08 PM" / "23:08" in the device zone.
/// When a carried wear figure was last computed (#450), as seen from the day
/// on screen ([shownDay], a local label): a clock alone when it fell on that
/// day, otherwise the date too. A past day's carried wear can date from a
/// later day's sync, and "08:00" under that past day would name the wrong one.
String asOfText(num ts, String shownDay, [AppLocalizations? l]) {
  final day = dayLabelOf(DateTime.fromMillisecondsSinceEpoch(ts.round() * 1000));
  return day == shownDay
      ? clockOfTs(ts)
      : '${prettyDay(day, l)} ${clockOfTs(ts)}';
}

String _fixed1OrEmpty(Object? v) => v is num ? displayFixed(v, 1) : '';

/// The word for the two states a night passes through before it is final:
/// still asleep, then finishing up. Null once the state is final, so each
/// caller falls through to whatever it says itself.
///
/// ONE mapping for both rings on the card: the sleep note and the recovery ring
/// describe the SAME night, so they must not say two different things about it
/// at 03:00 (#739). `night_in_progress` also covers the issue's 08:40 case,
/// because a wake the edge has not run 30 min past is not a confirmed wake.
String? recoveryStateWord(Object? state, AppLocalizations? l) =>
    switch (state) {
      'night_in_progress' => l?.homeRecoverySleeping ?? 'Sleeping…',
      'provisional' => l?.homeRecoveryFinishingUp ?? 'Finishing up',
      _ => null,
    };

/// What Home's switcher stores for [day]: null when it is today, so "today"
/// keeps following the clock. Home lives in the shell's IndexedStack and is
/// never disposed — a literal today's date stored by "Back to today" turned
/// into yesterday at midnight, and the tab silently became a past-day view
/// (no plan, no alarm, pull-to-refresh no longer synced).
String? homeSwitcherDay(String day, {DateTime? now}) =>
    day == todayLabel(now) ? null : day;

/// How long the app has to be away before Home gives up the day it was on.
/// A quick switch to another app and back keeps the place; a longer absence
/// means the past day is no longer what the user came back for.
const kHomeKeepDayAway = Duration(minutes: 30);

/// Whether Home drops a past day for today on the way back from the
/// background: after [kHomeKeepDayAway], or when the calendar day changed
/// while away (a day stepped back onto on Friday evening is not what Saturday
/// morning opens on). [dayAtHide] null means the leave was never seen, so
/// the absence is unknown and today wins.
bool homeReturnsToToday({
  required String? dayAtHide,
  required String dayNow,
  required Duration away,
}) =>
    dayAtHide == null || dayAtHide != dayNow || away >= kHomeKeepDayAway;

/// How long the app was away, from both clocks Home keeps: the longer one.
/// The [monotonic] stopwatch stops while the phone sleeps, so a locked
/// phone reads short on it; the [wall] clock can be set back while away.
Duration homeAwayFor({required Duration wall, required Duration monotonic}) =>
    wall > monotonic ? wall : monotonic;

/// The wall clock Home reads for an absence; tests move it.
DateTime _homeWallClock() => DateTime.now();
@visibleForTesting
DateTime Function() debugHomeWallClock = _homeWallClock;
