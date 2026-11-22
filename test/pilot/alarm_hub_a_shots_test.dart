// why: review screenshots of lane A (alarm types, hairline) at the mock-up's 430 x 800 view.
// Assertions are light; the PNGs (CLS_SHOTS_DIR) are paired with the mock-up in alarms-hub/fidelity/.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:openstrap_edge/l10n/app_localizations.dart';
import 'package:openstrap_edge/pilot/alarm_pilot.dart';
import 'package:openstrap_edge/pilot/alarm_screen.dart';
import 'package:openstrap_edge/pilot/pilot_flags.dart';
import 'package:openstrap_edge/state/clock_format.dart';
import 'package:openstrap_edge/state/prefs.dart';
import 'package:openstrap_edge/ui2/theme.dart';
import '../support/pilot_shots.dart';
import '../support/skeleton_fixture.dart' show skLoadAppFonts;

final _l = lookupAppLocalizations(const Locale('en'));
final _now = DateTime(2026, 11, 19, 12);
List<PilotAlarm> _alarms() => [
      PilotAlarm(id: 'work', label: 'Work', primary: true, wakeMinute: 390, earlyMinutes: 20, gradual: true, gradualMinutes: 15, phoneSound: true, soundDelayMinutes: 3, days: {1, 2, 3, 4, 5}),
      PilotAlarm(id: 'run', label: 'Run', type: PilotAlarmType.workout, wakeMinute: 1350, workoutStartMinute: 1290, days: {2, 4}),
      PilotAlarm(id: 'bins', label: 'Bins out', type: PilotAlarmType.plain, wakeMinute: 1140, days: {3}),
    ];

Future<void> _show(WidgetTester t, Widget child, String name) async {
  t.view.physicalSize = const Size(430, 800);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(pilotShot(MaterialApp(
    theme: buildTheme(Brightness.dark),
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: child,
  )));
  await t.pumpAndSettle();
  await takePilotShot(t, name);
}

void main() {
  setUpAll(skLoadAppFonts);
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await Prefs.reload();
    ClockFormatController.seed(ClockFormat.h24);
    await PilotFlags.set(PilotFlag.alarmScreen, true);
    await PilotFlags.set(PilotFlag.wakeMethods, true);
  });
  tearDown(ClockFormatController.debugReset);

  testWidgets('list, flag off and on', (t) async {
    await _show(t, PilotAlarmScreen(now: _now, alarms: _alarms(), onSave: (_) async {}), 'a-list');
    await t.pumpWidget(const SizedBox());
    await PilotFlags.set(PilotFlag.alarmHairline, true);
    await _show(t, PilotAlarmScreen(now: _now, alarms: _alarms(), onSave: (_) async {}), 'a-list-hairline');
    expect(find.byKey(const ValueKey('pilot-hairline:work')), findsOneWidget);
  });

  testWidgets('type picker', (t) async {
    await _show(t, PilotAlarmScreen(now: _now, alarms: _alarms(), onSave: (_) async {}), 'a-list-pre-add');
    await t.tap(find.byTooltip(_l.pilotAddAlarm));
    await t.pumpAndSettle();
    await takePilotShot(t, 'a-add-sheet');
    expect(find.byKey(const ValueKey('pilot-add:plain')), findsOneWidget);
  });

  testWidgets('plain and workout editors', (t) async {
    final alarms = _alarms();
    await _show(t, PilotAlarmEditor(alarm: alarms[2], now: _now, onSave: (_) async {}), 'a-editor-plain');
    await t.tap(find.byKey(ValueKey('pilot-alarm-tab:${_l.pilotRinging}')));
    await t.pumpAndSettle();
    await takePilotShot(t, 'a-editor-plain-ringing');
    await t.pumpWidget(const SizedBox());
    await _show(t, PilotAlarmEditor(alarm: alarms[1], now: _now, onSave: (_) async {}), 'a-editor-workout-window');
    await t.tap(find.byKey(ValueKey('pilot-alarm-tab:${_l.pilotHeartRate}')));
    await t.pumpAndSettle();
    await takePilotShot(t, 'a-editor-workout-heart-rate');
    expect(find.byKey(const ValueKey('pilot-backstop')), findsOneWidget);
  });
}
