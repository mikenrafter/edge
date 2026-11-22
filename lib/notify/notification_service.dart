import '../util/callable.dart';
import 'package:flutter/foundation.dart';
import 'dart:async';
import '../haptics/band_queue.dart' show kAlertHandoffKey;
import 'alert_policy.dart';
import 'alert_rule.dart';
import 'notification_prefs.dart';
import 'reminder_sleep_gate.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_timezone/flutter_timezone.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;
import 'notification_event.dart';
import 'notification_ids.dart';
import 'package:flutter/widgets.dart' show Locale;
import 'package:android_intent_plus/android_intent.dart';
import 'package:geolocator/geolocator.dart' show Geolocator;
import 'package:package_info_plus/package_info_plus.dart';
import '../l10n/app_localizations.dart';
import '../l10n/display_text.dart';
import '../state/locale_controller.dart';

// notification_service.dart — the ONE place OS-level notifications are presented.
//
// It is source-agnostic: device alerts (battery/charging), derive-driven insights
// (illness, recovery), and scheduled nudges (wind-down, weekly recap, move) all
// flow through here. NotificationCenter decides *whether* to fire; this class is
// purely the OS presentation + scheduling layer.
//
// Design guarantees:
//   • Two gates, two rules. NotificationPrefs.shouldFireOs decides what may be
//     PRESENTED, and holds the three-class rule there. [schedulableIds] decides
//     what may be SCHEDULED — the OS fires a zonedSchedule with no Dart
//     running, so the presentation gate never sees one, and a scheduled slot is
//     allowed on a different test: the user asked for it by name, at a time or
//     interval they picked, and it has something to say when it fires.
//   • One channel per category (NotifCategory) so Android users mute each kind
//     independently. The `health` channel is max-importance (illness alerts).
//   • Notification ids are partitioned by NotificationEvent.osId; fixed device +
//     scheduled-reminder ids live in disjoint low bands (< 3000).
//   • One init, one permission prompt.
//   • Local + scheduled only — NO FCM/APNs (this app is cloud-free by design).
//     `kServerIdBase` stays reserved-but-unused for any future push layer.
//
// Tap routing: a tapped notification's payload (a deep-link route) is pushed onto
// [taps]; AppState listens and navigates.




/// The next wall-clock instant at [hour]:[minute] — optionally the next
/// [weekday] — strictly after [now], in [now]'s own timezone.
///
/// CALENDAR arithmetic, never an absolute [Duration]. `d.add(const
/// Duration(days: 1))` adds exactly 24 hours of ELAPSED time, which is NOT "the
/// same wall-clock time tomorrow" across a DST transition: a Sunday-18:00
/// weekly recap computed over a spring-forward landed at 19:00 (and 17:00 over
/// a fall-back), and the bedtime/hydration dailies drifted the same hour.
/// Rebuilding the [tz.TZDateTime] from its calendar fields pins the wall-clock
/// time and lets the tz database resolve whatever offset that day carries.
@visibleForTesting
tz.TZDateTime nextInstanceOf(
  tz.TZDateTime now,
  int hour,
  int minute, {
  int? weekday,
}) {
  final loc = now.location;
  tz.TZDateTime at(int y, int m, int d) =>
      tz.TZDateTime(loc, y, m, d, hour, minute);
  var d = at(now.year, now.month, now.day);
  if (weekday != null) {
    // Bounded: any weekday is at most 6 calendar days away.
    for (var i = 0; i < 7 && d.weekday != weekday; i++) {
      d = at(d.year, d.month, d.day + 1);
    }
  }
  if (!d.isAfter(now)) {
    d = at(d.year, d.month, d.day + (weekday != null ? 7 : 1));
  }
  return d;
}

/// The same wall-clock time on the following calendar day (DST-safe — see
/// [nextInstanceOf]).
@visibleForTesting
tz.TZDateTime nextCalendarDay(tz.TZDateTime d) =>
    tz.TZDateTime(d.location, d.year, d.month, d.day + 1, d.hour, d.minute);

/// Notification permission as the wearer can act on it (App updates screen).
enum ReleaseAlertAccess { granted, denied, channelMuted }

class NotificationService {
  NotificationService._();
  static final NotificationService instance = NotificationService._();

  final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();
  bool _inited = false;
  bool _tzdbLoaded = false;
  bool? _granted;

  /// Deep-link routes from tapped notifications. AppState listens & navigates.
  final StreamController<String> _taps = StreamController<String>.broadcast();
  Stream<String> get taps => _taps.stream;

