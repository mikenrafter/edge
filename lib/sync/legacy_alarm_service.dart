part of 'background_sync.dart';

// The one place that arms the band's alarm and keeps which band holds it.
// AppState uses it while the app is open, the headless re-arm in
// background_sync.dart when it is not. Which alarm is next comes from
// lib/alarms/core/legacy_schedule.dart; [BleEngine] alone turns that time into
// the strap's clock. Callers open the preferences and pass them in.

/// The physical band that received the persisted SET_ALARM.
const kAlarmRemoteId = 'alarm_remote_id';

/// `alarm_resend_epoch` is an armed epoch whose cancel the band never answered:
/// it may or may not still hold it, so the next connect sends the alarm again.
bool alarmNeedsResend(SharedPreferences prefs, int? armedEpoch) =>
    armedEpoch != null && prefs.getInt('alarm_resend_epoch') == armedEpoch;

/// CLAIM(alarm-band-ownership): a tagged arm is usable only by its band.
/// Legacy arms are bound before replacement commits [replacement alarm tests].
int? persistedAlarmEpoch(SharedPreferences prefs, String? remoteId) {
  final owner = prefs.getString(kAlarmRemoteId);
  return owner == null || owner == remoteId ? prefs.getInt('alarm_epoch') : null;
}

/// CLAIM(alarm-band-ownership): tag an untagged (legacy) or this band's own
/// armed epoch with [remoteId] before that band's identity is replaced or
/// forgotten, so a later, different band can never read it as its own arm.
/// True when there is nothing to bind or the write landed.
Future<bool> bindAlarmEpochToBand(SharedPreferences prefs, String remoteId) async {
  if (prefs.getInt('alarm_epoch') == null) return true;
  final owner = prefs.getString(kAlarmRemoteId);
  if (owner != null && owner != remoteId) return true;
  return prefs.setString(kAlarmRemoteId, remoteId);
}

/// Persist the armed [epoch] under its owner, in an order that never leaves a
/// window where the epoch reads as another band's arm: a previous owner's
/// epoch is removed first, then the owner is written, then the new epoch.
/// Every write is checked; on a failure this throws and no new epoch is saved.
/// Both the foreground and the headless writer use it.
///
/// [stillCurrent] answers "has a newer arm or a clear superseded this one?".
/// It is asked before anything is written and again, synchronously, right
/// before the epoch write: the removes/writes above await, and a clear or a
/// newer arm that ran in those gaps must not have its result overwritten by
/// this older epoch. Returns false when superseded (nothing more is written).
Future<bool> saveArmedAlarmEpoch(
    SharedPreferences prefs, int epoch, String? remoteId,
    {bool Function()? stillCurrent}) async {
  if (stillCurrent != null && !stillCurrent()) return false;
  if (remoteId != null && prefs.getString(kAlarmRemoteId) != remoteId) {
    if (prefs.getInt('alarm_epoch') != null &&
        !await prefs.remove('alarm_epoch')) {
      throw StateError('Could not clear the previous alarm.');
    }
    if (!await prefs.setString(kAlarmRemoteId, remoteId)) {
      throw StateError('Could not record which band holds the alarm.');
    }
  }
  if (stillCurrent != null && !stillCurrent()) return false;
  if (!await prefs.setInt('alarm_epoch', epoch)) {
    throw StateError('Could not save the armed alarm.');
  }
  if (prefs.containsKey('alarm_resend_epoch')) {
    await prefs.remove('alarm_resend_epoch');
  }
  return true;
}

/// [writeOnceAlarms] for AppState, which reaches sync only through this
/// library. Returns false when the write did not land, so the user is never
/// told an alarm is set that nothing stored.
Future<bool> saveOnceAlarms(SharedPreferences prefs, List<int> once) =>
    writeOnceAlarms(prefs, once);

/// Result of [armNextScheduledOccurrence]. [epoch] is the newly-armed unix
/// instant, or null when nothing changed on the strap (no enabled day and
/// already unarmed, the target already matches what's armed, or the write
/// was refused/failed). [disabled] is true only when this call delivered
/// DISABLE_ALARM because the schedule now has nothing enabled but the strap
/// still held a live arm — the case a caller must clear its own
/// persisted/optimistic epoch for. [failed] is true when a write was needed
/// and did not reach the band or the band rejected it: a null [epoch] alone
/// can't tell "already armed" from "never armed", and a screen that just
/// changed the schedule must not report the old arm as the new one. [echoed]
/// is true when the strap's reply already named the exact wake time sent.
typedef AlarmArmResult = ({
  int? epoch,
  bool disabled,
  bool failed,
  bool echoed
});

