// pilot-9 fidelity shots: the alarms hub at the v8 mock-up's phone size
// (400 x 780), one PNG per mock-up query. Capture, not a regression test: it
// asserts nothing about pixels and only runs with HUB_SHOTS=1. Each PNG is
// printed as base64 between SHOT_BEGIN and SHOT_END (and written under
// SHOTS_OUT when set) so a Boat run brings it back through its log.
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/haptics/pattern_store.dart' show SavedHapticPattern;
import 'package:openstrap_edge/l10n/app_localizations.dart';
import 'package:openstrap_edge/notify/buzz_sequence.dart';
import 'package:openstrap_edge/notify/notification_prefs.dart';
import 'package:openstrap_edge/pilot/alarm_pilot.dart';
import 'package:openstrap_edge/pilot/alarm_screen.dart';
import 'package:openstrap_edge/pilot/hub/hub_controller.dart';
import 'package:openstrap_edge/pilot/hub/hub_screen.dart';
import 'package:openstrap_edge/pilot/hub/hub_timers.dart';
import 'package:openstrap_edge/state/clock_format.dart';
import 'package:openstrap_edge/state/prefs.dart';
import 'package:openstrap_edge/ui2/theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/bundled_fonts.dart';

final _shot = GlobalKey();
final _capture = Platform.environment['HUB_SHOTS'] != null;

class _Clock implements HubClock {
  _Clock(this.read);
  final DateTime Function() read;
  @override DateTime now() => read();
}

class _Schedules implements HubSchedules {
  @override Future<List<int>> medMinutes(DateTime today) async => [480, 1260];
  @override Future<double?> bedtimeMin() async => null;
}

class _Channels extends ChangeNotifier implements HubChannels {
  final on = <String>{'apps', 'calls', 'alarms'};
  @override bool isOn(String c) => on.contains(c);
  @override Future<void> setOn(String c, bool v) async { v ? on.add(c) : on.remove(c); notifyListeners(); }
  @override (int, int) get apps => (8, 41);
}

NotificationPrefs _prefs() {
  var p = const NotificationPrefs(waterEnabled: true, waterIntervalMin: 30, checkInEnabled: true, medsEnabled: true);
  void patch(String id, int mask) => p = p.withAlertRule({...p.alertRule(id).toJson(), 'enabled': mask != 0, 'destinations': mask});
  patch('meds', 1);
  patch('checkIn', 1);
  patch('reminders', 1);
  patch('water', 2);
  patch('movement', 3);
  patch('windDown', 0);
  patch('health', 3);
  patch('recovery', 1);
  patch('autoDetect', 1);
  patch('napDetect', 1);
  patch('stepGoal', 0);
  patch('device', 3);
  return p;
}

Future<void> _save(WidgetTester t, String name) async {
  final boundary = t.renderObject<RenderRepaintBoundary>(find.byKey(_shot));
  await t.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 1);
    try {
      final bytes = (await image.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
      final out = Platform.environment['SHOTS_OUT'];
      if (out != null) {
        await Directory(out).create(recursive: true);
        await File('$out/$name.png').writeAsBytes(bytes);
      }
      final b64 = base64Encode(bytes);
      stdout.writeln('SHOT_BEGIN $name ${image.width}x${image.height}');
      for (var i = 0; i < b64.length; i += 3000) { stdout.writeln(b64.substring(i, i + 3000 > b64.length ? b64.length : i + 3000)); }
      stdout.writeln('SHOT_END $name');
    } finally { image.dispose(); }
  });
}