  // ── Channels (one per category — keep them disjoint) ────────────────────────
  static const AndroidNotificationChannel _updatesChannel =
      AndroidNotificationChannel(
    'app_updates',
    'App updates',
    description: 'Opted-in GitHub release announcements',
  );

  static const AndroidNotificationChannel _deviceChannel =
      AndroidNotificationChannel(
    'device_alerts',
    'Device alerts',
    description: 'Band battery and charging',
    importance: Importance.high,
  );
  static const AndroidNotificationChannel _healthChannel =
      AndroidNotificationChannel(
    'health',
    'Health alerts',
    description: 'Illness, unusual physiology and temperature signals',
    importance: Importance.max,
  );
  static const AndroidNotificationChannel _recoveryChannel =
      AndroidNotificationChannel(
    'recovery',
    'Recovery',
    description: 'Your daily recovery score',
    importance: Importance.defaultImportance,
  );
  static const AndroidNotificationChannel _remindersChannel =
      AndroidNotificationChannel(
    'reminders',
    'Reminders',
    description: 'Wind-down, movement nudges, goals and weekly recaps',
    importance: Importance.defaultImportance,
  );

  // ── Fixed ids: device alerts + scheduled reminders (disjoint low band) ───────
  static const int idLowBattery = 1001;
  static const int idCharging = 1002;
  static const int idWindDown = 2002; // scheduled daily ("time to sleep")
  static const int idWeeklyRecap = 2003; // scheduled weekly
  static const int idJournalLog = 2004; // scheduled daily ("log your day")
  static const int idMorningBrief = 2005; // scheduled daily (AI morning briefing)
  static const int idEveningBrief = 2006; // scheduled daily (AI evening recap)
  static const int idAlarmLatchFailed = 2007; // immediate ("alarm not confirmed")
  static const int idAlarmNightCheck = 2008; // scheduled daily, one-shot 19:00
  static const int idSnoozeBackstop = 2009; // one-shot at a snooze's due time
  static const int idStillness = 2200; // provisional one-shot ("time to move", issue #123)
  static const int idCheckIn = 2201; // daily ("how was today?" → the journal)

  /// Slot band [idMedsBase .. idMedsBase + maxMedSlots) — one ONE-SHOT per
  /// scheduled dose that is still upcoming, armed by
  /// [NotificationCenter.scheduleStandingReminders] from the user's own
  /// `med_def` schedule. One-shot rather than a daily repeat because whether a
  /// dose is still due changes every day and a repeat cannot know: it would go
  /// on asking for a dose already taken, which is the fastest way to get every
  /// notification in the app turned off. Re-armed on each foreground pass.
  static const int idMedsBase = 2300;
  static const int maxMedSlots = 12;

  /// Slot band [idExperimentBase .. +maxExperimentSlots) — one ONE-SHOT per
  /// upcoming assigned day of a running N-of-1 experiment, armed by
  /// [ExperimentReminders.refresh] and cleared the moment no experiment has an
  /// assignment ahead (ended, stopped, or the track was turned off).
  static const int idExperimentBase = 2400;
  static const int maxExperimentSlots = 28; // a 4 week experiment, one per day

  /// Slot band [idWaterBase .. idWaterBase + maxWaterSlots) — one daily-repeating
  /// OS notification per hydration slot, armed by
  /// [NotificationCenter.scheduleStandingReminders] from the SAME slot list the
  /// strap buzz uses, so the two land together. The buzz alone was not a
  /// reminder: it needs a live BLE link and a live isolate, so a band in a
  /// drawer or an app the OS killed meant nothing happened at all. Do not reuse
  /// these ids for anything else.
  static const int idWaterBase = 2100;
  // Up to 40 water slots (upstream #835), inside the shared pending budget:
  // [NotificationCenter.waterBudget] gives water what the cap leaves after
  // alarm, medication and the wind-down / check-in singletons, and experiments
  // take what water leaves ([experimentBudget]).
  static const int maxWaterSlots = 40;

  /// Reserved for a future server/push layer (unused — app is cloud-free).
  static const int kServerIdBase = 2000;