/// Arms [engine] with the next scheduled occurrence, if one exists and it
/// differs from [currentArmedEpoch] (unix seconds) — the "don't hammer the
/// strap on every sync" rule. See [AlarmArmResult] for what's returned.
///
/// Pure I/O orchestration only: the occurrence math is [nextAlarmOccurrence],
/// tested independently with no engine, and the wire form is whatever
/// `engine.setAlarm` already sends (rev1 gen4 / gen5 rich — unchanged here).
Future<AlarmArmResult> _armNextDateTime({
  required BleEngine engine,
  required DateTime? next,
  required int? currentArmedEpoch,
  bool resend = false,
}) async {
  if (next == null) {
    // Nothing enabled. Toggling every alarm off (rather than an explicit
    // cancel-all) must not leave the strap holding its last arm forever.
    if (currentArmedEpoch == null) {
      return (epoch: null, disabled: false, failed: false, echoed: false);
    }
    // Only report the disable once it reached the band: the caller clears
    // the armed epoch on `disabled`, and with it gone this branch never
    // runs again, so a failed write would leave the strap armed for good.
    if (!await engine.disableAlarm()) {
      return (epoch: null, disabled: false, failed: true, echoed: false);
    }
    return (epoch: null, disabled: true, failed: false, echoed: false);
  }
  final epoch = next.millisecondsSinceEpoch ~/ 1000;
  if (epoch == currentArmedEpoch && !resend) {
    return (epoch: null, disabled: false, failed: false, echoed: false);
  }
  final r = await engine.armAlarm(next);
  final armed = r.armed;
  if (armed == null) {
    return (epoch: null, disabled: false, failed: true, echoed: false);
  }
  return (
    epoch: armed.millisecondsSinceEpoch ~/ 1000,
    disabled: false,
    failed: false,
    echoed: r.echoed,
  );
}

Future<AlarmArmResult> armNextScheduledOccurrence({
  required BleEngine engine,
  required List<AlarmScheduleEntry> schedule,
  required int? currentArmedEpoch,
  DateTime? now,
  List<int> once = const [],
}) =>
    _armNextDateTime(
      engine: engine,
      next: nextAlarmOccurrence(schedule, now ?? DateTime.now(), once: once),
      currentArmedEpoch: currentArmedEpoch,
    );

/// Whether the latch-failure safety notification should fire for [epoch]: the
/// toggle is on, [epoch] is STILL the confirmation machine's current target (a
/// newer arm, or a cancel, superseded it), and the strap never confirmed it.
/// Pure — no notification plumbing, no clock reads — so the decision itself is
/// unit-testable without a fake OS notification sink.
bool alarmLatchFailed(AlarmConfirmation a, int epoch, {required bool enabled}) =>
    enabled && a.targetEpoch == epoch && !a.confirmed;

/// Headless half of the grace window: no AppState timer to catch a late
/// ALARM_SET (56), so poll [latched] once a second for as long as the
/// foreground would wait. True as soon as it latches, false once the window
/// closes.
Future<bool> awaitAlarmLatch(Future<bool> Function() latched,
    {int graceMs = AlarmConfirmation.kDefaultGraceMs}) async {
  for (var waited = 0; waited < graceMs; waited += 1000) {
    await Future.delayed(const Duration(seconds: 1));
    if (await latched()) return true;
  }
  return false;
}

/// Arms [engine] with the earliest upcoming occurrence across [alarms] (or
/// sends DISABLE_ALARM when none are enabled and the strap still holds an arm).
///
/// When [allowSkewGrace] is true (the default for non-fire re-arms) and
/// [currentArmedEpoch] is inside [kAlarmSkewGrace] with an enabled alarm in
/// [alarms] still matching that instant, the strap is left untouched so a slow
/// RTC is never disarmed or overwritten before it executes the pending alarm.
Future<AlarmArmResult> armNextAlarm({
  required BleEngine engine,
  required List<AlarmItem> alarms,
  required int? currentArmedEpoch,
  DateTime? now,
  bool allowSkewGrace = true,
  bool resend = false,
}) {
  final t = now ?? DateTime.now();
  final preserve = allowSkewGrace
      ? armedEpochWithinSkewGrace(
          connected: true,
          armedEpoch: currentArmedEpoch,
          now: t,
        )
      : null;
  if (preserve != null) {
    final armedAt = DateTime.fromMillisecondsSinceEpoch(preserve * 1000);
    if (alarms.any((a) => a.enabled && a.matchesInstant(armedAt))) {
      return Future.value(
        (epoch: null, disabled: false, failed: false, echoed: false),
      );
    }
  }
  return _armNextDateTime(
    engine: engine,
    next: nextAlarmHit(alarms, t)?.at,
    resend: resend,
    currentArmedEpoch: currentArmedEpoch,
  );
}
