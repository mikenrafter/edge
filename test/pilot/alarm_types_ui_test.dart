// why: the Add sheet, editors and ringing card for the three alarm types (hub pilot batch 1).
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:openstrap_edge/l10n/app_localizations.dart';
import 'package:openstrap_edge/pilot/alarm_pilot.dart';
import 'package:openstrap_edge/pilot/alarm_screen.dart';
import 'package:openstrap_edge/state/prefs.dart';
import 'screens_test.dart' show pump;

void main() {
  final l = lookupAppLocalizations(const Locale('en'));
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await Prefs.reload();
  });

  // catches: the Add sheet missing Plain, or Plain opening a sleep/workout editor.
  testWidgets('Add offers Plain and opens a plain editor with an inert primary row', (t) async {
    final saved = <List<PilotAlarm>>[];
    await pump(t, PilotAlarmScreen(now: DateTime(2026, 11, 23, 5), alarms: const [], onSave: (a) async => saved.add(a)));
    await t.tap(find.byTooltip('Add alarm'));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('pilot-add:plain')), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('pilot-add:plain')));
    await t.pumpAndSettle();
    expect(find.text('New plain alarm'), findsOneWidget);
    expect(find.byKey(ValueKey('pilot-alarm-tab:${l.pilotTimeTab}')), findsOneWidget);
    expect(find.byKey(ValueKey('pilot-alarm-tab:${l.pilotRinging}')), findsOneWidget);
    // v23 keeps the primary row for a plain alarm, inert: it cannot be the primary alarm.
    expect(find.byKey(const ValueKey('pilot-primary')), findsOneWidget);
    await t.tap(find.byKey(ValueKey('pilot-alarm-tab:${l.pilotRinging}')));
    await t.pumpAndSettle();
    expect(find.textContaining('One action: Dismiss. No snooze'), findsOneWidget);
    await t.tap(find.text('Save'));
    await t.pumpAndSettle();
    expect(saved.single.single.type, PilotAlarmType.plain);
    expect(saved.single.single.snooze, isFalse);
    expect(t.takeException(), isNull);
  });

  // catches: a workout editor with no Backstop switch, or one that does not reach the saved alarm.
  testWidgets('workout editor Backstop switch is on by default and saves off', (t) async {
    PilotAlarm? saved;
    final run = PilotAlarm(id: 'run', label: 'Run', type: PilotAlarmType.workout, wakeMinute: 1080, workoutStartMinute: 1020);
    await pump(t, PilotAlarmEditor(alarm: run, now: DateTime(2026, 11, 23, 5), onSave: (a) async => saved = a));
    await t.tap(find.byKey(ValueKey('pilot-alarm-tab:${l.pilotHeartRate}')));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('pilot-backstop')), findsOneWidget);
    expect(find.textContaining('On: the band is armed'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('pilot-backstop')));
    await t.pumpAndSettle();
    expect(find.textContaining('Off: only the app rings'), findsOneWidget);
    await t.tap(find.text('Save'));
    await t.pumpAndSettle();
    expect(saved?.backstop, isFalse);
    expect(t.takeException(), isNull);
  });
}