  /// The OS scheduler's allow-list.
  ///
  /// [NotificationPrefs.shouldFireOs] gates what may be PRESENTED; a
  /// `zonedSchedule` never passes through it (the OS fires those with no Dart
  /// running), so what may be SCHEDULED is gated here instead.
  ///
  /// The rule this enforces is not "three classes" — it is that a scheduled
  /// slot must be one the user ASKED FOR by name, with a time or an interval
  /// they chose, and must have something to say when it fires:
  ///   • [idWeeklyRecap] — armed only for a week that actually contained a
  ///     finding.
  ///   • the hydration band ([isWaterSlot]) — armed only while the water
  ///     reminder is switched on, at the interval the user picked.
  ///   • [idEveningBrief] — armed only when the nightly sweep found something
  ///     unusual for this user, and its body IS the finding.
  ///   • [idSnoozeBackstop] — armed only while a main-alarm snooze is pending,
  ///     at its due time, and cancelled the moment it ends (dismissed, or a
  ///     wake confirmed). It is the user's own alarm: a suspended phone cannot
  ///     run the snooze's timer, the OS can still post this. Quiet hours do not
  ///     apply, as for the alarm itself.
  ///   • [idStillness] — armed only while `NotificationPrefs.movementEnabled`
  ///     is on (opt-in, off by default), and only by two hours of no movement
  ///     in the band's own live IMU. Its body IS that measurement. It was
  ///     refused here for as long as it had no switch, which is the real reason
  ///     issue #123 never fired: the cancel on every foreground resume was the
  ///     visible half, but `scheduleOnce` had been dropping it at this gate
  ///     before the cancel ever mattered.
  ///   • [idCheckIn] — armed only while `NotificationPrefs.checkInEnabled` is
  ///     on (opt-in, off by default), at a time derived from the user's own
  ///     bedtime, and NOT armed for a day whose self-report is already
  ///     written.
  ///   • the medication band ([isMedSlot]) — armed only while
  ///     `NotificationPrefs.medsEnabled` is on, at the times in the user's own
  ///     `med_def` schedule, and only for a dose still upcoming.
  ///   • the experiment band ([isExperimentSlot]) — armed only for a day the
  ///     wearer's own running experiment assigned, while reminders are on.
  ///   • [idWindDown] — armed only from a LEARNED bedtime (Sleep Coach), never
  ///     a population fallback, and only while `windDownEnabled` is on.
  ///   • [idMorningBrief] — armed by `aiReminderPlan` only for a user with a
  ///     BYOK key AND their own AI morning switch on. Its body is static (the
  ///     constraint above: no model text in the schedule); the screen it opens
  ///     computes on arrival.
  /// The AI journal prompt ([idJournalLog]) is none of those and is still
  /// refused. Its caller keeps CANCELLING, which is how an upgrade cleans out
  /// whatever an older build left standing.
  static const Set<int> schedulableIds = {
    idWeeklyRecap,
    idEveningBrief,
    idMorningBrief,
    idWindDown,
    idStillness,
    idCheckIn,
    idAlarmNightCheck,
    idSnoozeBackstop,
  };

  /// Whether [id] is one of the hydration slots. A band rather than a set
  /// member, which is the only reason [maySchedule] exists as a function.
  static bool isWaterSlot(int id) =>
      id >= idWaterBase && id < idWaterBase + maxWaterSlots;

  /// Whether [id] is one of the medication slots — same band reasoning as
  /// [isWaterSlot].
  static bool isMedSlot(int id) =>
      id >= idMedsBase && id < idMedsBase + maxMedSlots;

  /// The ids of every notification the OS still holds for this app, or null
  /// when the platform will not say. A scheduled id that is no longer here has
  /// fired (or been cancelled): the only honest "delivered" signal.
  Future<Set<int>?> pendingIds() async {
    try {
      return {
        for (final r in await _plugin.pendingNotificationRequests()) r.id,
      };
    } catch (_) {
      return null;
    }
  }

  /// Most local notifications the OS keeps pending for the app: iOS documents
  /// 64 and keeps the soonest; Android has no practical cap, so a generous one.
  int get pendingCap =>
      debugPendingCap ??
      (defaultTargetPlatform == TargetPlatform.iOS
          ? pendingCapIos
          : pendingCapAndroid);

  /// Tests only: pretend the OS cap is this (the plugin needs the Android
  /// platform in tests, so the iOS cap is simulated).
  @visibleForTesting
  int? debugPendingCap;
  static const int pendingCapIos = 64, pendingCapAndroid = 200;

