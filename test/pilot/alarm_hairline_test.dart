// why: the optional alarm hairline (hub pilot batch 2) lists EVERY event of an alarm and
//      only shows with its own Labs flag.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:openstrap_edge/l10n/app_localizations.dart';
import 'package:openstrap_edge/pilot/alarm_hairline.dart';
import 'package:openstrap_edge/pilot/alarm_pilot.dart';
import 'package:openstrap_edge/pilot/alarm_screen.dart';
import 'package:openstrap_edge/pilot/pilot_flags.dart';
import 'package:openstrap_edge/state/clock_format.dart';
import 'package:openstrap_edge/state/prefs.dart';
import 'screens_test.dart' show pump;

void main() {
  final l = lookupAppLocalizations(const Locale('en'));
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await Prefs.reload();
    ClockFormatController.seed(ClockFormat.h24);
  });
  tearDown(ClockFormatController.debugReset);

  // catches: dropping any wake method or snooze from the card's line.
  test('a sleep alarm lists every event in time order', () async {
    await PilotFlags.set(PilotFlag.wakeMethods, true);
    final work = PilotAlarm(
      id: 'work', label: 'Work', wakeMinute: 390, earlyMinutes: 20,
      gradual: true, gradualMinutes: 15, sunrise: true, sunriseMinutes: 30,
      phoneSound: true, soundDelayMinutes: 3, phoneVibration: true, vibrationDelayMinutes: 5,
      phoneFlash: true, flashDelayMinutes: 8, snoozeMinutes: 9, maxSnoozes: 3,
    );
    final events = hairlineEvents(work, l);
    expect(events.map((e) => e.id).toList(), [
      'sunrise', 'early', 'gradual', 'wake', 'backup', 'sound', 'vibration', 'flash',
      'snooze:1', 'snooze:2', 'snooze:3',
    ]);
    expect(events.map((e) => e.minute).toList(), [360, 370, 375, 390, 390, 393, 395, 398, 399, 408, 417]);
  });

  // catches: methods off still drawing phone effects, or a workout losing its backstop.
  test('workout shows window, ring and backstop; the backstop follows its switch; plain shows one ring', () {
    final run = PilotAlarm(id: 'run', label: 'Run', type: PilotAlarmType.workout, wakeMinute: 1350, workoutStartMinute: 1290);
    expect(hairlineEvents(run, l).map((e) => e.id).toList(), ['window', 'wake', 'backstop']);
    run.backstop = false;
    expect(hairlineEvents(run, l).map((e) => e.id).toList(), ['window', 'wake']);
    final bins = PilotAlarm(id: 'bins', label: 'Bins', type: PilotAlarmType.plain, wakeMinute: 1140);
    expect(hairlineEvents(bins, l).map((e) => e.id).toList(), ['wake']);
  });

  // catches: quiet time over midnight dropping the morning half or painting outside the span.
  test('quiet time over midnight dots only the part inside the span', () {
    const quiet = HairlineQuiet(1320, 420);
    expect(hairlineQuietSegments(quiet, 370, 410), [(370, 410)]);
    expect(hairlineQuietSegments(quiet, 400, 460), [(400, 420)]);
    expect(hairlineQuietSegments(quiet, 600, 700), isEmpty);
    expect(hairlineQuietSegments(const HairlineQuiet(60, 120), 0, 100), [(60, 100)]);
  });

  // catches: the hairline appearing with its flag off, or missing its start/end labels with it on.
  testWidgets('cards show the hairline only with the flag on, with first and last event times', (t) async {
    final alarm = PilotAlarm(id: 'a', label: 'Work', wakeMinute: 390, earlyMinutes: 20);
    await pump(t, PilotAlarmScreen(now: DateTime(2026, 11, 23, 5), alarms: [alarm], onSave: (_) async {}));
    expect(find.byKey(const ValueKey('pilot-hairline:a')), findsNothing);
    await t.pumpWidget(const SizedBox());
    await PilotFlags.set(PilotFlag.alarmHairline, true);
    await pump(t, PilotAlarmScreen(now: DateTime(2026, 11, 23, 5), alarms: [alarm], onSave: (_) async {}));
    expect(find.byKey(const ValueKey('pilot-hairline:a')), findsOneWidget);
    expect(find.descendant(of: find.byKey(const ValueKey('pilot-hairline:a')), matching: find.text('06:10')), findsOneWidget);
    expect(find.descendant(of: find.byKey(const ValueKey('pilot-hairline:a')), matching: find.text('06:30')), findsWidgets);
    expect(t.takeException(), isNull);
  });

  test('the flag is off by default', () {
    expect(PilotFlag.alarmHairline.enabled, isFalse);
  });
}