void main() {
  setUpAll(loadFonts);
  setUp(() async { SharedPreferences.setMockInitialValues({}); await Prefs.reload(); ClockFormatController.seed(ClockFormat.h24); });
  tearDown(ClockFormatController.debugReset);

  Future<void> shoot(WidgetTester t, String name, {int tab = 0, String? sheet, int sheetTab = 0, String? pattern, int tmode = 0, int open = -1,
      Future<void> Function(WidgetTester, HubTimers)? drive}) async {
    t.view.physicalSize = const Size(400, 780);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final patterns = [for (final (i, n) in ['Ripple', 'Double', 'Pill', 'Climb', 'Ramp', 'Low battery'].indexed)
      SavedHapticPattern(id: 'p$i', name: n, sequence: BuzzSequence([0, 250 + i * 40, 600 + i * 90, 1000 + i * 120]))];
    final ctl = HubController(channels: _Channels(), read: () async => _prefs(), write: (_) async {}, readPatterns: () async => patterns, schedules: _Schedules());
    await ctl.load();
    var at = DateTime(2026, 11, 22, 10);
    final timers = HubTimers(clock: _Clock(() => at), autoTick: false);
    await t.pumpWidget(RepaintBoundary(key: _shot, child: MaterialApp(debugShowCheckedModeBanner: false, theme: buildTheme(Brightness.dark),
      localizationsDelegates: AppLocalizations.localizationsDelegates, supportedLocales: AppLocalizations.supportedLocales,
      home: AlarmsHubScreen(initialTab: tab, controller: ctl, timers: timers, timersMode: tmode, openIntervalEdit: open, initialSheet: sheet, sheetTab: sheetTab, sheetPattern: pattern,
        alarmsTab: PilotAlarmScreen(embedded: true, now: DateTime(2026, 11, 23, 5), onSave: (_) async {}, alarms: [
          PilotAlarm(id: 'w', label: 'Work', wakeMinute: 390, earlyMinutes: 20, days: {1, 2, 3, 4, 5}, primary: true),
          PilotAlarm(id: 'r', label: 'Run', type: PilotAlarmType.workout, wakeMinute: 1350, workoutStartMinute: 1290, days: {2, 4}),
        ])))));
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    if (drive != null) {
      await drive(t, timers);
      at = at.add(const Duration(seconds: 100));
      timers.tick();
      await t.pump();
    }
    await t.pump(const Duration(milliseconds: 400));
    await _save(t, name);
    await t.pumpWidget(const SizedBox());
  }

  final skip = !_capture; // capture only: set HUB_SHOTS=1
  testWidgets('alarms', (t) => shoot(t, 'alarms'), skip: skip);
  testWidgets('reminders', (t) => shoot(t, 'reminders', tab: 2), skip: skip);
  testWidgets('notifs', (t) => shoot(t, 'notifs', tab: 3), skip: skip);
  testWidgets('sheet-water-where', (t) => shoot(t, 'sheet-water-where', tab: 2, sheet: 'water'), skip: skip);
  testWidgets('sheet-water-how', (t) => shoot(t, 'sheet-water-how', tab: 2, sheet: 'water', sheetTab: 1), skip: skip);
  testWidgets('sheet-battery', (t) => shoot(t, 'sheet-battery', tab: 3, sheet: 'device'), skip: skip);
  testWidgets('sheet-calls', (t) => shoot(t, 'sheet-calls', tab: 3, sheet: 'calls'), skip: skip);
  testWidgets('sheet-calls-how', (t) => shoot(t, 'sheet-calls-how', tab: 3, sheet: 'calls', sheetTab: 1), skip: skip);
  testWidgets('pattern-list', (t) => shoot(t, 'pattern-list', tab: 2, sheet: 'water', sheetTab: 1, pattern: 'p3'), skip: skip);
  testWidgets('timers-timer', (t) => shoot(t, 'timers-timer', tab: 1, drive: (t, e) async {
    e.start(300, name: 'Timer');
    e.start(240, name: 'Tea');
    for (final k in ['1', '3', '0']) { await t.tap(find.byKey(ValueKey('hub-key:$k'))); }
    await t.pump();
  }), skip: skip);
  testWidgets('timers-stopwatch', (t) => shoot(t, 'timers-stopwatch', tab: 1, tmode: 1), skip: skip);
  testWidgets('timers-intervals', (t) => shoot(t, 'timers-intervals', tab: 1, tmode: 2, open: 0), skip: skip);
}