  /// Scheduled singletons that outrank the experiment band and may be armed
  /// later by their own pass or event (alarm night check, snooze backstop,
  /// wind-down, check-in, briefs, weekly recap). Their slots are held back from
  /// experiments while they are not pending.
  static const Set<int> higherPrioritySingletons = {
    idAlarmNightCheck,
    idSnoozeBackstop,
    idWindDown,
    idCheckIn,
    idMorningBrief,
    idEveningBrief,
    idWeeklyRecap,
  };

  /// Whether [id] is one of the experiment reminder slots.
  static bool isExperimentSlot(int id) =>
      id >= idExperimentBase && id < idExperimentBase + maxExperimentSlots;

  /// The gate itself — see [schedulableIds]. Public because
  /// [NotificationCenter.scheduleAiReminders] filters its plan through it
  /// rather than arming a slot and having it refused one line later.
  static bool maySchedule(int id) =>
      schedulableIds.contains(id) ||
      isWaterSlot(id) ||
      isMedSlot(id) ||
      isExperimentSlot(id);

  AndroidNotificationChannel _channelFor(NotifCategory c) => switch (c) {
        NotifCategory.health => _healthChannel,
        NotifCategory.recovery => _recoveryChannel,
        NotifCategory.reminders => _remindersChannel,
        NotifCategory.device => _deviceChannel,
        NotifCategory.updates => _updatesChannel,
      };

  Importance _importanceFor(NotifCategory c) =>
      c == NotifCategory.health ? Importance.max : Importance.defaultImportance;
  Priority _priorityFor(NotifCategory c) =>
      c == NotifCategory.health ? Priority.max : Priority.defaultPriority;

  /// Point `tz.local` at the phone's CURRENT zone.
  ///
  /// Deliberately not behind [_inited]: this used to run once at cold start, so
  /// a 22:00 reminder armed in London stayed armed for 22:00 London after the
  /// user landed in Tokyo — every reschedule read the same frozen `tz.local`
  /// and could never correct it. And a single plugin failure at launch left
  /// `tz.local` as UTC for the life of the install. Re-resolving before each
  /// arm fixes both. Cheap: one channel call, and only on the schedule path.
  Future<void> ensureTimezone() async {
    try {
      // The database load is the expensive half and never changes; only the
      // zone the phone is standing in does.
      if (!_tzdbLoaded) {
        tzdata.initializeTimeZones();
        _tzdbLoaded = true;
      }
      final name = await FlutterTimezone.getLocalTimezone();
      if (name != tz.local.name) tz.setLocalLocation(tz.getLocation(name));
    } catch (_) {/* tz stays as-is (UTC on a cold failure); we retry next arm */}
  }

  /// Set up the plugin, channels, timezone db and the tap handler. Idempotent.
  /// Does NOT prompt for permission.
  Future<void> init() async {
    if (_inited) return;
    await ensureTimezone();

    const AndroidInitializationSettings android =
        AndroidInitializationSettings('@mipmap/launcher_icon');
    const DarwinInitializationSettings darwin = DarwinInitializationSettings(
      requestAlertPermission: false,
      requestBadgePermission: false,
      requestSoundPermission: false,
    );
    await _plugin.initialize(
      const InitializationSettings(android: android, iOS: darwin),
      onDidReceiveNotificationResponse: _onTap,
    );
    final androidImpl = _plugin.resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin>();
    await androidImpl?.createNotificationChannel(_deviceChannel);
    await androidImpl?.createNotificationChannel(_updatesChannel);
    await androidImpl?.createNotificationChannel(_healthChannel);
    await androidImpl?.createNotificationChannel(_recoveryChannel);
    await androidImpl?.createNotificationChannel(_remindersChannel);
    _inited = true;
  }

  void _onTap(NotificationResponse r) {
    final route = r.payload;
    if (route != null && route.isNotEmpty) _taps.add(route);
  }

  /// If the app was launched by tapping a notification, replay its route once.
  Future<void> consumeLaunchRoute() async {
    try {
      final d = await _plugin.getNotificationAppLaunchDetails();
      if (d?.didNotificationLaunchApp ?? false) {
        final route = d?.notificationResponse?.payload;
        if (route != null && route.isNotEmpty) _taps.add(route);
      }
    } catch (_) {}
  }

