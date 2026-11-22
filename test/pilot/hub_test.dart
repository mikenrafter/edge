// why: pilot-9 alarms hub. The rules (route mapping, why a choice is disabled),
// the controller's writes through the existing AlertRule, the timer engine and
// the tab/sheet UI, all behind PilotFlag.alarmsHub.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/l10n/app_localizations.dart';
import 'package:openstrap_edge/notify/alert_rule.dart';
import 'package:openstrap_edge/notify/notification_prefs.dart';
import 'package:openstrap_edge/pilot/hub/hub_controller.dart';
import 'package:openstrap_edge/pilot/hub/hub_policy.dart';
import 'package:openstrap_edge/pilot/hub/hub_screen.dart';
import 'package:openstrap_edge/pilot/hub/hub_timers.dart';
import 'package:openstrap_edge/pilot/pilot_flags.dart';
import 'package:openstrap_edge/state/prefs.dart';
import 'package:openstrap_edge/ui2/theme.dart' show buildTheme;
import 'package:shared_preferences/shared_preferences.dart';

class _Clock implements HubClock {
  _Clock(this.read);
  final DateTime Function() read;
  @override DateTime now() => read();
}

class _Done implements HubFinishListener {
  _Done(this.names);
  final List<String> names;
  @override void finished(String name) => names.add(name);
}

class _Channels extends ChangeNotifier implements HubChannels {
  final on = <String>{};
  @override bool isOn(String c) => on.contains(c);
  @override Future<void> setOn(String c, bool v) async { v ? on.add(c) : on.remove(c); notifyListeners(); }
  @override (int, int) get apps => (2, 5);
}

HubController _ctl({NotificationPrefs? prefs, List<NotificationPrefs>? writes, _Channels? channels}) {
  var stored = prefs ?? const NotificationPrefs();
  return HubController(channels: channels, read: () async => stored, readPatterns: () async => const [], write: (n) async { stored = n; writes?.add(n); });
}

Future<void> _pump(WidgetTester t, Widget child) async {
  t.view.physicalSize = const Size(412, 915);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(MaterialApp(theme: buildTheme(Brightness.dark), localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales, home: child));
  await t.pump();
  await t.pump();
}

