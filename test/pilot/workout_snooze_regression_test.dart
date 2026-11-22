// why: pins the existing workout-alarm snooze/primary/ringing-card bug (owner m440)
//      using existing symbols so it compiles and fails on assertions before the fix.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:openstrap_edge/alarm/snooze/snooze_controller.dart';
import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/pilot/alarm_pilot.dart';
import 'package:openstrap_edge/pilot/alarm_screen.dart';
import 'package:openstrap_edge/pilot/pilot_flags.dart';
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
    LocalDb.dbName = 'pilot_workout_snooze_regression.db';
    await LocalDb.close();
  });
  // A widget test that builds AppState can leave a database open request pending in its
  // fake-async zone; an unbounded close then hangs the whole file (seen on Boat, 5 min).
  tearDownAll(() async {
    await LocalDb.close().timeout(const Duration(seconds: 5), onTimeout: () {});
    await databaseFactory.deleteDatabase(
      '${await databaseFactory.getDatabasesPath()}/${LocalDb.dbName}',
    ).timeout(const Duration(seconds: 5), onTimeout: () {});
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

  // why: PilotAlarm previously defaulted snooze=true for all types, leaking sleep
  //      snooze into workout alarms and preserving snooze=true in stored JSON.
  // catches: defaulting workout.snooze to true or reading legacy workout JSON verbatim.
  test('workout alarm defaults to no-snooze and loads legacy snooze=true JSON as no-snooze', () {
    final fresh = PilotAlarm(
      id: 'run',
      label: 'Run',
      type: PilotAlarmType.workout,
    );
    expect(fresh.snooze, isFalse, reason: 'workout alarms never default to snooze');
    expect(fresh.canBePrimary, isFalse);

    final legacyJson = <String, dynamic>{
      'id': 'legacy-run',
      'label': 'Evening run',
      'type': 'workout',
      'enabled': true,
      'primary': true,
      'days': [1, 3, 5],
      'wakeMinute': 1080,
      'earlyMinutes': 20,
      'gradualMinutes': 15,
      'gradual': true,
      'pattern': 'ramp',
      'band': true,
      'customPatternId': null,
      'sunrise': true,
      'phoneFlash': false,
      'flashDelayMinutes': 8,
      'phoneSound': false,
      'phoneVibration': false,
      'phoneDelayMinutes': 1,
      'soundDelayMinutes': 1,
      'vibrationDelayMinutes': 1,
      'sunriseMinutes': 30,
      'snooze': true,
      'snoozeMinutes': 9,
      'maxSnoozes': 3,
      'chaos': 'little',
      'workoutStartMinute': 1020,
      'zone': 3,
      'zoneMinutes': 5,
      'referenceWakeMinute': null,
      'onceEpochSec': null,
    };
    final loaded = PilotAlarm.fromJson(legacyJson);
    expect(loaded.snooze, isFalse, reason: 'legacy workout JSON must clear snooze on read');
    expect(loaded.primary, isFalse, reason: 'legacy workout JSON cannot be primary');
    expect(loaded.gradual, isFalse, reason: 'legacy workout JSON must clear gradual');
    expect(loaded.sunrise, isFalse, reason: 'legacy workout JSON must clear sunrise');
    expect(loaded.earlyMinutes, 0, reason: 'legacy workout JSON must clear natural wake window');
  });

  // why: saving a non-sleep alarm must not persist sleep-only capabilities.
  // catches: storing snooze/primary/gradual/sunrise/earlyMinutes on workout alarms.
  test('saving workout alarm normalises sleep-only flags off', () async {
    final dirty = PilotAlarm(
      id: 'run',
      label: 'Run',
      type: PilotAlarmType.workout,
      snooze: true,
      primary: true,
      gradual: true,
      sunrise: true,
      earlyMinutes: 25,
    );
    await PilotAlarmStore.save([dirty]);
    final saved = (await PilotAlarmStore.load()).single;
    expect(saved.snooze, isFalse);
    expect(saved.primary, isFalse);
    expect(saved.gradual, isFalse);
    expect(saved.sunrise, isFalse);
    expect(saved.earlyMinutes, 0);
  });

  // why: ringing workout alarms must offer Dismiss only (never Snooze or I'm up),
  //      and programmatic snoozePilotAlarm must refuse non-snoozeable alarms.
  // catches: gating active-wake Snooze solely on alarm.snooze or always showing I'm up.
  testWidgets('ringing workout alarm shows Dismiss only and refuses snooze', (t) async {
    await PilotFlags.set(PilotFlag.alarmScreen, true);
    await PilotFlags.set(PilotFlag.wakeMethods, true);
    final now = DateTime(2026, 11, 23, 18, 0);
    final run = PilotAlarm(
      id: 'run',
      label: 'Evening run',
      type: PilotAlarmType.workout,
      snooze: true, // even a misconstructed in-memory object cannot offer snooze
      days: {1},
      workoutStartMinute: 1020,
      wakeMinute: 1080,
    );
    await PilotAlarmStore.save([run]);
    final app = AppState.forTesting(engine: FakeAlarmEngine());
    app.debugWakeClock = () => now;
    app.debugSnoozeStore = MemorySnoozeStore();
    try {
      app.pilotWake.noteFire(run, now, occurrence: now);
      await pump(
        t,
        ChangeNotifierProvider<AppState>.value(
          value: app,
          child: PilotAlarmScreen(now: now),
        ),
      );
      expect(find.text('Evening run'), findsAtLeastNWidgets(1));
      expect(find.text('Snooze'), findsNothing, reason: 'workout alarm must never offer Snooze');
      expect(find.text("I'm up"), findsNothing, reason: 'workout alarm uses Dismiss, not I am up');
      expect(find.text('Dismiss'), findsOneWidget);

      await app.snoozePilotAlarm();
      expect(app.snooze.status.value.phase, SnoozePhase.idle,
          reason: 'snoozePilotAlarm must ignore non-snoozeable alarms');

      await t.tap(find.text('Dismiss'));
      await t.pumpAndSettle();
      expect(app.pilotWake.acknowledged, isTrue);
      expect(find.text('Dismiss'), findsNothing);
    } finally {
      await t.pumpWidget(const SizedBox());
      app.dispose();
    }
  });

  // why: a ringing plain alarm has one action (v23 "When it rings").
  // catches: a plain alarm falling back to the sleep card's I'm up / Snooze.
  testWidgets('ringing plain alarm shows Dismiss only', (t) async {
    await PilotFlags.set(PilotFlag.alarmScreen, true);
    await PilotFlags.set(PilotFlag.wakeMethods, true);
    final now = DateTime(2026, 11, 23, 14, 30);
    final tea = PilotAlarm(id: 'tea', label: 'Tea break', type: PilotAlarmType.plain, days: {1}, wakeMinute: 14 * 60 + 30);
    await PilotAlarmStore.save([tea]);
    final app = AppState.forTesting(engine: FakeAlarmEngine());
    app.debugWakeClock = () => now;
    app.debugSnoozeStore = MemorySnoozeStore();
    try {
      app.pilotWake.noteFire(tea, now, occurrence: now);
      await pump(
        t,
        ChangeNotifierProvider<AppState>.value(value: app, child: PilotAlarmScreen(now: now)),
      );
      expect(find.text('Tea break'), findsAtLeastNWidgets(1));
      expect(find.text('Dismiss'), findsOneWidget);
      // The card's "Snooze: None" readout is a label (v23 statsOf), not an action.
      expect(find.widgetWithText(TextButton, 'Snooze'), findsNothing);
      expect(find.text("I'm up"), findsNothing);
      await t.tap(find.text('Dismiss'));
      await t.pumpAndSettle();
      expect(app.pilotWake.acknowledged, isTrue);
    } finally {
      await t.pumpWidget(const SizedBox());
      app.dispose();
    }
  });

  // why: sleep alarms must keep Snooze + I'm up unchanged.
  // catches: accidentally removing Snooze or replacing I'm up on sleep alarms.
  testWidgets('ringing sleep alarm keeps Snooze and I am up unchanged', (t) async {
    await PilotFlags.set(PilotFlag.alarmScreen, true);
    await PilotFlags.set(PilotFlag.wakeMethods, true);
    final now = DateTime(2026, 11, 23, 7, 0);
    final sleep = PilotAlarm(
      id: 'work',
      label: 'Work',
      type: PilotAlarmType.sleep,
      snooze: true,
      days: {1},
      wakeMinute: 420,
    );
    await PilotAlarmStore.save([sleep]);
    final app = AppState.forTesting(engine: FakeAlarmEngine());
    app.debugWakeClock = () => now;
    app.debugSnoozeStore = MemorySnoozeStore();
    try {
      app.pilotWake.noteFire(sleep, now, occurrence: now);
      await pump(
        t,
        ChangeNotifierProvider<AppState>.value(
          value: app,
          child: PilotAlarmScreen(now: now),
        ),
      );
      expect(find.text('Snooze'), findsOneWidget);
      expect(find.text("I'm up"), findsOneWidget);
      expect(find.text('Dismiss'), findsNothing);
    } finally {
      await t.pumpWidget(const SizedBox());
      app.dispose();
    }
  });
}