  /// Request notification permission once (iOS always; Android 13+). Cached.
  ///
  /// [allowPrompt] gates whether this may show the OS's interactive
  /// authorization dialog. Apple's notification docs ("Asking permission to
  /// use notifications") document that authorization should be requested in
  /// CONTEXT — the interactive prompt assumes an active foreground scene to
  /// present from — never automatically, and never from a background
  /// execution context (a headless BGTaskScheduler/BGAppRefreshTask run or a
  /// Dart background isolate has no such scene). Callers that know they're
  /// running headless (see background_sync.dart's checkSyncStaleness) must
  /// pass `allowPrompt: false`; every foreground/contextual caller keeps the
  /// default `true`. With `false` and no prior decision cached, this checks
  /// (never requests) via `checkPermissions()` and fails closed to `false`
  /// rather than attempting to prompt — matching the "in-app feed is ALWAYS
  /// written, OS presentation is best-effort" contract in NotificationCenter.
  ///
  /// A cached DENIAL is never final. `_granted` used to latch false for the
  /// whole process with nothing to reset it, so a user who denied the prompt
  /// (fired at pairing time), went to OS Settings, enabled notifications and
  /// came back got ZERO notifications and ZERO scheduled reminders until a full
  /// app restart — every presentEvent/scheduleDaily/scheduleWeekly/scheduleOnce
  /// early-returned on the stale `false`. Only a GRANT is cached now; a denial
  /// is re-read from the live OS state (non-prompting, cheap) on the next call.
  /// [invalidatePermissionCache] additionally drops a cached grant so a
  /// REVOCATION is noticed too — app.dart calls it on every foreground resume.
  Future<bool> ensurePermission({bool allowPrompt = true}) async {
    if (_granted == true) return true;
    final request = debugRequestPermission;
    if (request == null) await init();

    if (_granted == false) {
      // Denied earlier in this process — re-read the OS rather than trusting a
      // stale no. Never re-prompts: once denied, both platforms no-op the
      // request anyway, and Settings is the only real path back.
      final live = await hasPermission();
      if (live) _granted = true;
      return live;
    }

    if (!allowPrompt) return hasPermission();

    bool granted;
    if (request != null) {
      granted = await request();
    } else {
      granted = true;
      final ios = _plugin.resolvePlatformSpecificImplementation<
          IOSFlutterLocalNotificationsPlugin>();
      if (ios != null) {
        granted = await ios.requestPermissions(
                alert: true, badge: true, sound: true) ??
            false;
      }
      final android = _plugin.resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin>();
      if (android != null) {
        granted = await android.requestNotificationsPermission() ?? false;
      }
    }
    _granted = granted;
    return granted;
  }

  /// Drop the cached authorization decision so the next [ensurePermission] /
  /// [hasPermission] re-reads the live OS state. Called on every foreground
  /// resume (app.dart): the user may have flipped our notification switch
  /// either way in Settings while we were backgrounded.
  void invalidatePermissionCache() => _granted = null;

  /// Test seams for the platform permission plumbing (there is no plugin to
  /// talk to in a unit test). [debugRequestPermission] stands in for the
  /// interactive request, [debugProbePermission] for the non-prompting check.
  @visibleForTesting
  Future<bool> Function()? debugRequestPermission;
  @visibleForTesting
  Future<bool> Function()? debugProbePermission;

  /// Non-mutating: whether notifications are currently enabled, WITHOUT ever
  /// showing the OS authorization prompt. Safe to call from any context,
  /// including headless/background. Does not populate [_granted] — a
  /// not-yet-decided status here shouldn't get permanently cached as
  /// "denied" just because a background check happened to run first.
  Future<bool> hasPermission() async {
    try {
      final probe = debugProbePermission;
      if (probe != null) return await probe();
      await init();
      final ios = _plugin.resolvePlatformSpecificImplementation<
          IOSFlutterLocalNotificationsPlugin>();
      if (ios != null) return (await ios.checkPermissions())?.isEnabled ?? false;
      final android = _plugin.resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin>();
      if (android != null) {
        return await android.areNotificationsEnabled() ?? false;
      }
      return true; // other platforms (macOS/Linux) — no gating here
    } catch (_) {
      return false;
    }
  }

  NotificationDetails detailsForEvent(NotificationEvent event) =>
      _details(event.category, silent: event.silent);