void main() {
  setUp(() async { SharedPreferences.setMockInitialValues({}); await Prefs.reload(); });

  group('policy', () {
    AlertRule rule(int mask, {bool enabled = true}) => AlertRule(id: 'x', kind: 'water', destinations: mask, enabled: enabled, channelPolicyId: 'x');
    // catches: a destination mask read back as the wrong button state.
    test('route follows the stored mask, off wins when disabled', () {
      expect(hubRouteOf(rule(1)), HubRoute.phone);
      expect(hubRouteOf(rule(2)), HubRoute.band);
      expect(hubRouteOf(rule(3)), HubRoute.both);
      expect(hubRouteOf(rule(3, enabled: false)), HubRoute.off);
      expect(hubMask(HubRoute.both), 3);
      expect(hubMask(HubRoute.off), 0);
    });
    // catches: "Band, then phone" becoming selectable before it has behaviour.
    test('band then phone has no storage and is always blocked', () {
      expect(hubMask(HubRoute.then), isNull);
      for (final it in [...hubReminderItems, ...hubNotificationItems]) {
        expect(hubBlockReason(it, HubRoute.then), hubComingLater, reason: it.id);
      }
    });
    // catches: other apps' kinds getting a phone notification on top of their own.
    test('other-app kinds block the phone choices with the app named', () {
      final calls = hubItemById('calls')!;
      expect(hubBlockReason(calls, HubRoute.phone), "Phone app already rings, so we don't");
      expect(hubBlockReason(calls, HubRoute.both), "Phone app already rings, so we don't");
      expect(hubBlockReason(calls, HubRoute.band), isNull);
      expect(hubBlockReason(calls, HubRoute.off), isNull);
      expect(hubBlockReason(hubItemById('clock')!, HubRoute.phone), "Clock app already rings, so we don't");
    });
    // catches: a band choice offered when the band cannot buzz.
    test('battery at 0 % blocks the band choices in place', () {
      final b = hubItemById('device')!;
      expect(hubBlockReason(b, HubRoute.band, batteryPct: 0), "Can't buzz at 0%: raise the level");
      expect(hubBlockReason(b, HubRoute.both, batteryPct: 0), isNotNull);
      expect(hubBlockReason(b, HubRoute.phone, batteryPct: 0), isNull);
      expect(hubBlockReason(b, HubRoute.band, batteryPct: 5), isNull);
    });
    // catches: offering Band for a schedule the band cannot run (falls back silently).
    test('band schedule unavailable kinds disable band choices', () {
      final c = hubItemById('checkIn')!;
      final r = const NotificationPrefs().alertRule('checkIn');
      expect(hubBlockReason(c, HubRoute.band, rule: r), "The band can't run this schedule yet");
      expect(hubBlockReason(c, HubRoute.phone, rule: r), isNull);
    });
    // catches: the read-only quiet line disagreeing with what AlertPolicy does.
    test('quiet line is the release class AlertPolicy uses', () {
      const prefs = NotificationPrefs();
      expect(hubQuietOf(prefs.alertRule('water')), HubQuiet.skip);
      expect(hubQuietOf(prefs.alertRule('meds')), HubQuiet.ring);
      expect(hubQuietOf(prefs.alertRule('health')), HubQuiet.wait);
    });
    // catches: a battery level the stored setting would clamp.
    test('battery levels stay inside the stored bounds', () {
      expect(hubBatteryLevels.first, NotificationPrefs.batteryPctMin);
      expect(hubBatteryLevels.last, NotificationPrefs.batteryPctMax);
    });
    // catches: rows in the wrong tab.
    test('reminders and notifications list the v8 groups', () {
      expect([for (final i in hubReminderItems) i.id], ['meds', 'checkIn', 'reminders', 'water', 'movement', 'windDown']);
      expect([for (final i in hubNotificationItems) i.id], ['health', 'recovery', 'autoDetect', 'napDetect', 'stepGoal', 'device', 'relay', 'calls', 'clock']);
    });
  });

  group('controller', () {
    // catches: the hub writing somewhere other than the AlertRule Settings reads.
    test('a route is written to the existing rule and read back', () async {
      final writes = <NotificationPrefs>[];
      final ctl = _ctl(writes: writes)..prefs = const NotificationPrefs();
      await ctl.load();
      final water = hubItemById('water')!;
      await ctl.setRoute(water, HubRoute.both);
      expect(ctl.prefs.alertRule('water').destinations, 3);
      expect(ctl.routeOf(water), HubRoute.both);
      expect(writes, hasLength(1));
      await ctl.setRoute(water, HubRoute.off);
      expect(ctl.prefs.alertRule('water').enabled, false);
      expect(ctl.routeOf(water), HubRoute.off);
    });
    // catches: "Band, then phone" writing a destination mask.
    test('band then phone writes nothing', () async {
      final writes = <NotificationPrefs>[];
      final ctl = _ctl(writes: writes);
      await ctl.load();
      await ctl.setRoute(hubItemById('water')!, HubRoute.then);
      expect(writes, isEmpty);
    });
    // catches: other-app rows enabling a phone path or writing an AlertRule.
    test('other-app rows toggle their relay channel, band only', () async {
      final channels = _Channels(), writes = <NotificationPrefs>[];
      final ctl = _ctl(channels: channels, writes: writes);
      await ctl.load();
      final calls = hubItemById('calls')!;
      expect(ctl.routeOf(calls), HubRoute.off);
      await ctl.setRoute(calls, HubRoute.phone);
      expect(channels.on, isEmpty);
      await ctl.setRoute(calls, HubRoute.band);
      expect(channels.on, {'calls'});
      expect(ctl.routeOf(calls), HubRoute.band);
      await ctl.setRoute(calls, HubRoute.off);
      expect(channels.on, isEmpty);
      expect(writes, isEmpty);
    });
    // catches: a failed write leaving the row on a value that was never stored.
    test('a refused write reloads the stored value', () async {
      final ctl = HubController(read: () async => const NotificationPrefs(), readPatterns: () async => const [], write: (_) async => throw StateError('no'));
      await ctl.load();
      final water = hubItemById('water')!;
      await ctl.setRoute(water, HubRoute.both);
      expect(ctl.routeOf(water), HubRoute.off);
      expect(ctl.error, contains('no'));
    });
    // catches: the water settings and battery level not reaching the stored prefs.
    test('item settings write the existing prefs', () async {
      final ctl = _ctl();
      await ctl.load();
      await ctl.setWaterEvery(90);
      await ctl.setWaterAssume(true);
      await ctl.setBatteryPct(25);
      expect(ctl.prefs.waterIntervalMin, 90);
      expect(ctl.prefs.waterAssumeDrank, true);
      expect(ctl.prefs.waterAssumeSinceMs, isNotNull);
      expect(ctl.prefs.batteryAlertPct, 25);
    });
  });

  group('timers', () {
    var at = DateTime(2026, 11, 22, 20);
    final clock = _Clock(() => at);
    setUp(() => at = DateTime(2026, 11, 22, 20));
    HubTimers engine() => HubTimers(clock: clock, autoTick: false);
    // catches: time counted in ticks (drifts) instead of read from the clock.
    test('a timer counts down from the clock and finishes once', () {
      final e = engine();
      final done = <String>[];
      e.onFinished = _Done(done);
      final t = e.start(60, name: 'Tea');
      at = at.add(const Duration(seconds: 59));
      e.tick();
      expect(t.leftMs(at), 1000);
      expect(done, isEmpty);
      at = at.add(const Duration(seconds: 2));
      e.tick();
      e.tick();
      expect(t.done, true);
      expect(done, ['Tea']);
    });
    // catches: pause losing time, or +1:00 not moving the end.
    test('pause holds the time and +1:00 adds a minute', () {
      final e = engine();
      final t = e.start(120);
      at = at.add(const Duration(seconds: 30));
      e.pauseResume(t);
      at = at.add(const Duration(minutes: 10));
      expect(t.leftMs(at), 90000);
      e.addMinute(t);
      expect(t.leftMs(at), 150000);
      expect(t.totalMs, 180000);
      e.pauseResume(t);
      at = at.add(const Duration(seconds: 150));
      e.tick();
      expect(t.done, true);
    });
    // catches: several timers sharing one clock, or Cancel removing the wrong one.
    test('several run at once; cancel removes only its own', () {
      final e = engine();
      final a = e.start(60, name: 'A'), b = e.start(300, name: 'B');
      expect(e.timers.map((t) => t.name), ['B', 'A']);
      e.cancel(b);
      expect(e.timers, [a]);
    });
    // catches: a running timer vanishing when the screen is rebuilt.
    test('the shared engine outlives any screen', () {
      expect(identical(HubTimers.shared, HubTimers.shared), true);
    });
    // catches: laps measured from zero instead of from the previous lap.
    test('stopwatch laps split from the previous lap and reset clears', () {
      final e = engine();
      e.swToggle();
      at = at.add(const Duration(seconds: 12));
      e.swLap();
      at = at.add(const Duration(seconds: 8));
      e.swLap();
      expect([for (final l in e.laps) l.splitMs], [8000, 12000]);
      e.swToggle();
      at = at.add(const Duration(hours: 1));
      expect(e.swElapsedMs(), 20000);
      e.swReset();
      expect(e.swElapsedMs(), 0);
      expect(e.laps, isEmpty);
    });
    // catches: Tabata phases off by one (work 20, rest 10, eight rounds).
    test('Tabata is 20 on, 10 off, eight rounds, then done', () {
      final v = HubIntervals('Tabata', 20, 10, 8);
      expect(v.totalSec, 240);
      var p = hubIntervalPhase(v, 0)!;
      expect((p.round, p.working, p.leftSec), (1, true, 20));
      p = hubIntervalPhase(v, 20000)!;
      expect((p.round, p.working, p.leftSec), (1, false, 10));
      p = hubIntervalPhase(v, 30000)!;
      expect((p.round, p.working), (2, true));
      p = hubIntervalPhase(v, 239999)!;
      expect((p.round, p.working), (8, false));
      expect(hubIntervalPhase(v, 240000), isNull);
    });
    // catches: the run never ending, or ending without the band buzz.
    test('an interval run ends and buzzes once', () {
      final e = engine();
      final done = <String>[];
      e.onFinished = _Done(done);
      e.startIntervals(e.saved.first);
      at = at.add(const Duration(seconds: 100));
      e.tick();
      expect(e.running, isNotNull);
      at = at.add(const Duration(seconds: 141));
      e.tick();
      expect(e.running, isNull);
      expect(done, ['Tabata']);
    });
    // catches: keypad digits entering from the wrong side.
    test('keypad shifts digits in from the right', () {
      var e = '';
      for (final k in ['1', '3', '0']) { e = hubEntryKey(e, k); }
      expect(hubEntrySeconds(e), 90);
      e = hubEntryKey(e, '00');
      expect(hubEntrySeconds(e), 3600 + 30 * 60 + 0);
      expect(hubEntryKey('', '0'), '');
      expect(hubEntryKey('123456', '7'), '123456');
      expect(hubEntryKey('12', '⌫'), '1');
      expect(hubClock(3725), '1:02:05');
      expect(hubClock(75), '1:15');
    });
  });

  group('hub screen', () {
    // catches: the hub turning on by itself.
    test('the hub flag is off by default', () => expect(PilotFlag.alarmsHub.enabled, false));

    Widget hub(HubController c, {int tab = 0, String? sheet, int sheetTab = 0, String? pattern, int tmode = 0}) =>
        AlarmsHubScreen(initialTab: tab, controller: c, timers: HubTimers(autoTick: false), alarmsTab: const Center(child: Text('alarm list')),
            initialSheet: sheet, sheetTab: sheetTab, sheetPattern: pattern, timersMode: tmode);

    // catches: tab order or the FAB showing on tabs that must not have it.
    testWidgets('four tabs in order; FAB only on Reminders and Timers > Intervals', (t) async {
      final c = _ctl();
      await c.load();
      await _pump(t, hub(c, tab: 2));
      final names = [for (final k in ['alarms', 'timers', 'reminders', 'notifs']) t.getTopLeft(find.byKey(ValueKey('hub-tab-button:$k'))).dx];
      expect(names, [...names]..sort());
      // v8 .tabs: four equal cells that all fit the phone width (no scrolling pills).
      for (final k in ['alarms', 'timers', 'reminders', 'notifs']) {
        final r = t.getRect(find.byKey(ValueKey('hub-tab-button:$k')));
        expect(r.left, greaterThanOrEqualTo(0));
        expect(r.right, lessThanOrEqualTo(412));
        expect(r.width, closeTo(t.getRect(find.byKey(const ValueKey('hub-tab-button:alarms'))).width, 1));
      }
      expect(find.byKey(const ValueKey('hub-fab')), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('hub-tab-button:notifs')));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('hub-fab')), findsNothing);
      await t.tap(find.byKey(const ValueKey('hub-tab-button:timers')));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('hub-fab')), findsNothing);
      expect(find.byKey(const ValueKey('hub-timers-mode:timer')), findsOneWidget, reason: 'timers tab shown');
      await t.tap(find.byKey(const ValueKey('hub-timers-mode:intervals')));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('hub-fab')), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('hub-tab-button:alarms')));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('hub-fab')), findsNothing);
    });

    // catches: a missing row, or rows outside their v8 group.
    testWidgets('reminders and notifications show every row with a 76 px button', (t) async {
      final channels = _Channels()..on.add('apps');
      final c = _ctl(channels: channels);
      await c.load();
      await _pump(t, hub(c, tab: 2));
      for (final id in ['meds', 'checkIn', 'reminders', 'water', 'movement', 'windDown']) { expect(find.byKey(ValueKey('hub-row:$id')), findsOneWidget, reason: id); }
      for (final s in ['AT SET TIMES', 'REPEATING', 'WHEN SOMETHING HAPPENS', 'ELSEWHERE']) { expect(find.text(s), findsOneWidget); }
      expect(t.getSize(find.byKey(const ValueKey('hub-route-button:water'))).width, 76);
      await t.tap(find.byKey(const ValueKey('hub-tab-button:notifs')));
      await t.pump();
      for (final id in ['health', 'recovery', 'autoDetect', 'napDetect', 'stepGoal', 'device', 'relay', 'calls', 'clock']) { expect(find.byKey(ValueKey('hub-row:$id')), findsOneWidget, reason: id); }
      expect(find.text('2 of 5 apps buzz the band'), findsOneWidget);
    });

    // catches: the sheet changing height between Where and How, a Done button, or Band, then phone being selectable.
    testWidgets('sheet: constant height, five routes, band then phone disabled with its reason', (t) async {
      final writes = <NotificationPrefs>[];
      final c = _ctl(writes: writes);
      await c.load();
      await _pump(t, hub(c, tab: 2));
      await t.tap(find.byKey(const ValueKey('hub-route-button:water')));
      await t.pumpAndSettle();
      final h = t.getSize(find.byKey(const ValueKey('hub-sheet'))).height;
      for (final r in ['band', 'phone', 'both', 'then', 'off']) { expect(find.byKey(ValueKey('hub-route:$r')), findsOneWidget); }
      expect(find.text(hubComingLater), findsOneWidget);
      expect(find.text('Done'), findsNothing);
      await t.tap(find.byKey(const ValueKey('hub-route:then')));
      await t.pump();
      expect(writes, isEmpty);
      await t.tap(find.byKey(const ValueKey('hub-route:both')));
      await t.pump();
      expect(c.prefs.alertRule('water').destinations, 3);
      await t.tap(find.byKey(const ValueKey('hub-sheet-tab:how')));
      await t.pump();
      expect(t.getSize(find.byKey(const ValueKey('hub-sheet'))).height, h);
      expect(find.byKey(const ValueKey('hub-water-every')), findsOneWidget);
      expect(find.byKey(const ValueKey('hub-water-assume')), findsOneWidget);
    });

    // catches: the item-settings footer appearing for items without a stored setting.
    testWidgets('only water and the battery pin item settings', (t) async {
      final c = _ctl(channels: _Channels());
      await c.load();
      await _pump(t, hub(c, tab: 3, sheet: 'health'));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('hub-item-settings')), findsNothing);
      Navigator.of(t.element(find.byKey(const ValueKey('hub-sheet')))).pop();
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('hub-route-button:device')));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('hub-battery-level')), findsOneWidget);
    });

    // catches: a phone route offered for an app that already notifies.
    testWidgets('incoming calls: phone routes are disabled in place with the reason', (t) async {
      final channels = _Channels();
      final c = _ctl(channels: channels);
      await c.load();
      await _pump(t, hub(c, tab: 3, sheet: 'calls'));
      await t.pumpAndSettle();
      expect(find.text("Phone app already rings, so we don't"), findsNWidgets(2));
      await t.tap(find.byKey(const ValueKey('hub-route:phone')));
      await t.pump();
      expect(channels.on, isEmpty);
      await t.tap(find.byKey(const ValueKey('hub-route:band')));
      await t.pump();
      expect(channels.on, {'calls'});
    });

    // catches: a timer lost when the tab is left and re-entered.
    testWidgets('a running timer survives leaving the tab', (t) async {
      final c = _ctl();
      await c.load();
      await _pump(t, hub(c, tab: 1));
      for (final k in ['5', '0', '0']) { await t.tap(find.byKey(ValueKey('hub-key:$k'))); }
      await t.pump();
      await t.tap(find.byKey(const ValueKey('hub-timer-start')));
      await t.pump();
      expect(find.byKey(const ValueKey('hub-timer-left:1')), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('hub-tab-button:reminders')));
      await t.pump();
      await t.tap(find.byKey(const ValueKey('hub-tab-button:timers')));
      await t.pump();
      expect(find.byKey(const ValueKey('hub-timer-left:1')), findsOneWidget);
      expect(find.text('5:00'), findsWidgets);
    });
  });
}
