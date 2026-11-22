// why: red-first behavioral tests for alarm types (alarms hub pilot batch 1, owner m440/m454):
//      one capability table, plain alarms, optional workout backstop, and zero writes while
//      Labs flags are off. Adapted from the conditional-alarms draft: the ConditionLatch and
//      WorkoutCondition cases were cut (generalised latches are out of scope for this pilot).
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:openstrap_edge/alarm/snooze/snooze_controller.dart';
import 'package:openstrap_edge/alarm/snooze/snooze_settings.dart';
import 'package:openstrap_edge/ble/ble_state.dart' show AlarmConfirmation;
import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/gestures/strap_event.dart';
import 'package:openstrap_edge/pilot/alarm_pilot.dart';
import 'package:openstrap_edge/pilot/alarm_screen.dart';
import 'package:openstrap_edge/pilot/pilot_flags.dart';
import 'package:openstrap_edge/pilot/wake_runtime.dart';
import 'package:openstrap_edge/state/alarm_schedule.dart';
import 'package:openstrap_edge/state/app_state.dart';
import 'package:openstrap_edge/state/prefs.dart';
import '../alarm_snooze/snooze_fakes.dart' show MemorySnoozeStore;
import '../support/fake_alarm_engine.dart';
import 'screens_test.dart' show pump;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    LocalDb.dbName = 'pilot_conditional_alarms.db';
    await LocalDb.close();
  });
  tearDownAll(() async {
    await LocalDb.close();
    await databaseFactory.deleteDatabase(
      '${await databaseFactory.getDatabasesPath()}/${LocalDb.dbName}',
    );
  });
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await Prefs.reload();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('openstrap/device_actions'),
      (call) async => true,
    );
  });
  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('openstrap/device_actions'),
      null,
    );
  });

  // why: all alarm-type gating must derive from ONE capability table keyed by type.
  // catches: missing plain entry or drifting capabilities between sleep/workout/plain.
  test('single capability table defines sleep, workout, and plain exactly', () {
    expect(kPilotAlarmCapabilities.keys.toSet(), PilotAlarmType.values.toSet());

    final sleep = PilotAlarmType.sleep.capabilities;
    expect(sleep.snooze, isTrue);
    expect(sleep.primary, isTrue);
    expect(sleep.wakeLeadUps, isTrue);
    expect(sleep.backstop, AlarmBackstopMode.always);

    final workout = PilotAlarmType.workout.capabilities;
    expect(workout.snooze, isFalse);
    expect(workout.primary, isFalse);
    expect(workout.wakeLeadUps, isFalse);
    expect(workout.backstop, AlarmBackstopMode.optional);

    final plain = PilotAlarmType.plain.capabilities;
    expect(plain.snooze, isFalse);
    expect(plain.primary, isFalse);
    expect(plain.wakeLeadUps, isFalse);
    expect(plain.backstop, AlarmBackstopMode.nativeOnly);
  });

  // why: plain alarms are unconditional native alarms; they cannot be primary or snooze.
  // catches: persisting sleep-only flags on plain alarms or omitting plain from native schedule.
  test('plain alarm schedules natively at its time on its days and normalises sleep fields', () async {
    await PilotFlags.set(PilotFlag.alarmScreen, true);
    final plain = PilotAlarm(
      id: 'meds',
      label: 'Take vitamin',
      type: PilotAlarmType.plain,
      days: {1, 3}, // Mon, Wed
      wakeMinute: 14 * 60 + 30, // 14:30
      snooze: true,
      primary: true,
      gradual: true,
      sunrise: true,
      earlyMinutes: 20,
    );
    await PilotAlarmStore.save([plain]);
    final loaded = (await PilotAlarmStore.load()).single;
    expect(loaded.type, PilotAlarmType.plain);
    expect(loaded.snooze, isFalse);
    expect(loaded.primary, isFalse);
    expect(loaded.gradual, isFalse);
    expect(loaded.sunrise, isFalse);
    expect(loaded.earlyMinutes, 0);
    expect(loaded.hasNativeBackstop, isTrue);

    // Works with wakeMethods OFF and with no pilot sleep alarm present.
    final schedule = await selectedAlarmSchedule(
      () async => fillDefaultAlarmSchedule(const []),
      at: DateTime(2026, 11, 23, 10, 0),
    );
    expect(
      nextAlarmOccurrence(schedule, DateTime(2026, 11, 23, 10, 0)),
      DateTime(2026, 11, 23, 14, 30),
    );
    expect(
      nextAlarmOccurrence(schedule, DateTime(2026, 11, 23, 15, 0)),
      DateTime(2026, 11, 25, 14, 30),
    );
    final plainEntries = schedule.where((e) => e.enabled).toList();
    expect(plainEntries, hasLength(2));
    expect(plainEntries.every((e) => e.naturalWindowMinutes == 0), isTrue);
    expect(plainEntries.every((e) => e.nativeOffsetMinutes == 0), isTrue);
  });

  // why: a ringing plain alarm shows Dismiss only and never engages sleep snooze on stop.
  // catches: _noteNativeFire ignoring non-sleep alarms or _handleHapticsTerminated snoozing plain alarms.
  testWidgets('plain alarm fires natively with Dismiss only and never snoozes on stop', (t) async {
    await PilotFlags.set(PilotFlag.alarmScreen, true);
    await PilotFlags.set(PilotFlag.wakeMethods, true);
    final at = DateTime(2026, 11, 23, 14, 30);
    final plain = PilotAlarm(
      id: 'tea',
      label: 'Tea break',
      type: PilotAlarmType.plain,
      days: {1},
      wakeMinute: 14 * 60 + 30,
    );
    await PilotAlarmStore.save([plain]);
    final band = FakeAlarmEngine();
    final app = AppState.forTesting(engine: band);
    var now = DateTime(2026, 11, 23, 14, 0);
    app.debugWakeClock = () => now;
    app.debugSnoozeStore = MemorySnoozeStore();
    await app.setSnoozeSettings(const SnoozeSettings(enabled: true));
    try {
      await app.debugArmNextAlarmOccurrence();
      expect(band.sets, [at]);

      now = at;
      app.debugOnLiveEvent(StrapEvent(
        eventId: AlarmConfirmation.kEvtStrapExecuted,
        tsEpoch: at.millisecondsSinceEpoch ~/ 1000,
        receivedAt: at,
        hex: '',
        deviceId: 'test',
      ));
      await t.pump();

      await pump(
        t,
        ChangeNotifierProvider<AppState>.value(
          value: app,
          child: PilotAlarmScreen(now: now),
        ),
      );
      expect(find.text('Tea break'), findsAtLeastNWidgets(1));
      expect(find.text('Dismiss'), findsOneWidget);
      expect(find.text('Snooze'), findsNothing);
      expect(find.text("I'm up"), findsNothing);

      // Even if the native band alarm expires without taps, snooze must not start.
      await app.debugOnHapticsTerminated('expired', at: at.add(const Duration(seconds: 30)));
      expect(app.snooze.status.value.phase, SnoozePhase.idle);
    } finally {
      await t.pumpWidget(const SizedBox());
      app.dispose();
    }
  });

  // why: workout with backstop=false never arms a native alarm; it rings only from
  //      the app path if unmet, and stays silent if the condition latch is met.
  // catches: arming native backstop when backstop=false or failing to ring via app path.
  test('workout with backstop off never schedules natively, rings via app when unmet, silent when met', () async {
    final run = PilotAlarm(
      id: 'run-app',
      label: 'App run',
      type: PilotAlarmType.workout,
      days: {1},
      workoutStartMinute: 17 * 60,
      wakeMinute: 18 * 60,
      zone: 3,
      zoneMinutes: 5,
      backstop: false,
    );
    expect(run.hasNativeBackstop, isFalse);
    expect(pilotAlarmSchedule([run], wakeMethods: true), isEmpty);

    // Case A: unmet -> rings via app path at 18:00, never arms/cancels native.
    final arms = <DateTime>[];
    final cancels = <DateTime>[];
    final fires = <DateTime>[];
    final rtUnmet = PilotWakeRuntime(
      arm: (at) async => arms.add(at),
      cancelWorkout: (_, at) async => cancels.add(at),
      workouts: (_, _) async => const [],
      band: (_, _) async {},
      phone: (_, _) async => true,
      fireApp: (_, at) async {
        fires.add(at);
        return true;
      },
      isEnabled: () => true,
    );
    try {
      await rtUnmet.tick(now: DateTime(2026, 11, 23, 16, 0), connected: true, alarms: [run]);
      expect(arms, isEmpty);
      await rtUnmet.tick(now: DateTime(2026, 11, 23, 18, 0), connected: false, alarms: [run]);
      expect(fires, [DateTime(2026, 11, 23, 18, 0)]);
      expect(cancels, isEmpty);
      expect(rtUnmet.firedAlarm?.id, 'run-app');
    } finally {
      rtUnmet.dispose();
    }

    // Case B: met in window -> latches without native cancel, does NOT ring at 18:00.
    final metFires = <DateTime>[];
    final metCancels = <DateTime>[];
    final rtMet = PilotWakeRuntime(
      arm: (at) async => arms.add(at),
      cancelWorkout: (_, at) async => metCancels.add(at),
      workouts: (_, _) async => [
        PilotWorkoutEvidence(start: DateTime(2026, 11, 23, 17, 15), zoneMinutes: {3: 6}),
      ],
      band: (_, _) async {},
      phone: (_, _) async => true,
      fireApp: (_, at) async {
        metFires.add(at);
        return true;
      },
      isEnabled: () => true,
    );
    try {
      await rtMet.tick(now: DateTime(2026, 11, 23, 17, 30), connected: false, alarms: [run]);
      expect(metCancels, isEmpty, reason: 'backstop-off workout has no native backstop to cancel');
      await rtMet.tick(now: DateTime(2026, 11, 23, 18, 0), connected: false, alarms: [run]);
      expect(metFires, isEmpty, reason: 'latched workout must not ring from app path');
    } finally {
      rtMet.dispose();
    }
  });

  // why: a workout alarm's Backstop switch is stored, defaults on and old JSON loads as on.
  // catches: dropping the field from toJson/fromJson or defaulting it off.
  test('workout backstop defaults on, round-trips off, and old JSON loads on', () async {
    final fresh = PilotAlarm(id: 'w', label: 'W', type: PilotAlarmType.workout);
    expect(fresh.backstop, isTrue);
    expect(fresh.hasNativeBackstop, isTrue);
    final json = fresh.toJson()..remove('backstop');
    expect(PilotAlarm.fromJson(json).backstop, isTrue);
    await PilotAlarmStore.save([PilotAlarm(id: 'w', label: 'W', type: PilotAlarmType.workout, backstop: false)]);
    final loaded = (await PilotAlarmStore.load()).single;
    expect(loaded.backstop, isFalse);
    expect(loaded.hasNativeBackstop, isFalse);
    // Sleep and plain alarms always keep their native alarm, whatever the stored flag says.
    expect(PilotAlarm(id: 's', label: 'S', backstop: false).hasNativeBackstop, isTrue);
    expect(PilotAlarm(id: 'p', label: 'P', type: PilotAlarmType.plain, backstop: false).hasNativeBackstop, isTrue);
  });

  // why: invariant from the brief: zero pilot data written while Labs flags are off.
  // catches: writing pilot.* keys from the plain/workout paths with the flags off.
  test('Labs flags off writes zero pilot keys', () async {
    final bandOff = FakeAlarmEngine();
    final appOff = AppState.forTesting(engine: bandOff);
    final morning = DateTime(2026, 11, 23, 7, 0);
    appOff.debugWakeClock = () => morning;
    try {
      await selectedAlarmSchedule(() async => fillDefaultAlarmSchedule(const []), at: morning);
      await appOff.debugArmNextAlarmOccurrence();
      await appOff.debugKeepAliveTick();
      appOff.debugOnLiveEvent(StrapEvent(
        eventId: AlarmConfirmation.kEvtStrapExecuted,
        tsEpoch: morning.millisecondsSinceEpoch ~/ 1000,
        receivedAt: morning,
        hex: '',
        deviceId: 'test',
      ));
      await appOff.wake.acknowledgeWake(cancelNative: false);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getKeys().where((k) => k.startsWith('pilot.')), isEmpty);
    } finally {
      appOff.dispose();
    }
  });
}