  NotificationDetails _details(NotifCategory c, {bool silent = false}) {
    final ch = _channelFor(c);
    return NotificationDetails(
      android: AndroidNotificationDetails(
        silent ? '${ch.id}_silent' : ch.id,
        silent ? '${ch.name} (silent)' : ch.name,
        channelDescription: ch.description,
        importance: silent ? Importance.low : _importanceFor(c),
        priority: silent ? Priority.low : _priorityFor(c),
        playSound: !silent,
        enableVibration: !silent,
        icon: '@mipmap/launcher_icon',
        // Device alerts reuse FIXED ids (idLowBattery/idCharging), so a re-post
        // is an UPDATE of a card the user is already looking at — it shouldn't
        // buzz again. Android only, and deliberately NOT load-bearing: the flag
        // suppresses sound only while a notification with that id is still
        // showing, so dismissing the card re-arms it. The real de-dupe lives in
        // DeviceAlerts/ChargeAlertPolicy; this just stops a redundant update
        // from making noise. iOS has no equivalent on DarwinNotificationDetails.
        onlyAlertOnce: c == NotifCategory.device,
      ),
      iOS: silent ? const DarwinNotificationDetails(presentSound: false)
          : const DarwinNotificationDetails(),
    );
  }

  /// Present a NotificationEvent on its category channel. Same osId replaces, so
  /// re-firing the same logical event never stacks duplicates. Never throws.
  ///
  /// Returns true when the event was actually shown (permission granted, no
  /// error), false otherwise — [NotificationCenter.emit] uses this to record a
  /// key as fired only on a real present, so a permission-denied no-op doesn't
  /// permanently consume the dedupeKey.
  ///
  /// [allowPermissionPrompt] — see [ensurePermission]'s doc. Pass `false` from
  /// any caller that knows it's running headless/in the background.
  Future<bool> presentEvent(
    NotificationEvent e, {
    bool allowPermissionPrompt = true,
  }) async {
    try {
      if (!await ensurePermission(allowPrompt: allowPermissionPrompt)) {
        return false;
      }
      // Collision-free allocated id (NOT the old hashCode-modulo) — see
      // notification_ids.dart. Two same-category events used to be able to
      // share an id, and `show` REPLACES: one of them vanished silently.
      // e.osId overrides only for a caller that also cancels by id (see
      // NotificationEvent.osId).
      final id = e.osId ?? await NotificationIds.instance.idFor(e);
      final title = await osText(e.title);
      final body = e.body.isEmpty ? null : await osText(e.body);
      final details = detailsForEvent(e);
      final permit = Zone.current[kAlertHandoffKey] as Future<bool> Function()?;
      if (permit != null && !await Future<bool>.sync(permit)) return false;
      await _plugin.show(
        id, title, body, details,
        payload: e.route,
      );
      return true;
    } catch (_) {
      return false; /* best-effort */
    }
  }

  // ── Scheduling (wall-clock, OS-fired with no Dart running) ──────────────────

  tz.TZDateTime _nextInstanceOf(int hour, int minute, {int? weekday}) =>
      nextInstanceOf(tz.TZDateTime.now(tz.local), hour, minute,
          weekday: weekday);

  /// The next [weekday] at [hour]:[minute] in local wall-clock time. For
  /// arming the lookback as a ONE-SHOT: a `dayOfWeekAndTime` repeat would go on
  /// re-firing the same week's finding every Sunday forever.
  DateTime nextWeeklyInstant(int weekday, int hour, int minute) =>
      _nextInstanceOf(hour, minute, weekday: weekday);

  /// The next [hour]:[minute] in local wall-clock time — today if it is still
  /// ahead, else tomorrow. For arming a slot whose BODY is about one specific
  /// day (the nightly sweep) as a one-shot; the caller checks which day it
  /// landed on.
  ///
  /// [now] pins the instant the occurrence is resolved against, so a caller
  /// that already decided something at one clock reading gets an occurrence
  /// from that same reading instead of a second one taken a moment later.
  DateTime nextDailyInstant(int hour, int minute, {DateTime? now}) =>
      now == null
          ? _nextInstanceOf(hour, minute)
          : nextInstanceOf(tz.TZDateTime.from(now, tz.local), hour, minute);

  /// Shared gate for every scheduled slot — see [schedulableIds].
  bool _maySchedule(int id) {
    if (maySchedule(id)) return true;
    debugPrint('[notify] schedule refused for id $id — not an allow-listed '
        'scheduled slot');
    return false;
  }

  /// Quiet/sleep check for one OS slot at the time it would fire. Class of each
  /// slot id (owner, 2026-11-18; spec §4.5):
  ///  - meds slots and the snooze backstop: always pass (user-scheduled doses,
  ///    a wake backstop);
  ///  - water (idWaterBase band), stillness, wind-down, check-in: recurring
  ///    slots, skipped inside the window;
  ///  - journal prompt (idJournalLog) and morning brief (idMorningBrief) at the
  ///    wearer's chosen times: system nudges, skipped like the rest;
  ///  - weekly recap, evening brief, alarm night check, experiment slots
  ///    (idExperimentBase band): system nudges using the 'reminders' rule,
  ///    skipped inside the window (owner confirmed 2026-11-18).
  Future<bool> _slotAllowed(int id, DateTime at) async {
    if (isMedSlot(id) || id == idSnoozeBackstop) return true;
    final prefs = await NotificationPrefs.load();
    final sleep = await ReminderSleepGate.load(now: DateTime.now());
    final rule = prefs.alertRule(id == idStillness ? 'movement' :
        id >= idWaterBase && id < idWaterBase + maxWaterSlots ? 'water' :
        id == idWindDown ? 'windDown' : id == idCheckIn ? 'checkIn' : 'reminders');
    return AlertPolicy(prefs, sleep).decide(
        rule.copyWith(executionMode: AlertExecutionMode.osScheduled), at).allowed;
  }

  Future<void> scheduleDaily({
    required int id,
    required NotifCategory category,
    required String title,
    required String body,
    required int hour,
    required int minute,
    String? route,
    bool skipToday = false,
  }) async {
    try {
      if (!_maySchedule(id)) return;
      if (!await ensurePermission(allowPrompt: false)) return;
      await ensureTimezone();
      var when = _nextInstanceOf(hour, minute);
      // skipToday: tonight's instance is already handled (e.g. the journal was
      // logged before the prompt time) — start the daily repeat tomorrow.
      if (skipToday) {
        final now = tz.TZDateTime.now(tz.local);
        if (when.year == now.year &&
            when.month == now.month &&
            when.day == now.day) {
          // Calendar day, not +24h — see nextInstanceOf's DST note.
          when = nextCalendarDay(when);
        }
      }
      if (!await _slotAllowed(id, when)) return;
      await _plugin.zonedSchedule(
        id,
        await osText(title),
        await osText(body),
        when,
        _details(category),
        androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
        uiLocalNotificationDateInterpretation:
            UILocalNotificationDateInterpretation.absoluteTime,
        matchDateTimeComponents: DateTimeComponents.time,
        payload: route,
      );
    } catch (_) {}
  }

  Future<void> scheduleWeekly({
    required int id,
    required NotifCategory category,
    required String title,
    required String body,
    required int weekday, // DateTime.monday..sunday
    required int hour,
    required int minute,
    String? route,
  }) async {
    try {
      if (!_maySchedule(id)) return;
      if (!await ensurePermission(allowPrompt: false)) return;
      await ensureTimezone();
      final when = _nextInstanceOf(hour, minute, weekday: weekday);
      if (!await _slotAllowed(id, when)) return;
      await _plugin.zonedSchedule(
        id,
        await osText(title),
        await osText(body),
        when,
        _details(category),
        androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
        uiLocalNotificationDateInterpretation:
            UILocalNotificationDateInterpretation.absoluteTime,
        matchDateTimeComponents: DateTimeComponents.dayOfWeekAndTime,
        payload: route,
      );
    } catch (_) {}
  }

  /// One-shot absolute-time schedule (unlike [scheduleDaily]/[scheduleWeekly],
  /// no `matchDateTimeComponents` — this fires exactly once at [at] and is not
  /// re-armed by the plugin). Calling again with the same [id] before it fires
  /// replaces the pending instance (same "cancel, then reschedule" convention
  /// [scheduleStandingReminders] already uses for the recurring reminders).
  /// This is how the weekly lookback is armed — once, for a week that actually
  /// found something. (It also still carries the "time to move" nudge's call,
  /// which [schedulableIds] now refuses.)
  Future<bool> scheduleOnce({
    required int id,
    required NotifCategory category,
    required String title,
    required String body,
    required DateTime at,
    String? route,
    bool exact = false,
  }) async {
    try {
      if (!_maySchedule(id)) return false;
      if (!await ensurePermission(allowPrompt: false)) return false;
      final when = tz.TZDateTime.from(at, tz.local);
      // [exact]: exactAllowWhileIdle when Android lets this app set exact
      // alarms (an inexact one can arrive minutes late with Dart suspended),
      // else the inexact mode, never an exact request that would throw.
      final mode = exact && await canScheduleExact()
          ? AndroidScheduleMode.exactAllowWhileIdle
          : AndroidScheduleMode.inexactAllowWhileIdle;
      if (!await _slotAllowed(id, when)) return false;
      await _plugin.zonedSchedule(
        id,
        await osText(title),
        await osText(body),
        when,
        _details(category),
        androidScheduleMode: mode,
        uiLocalNotificationDateInterpretation:
            UILocalNotificationDateInterpretation.absoluteTime,
        payload: route,
      );
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Whether Android lets this app schedule EXACT alarms right now (the
  /// USE_EXACT_ALARM / SCHEDULE_EXACT_ALARM permission). False on every other
  /// platform, and when the OS does not say.
  Future<bool> canScheduleExact() async {
    try {
      final android = _plugin.resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin>();
      if (android == null) return false;
      return await android.canScheduleExactNotifications() ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Returns whether the cancel actually reached the plugin. False on a
  /// plugin error — callers that treat "slot cleared" as fact must key off
  /// this; a swallowed failure leaves the stale notification armed.
  Future<bool> cancel(int id) async {
    try {
      await _plugin.cancel(id);
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Drop every notification this app has scheduled or posted.
  ///
  /// Part of "Delete everything": a scheduled alarm or wind-down reminder that
  /// survives a full reset fires days later, about data that is gone. The
  /// per-id [cancel] cannot reach them, because the ids live in the
  /// preferences the reset is clearing at the same time.
  Future<void> cancelAll() async {
    try {
      await _plugin.cancelAll();
    } catch (_) {}
  }

  @visibleForTesting
  Call0<Future<void>>? debugOpenSettings;

  /// Whether release announcements can reach the wearer now, without ever
  /// prompting: granted, denied (or never asked), or granted with the app's
  /// update channel muted in the OS.
  Future<ReleaseAlertAccess> releaseAlertAccess() async {
    if (!await hasPermission()) return ReleaseAlertAccess.denied;
    try {
      final android = _plugin.resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin>();
      final channels = await android?.getNotificationChannels();
      final channel = channels
          ?.where((c) => c.id == _updatesChannel.id)
          .firstOrNull;
      if (channel != null && channel.importance == Importance.none) {
        return ReleaseAlertAccess.channelMuted;
      }
    } catch (_) {
      /* the channel state is unknown: the permission answer stands */
    }
    return ReleaseAlertAccess.granted;
  }

  /// Open the OS page where the user can switch our notifications back on.
  /// After a denial neither platform will show the request dialog again (iOS
  /// returns the stored answer silently; Android 13+ stops after two refusals),
  /// so this is the only thing a "turn them on" button can usefully do.
  /// Android goes straight to the app's notification page; anywhere that
  /// fails, and on iOS, it opens the app's settings page. Never throws.
  Future<void> openSystemSettings() async {
    final hook = debugOpenSettings;
    if (hook != null) return hook.call();
    if (defaultTargetPlatform == TargetPlatform.android) {
      try {
        final pkg = (await PackageInfo.fromPlatform()).packageName;
        await AndroidIntent(
          action: 'android.settings.APP_NOTIFICATION_SETTINGS',
          arguments: {'android.provider.extra.APP_PACKAGE': pkg},
        ).launch();
        return;
      } catch (e) {
        debugPrintSynchronously('[notify] open notification settings: $e');
      }
    }
    try {
      await Geolocator.openAppSettings();
    } catch (e) {
      debugPrintSynchronously('[notify] open app settings: $e');
    }
  }

  /// Every producer writes its copy in English, and the OS renders it as-is:
  /// a user on a translated UI got English on the lock screen, which is the
  /// only place these events are ever shown. Translate at this one boundary,
  /// in the language the app is set to — read from the saved setting when the
  /// UI isn't running (see [LocaleController.presentationLanguageCode]).
  /// Never throws — an untranslatable string goes out in English rather than
  /// being dropped.
  static Future<String> osText(String text) async =>
      osTextIn(await _osLocalizations(), text);

  static Future<AppLocalizations?> _osLocalizations() async {
    try {
      return lookupAppLocalizations(
          Locale(await LocaleController.presentationLanguageCode()));
    } catch (_) {
      return null;
    }
  }

  static String osTextIn(AppLocalizations? l, String text) {
    if (l == null) return text;
    try {
      return localizedNotificationText(l, text);
    } catch (_) {
      return text;
    }
  }
}

