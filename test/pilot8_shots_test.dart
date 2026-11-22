// pilot-8 review shots: header per pass label, a background pass, the day
// strip with an 82 s and a 10 min band gap, Labs with Your day nested, and the
// pull wheel at the trigger line. Capture, not a regression test: it asserts
// nothing about pixels. Each PNG is printed as base64 between SHOT_BEGIN and
// SHOT_END so a Boat run brings it back through its log (SHOTS_OUT also writes).
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/pilot/pilot_flags.dart';
import 'package:openstrap_edge/pilot/sync_strip.dart';
import 'package:openstrap_edge/pilot/sync_strip_policy.dart';
import 'package:openstrap_edge/state/clock_format.dart';
import 'package:openstrap_edge/state/derive_progress.dart';
import 'package:openstrap_edge/state/locale_controller.dart';
import 'package:openstrap_edge/state/prefs.dart';
import 'package:openstrap_edge/theme/theme_controller.dart';
import 'package:openstrap_edge/ui2/app_shell.dart';
import 'package:openstrap_edge/ui2/day_timeline/day_graph.dart';
import 'package:openstrap_edge/ui2/home_header.dart';
import 'package:openstrap_edge/ui2/profile/settings.dart';
import 'package:openstrap_edge/ui2/theme.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/bundled_fonts.dart';
import 'support/header_rows_fakes.dart';
import 'support/home_header_pilot_fakes.dart';
import 'support/tabs_consistency_fakes.dart';
import 'support/themed_settings_helpers.dart';
import 'package:openstrap_edge/ui2/profile/profile.dart' show accordionPrefKey;

const _w = 412.0, _h = 915.0, _dpr = 2.625;
final _shot = GlobalKey();

void _phone(WidgetTester t) {
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = const Size(_w, _h);
  addTearDown(t.view.reset);
}

Future<void> _save(WidgetTester t, String name) async {
  final boundary = t.renderObject<RenderRepaintBoundary>(find.byKey(_shot));
  await t.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: _dpr);
    try {
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      final bytes = data!.buffer.asUint8List();
      final out = Platform.environment['SHOTS_OUT'];
      if (out != null) {
        await Directory(out).create(recursive: true);
        await File('$out/$name.png').writeAsBytes(bytes);
      }
      final b64 = base64Encode(bytes);
      stdout.writeln('SHOT_BEGIN $name ${image.width}x${image.height}');
      for (var i = 0; i < b64.length; i += 3000) {
        stdout.writeln(b64.substring(i, i + 3000 > b64.length ? b64.length : i + 3000));
      }
      stdout.writeln('SHOT_END $name');
    } finally {
      image.dispose();
    }
  });
}

class _SettingsApp extends PilotHeaderApp {
  @override
  Future<bool?> isIgnoringBatteryOptimizations() async => true;
  @override
  Future<bool> hasOemAutostartSettings() async => true;
  @override
  Future<int> dataFileBytes() async => 12 * 1024 * 1024;
  @override
  Future<void> refreshAiReminders() async {}
  @override
  Future<void> refreshPilotAlarms({bool sourceChanged = false}) async {}
}

class _PullApp extends PilotHeaderApp {
  _PullApp() : super(pres: pilotIdle(), battery: 49) {
    repo = EmptyTabsRepo();
  }
}

void main() {
  setUpAll(loadFonts);
  setUp(h24);
  tearDown(ClockFormatController.debugReset);

  Widget header() => const HomeHeader(
        tab: HomeHeaderTab.today, day: '2026-11-19', days: ['2026-11-19', '2026-11-17'], onDay: _noop);

  Future<void> headerShot(WidgetTester t, String name, PassOrigin origin,
      {bool expand = false, bool background = false}) async {
    _phone(t);
    await pilotPrefs();
    final app = PilotHeaderApp(pres: pilotSync('deriving'), battery: 50);
    addTearDown(app.dispose);
    await withClock(Clock.fixed(pilotNow), () async {
      await t.pumpWidget(pilotApp(app, Scaffold(body: RepaintBoundary(key: _shot, child: ColoredBox(
        color: Colors.black,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const SizedBox(height: 44),
          Padding(padding: const EdgeInsets.symmetric(horizontal: 16), child: header()),
          const SizedBox(height: 12),
        ]),
      )))));
      await t.pump();
      if (background) {
        app.setPres(pilotIdle());
        app.derive.value = DeriveProgress(origin: PassOrigin.background, dayIndex: 1, dayTotal: 3);
      } else {
        app.derive.value = DeriveProgress(origin: origin, dayIndex: 1, dayTotal: 3);
      }
      await t.pump();
      if (expand) {
        await t.tapAt(t.getTopLeft(find.byKey(const ValueKey('home-header-pill'))) + const Offset(52, 22));
        await t.pump();
        await t.pump(const Duration(milliseconds: 300));
      }
      await _save(t, name);
      await t.pumpWidget(const SizedBox());
    });
  }

  testWidgets('header: sync pass', (t) => headerShot(t, 'header-sync-calculating', PassOrigin.sync));
  testWidgets('header: manual pass', (t) => headerShot(t, 'header-manual-recalculating', PassOrigin.manual));
  testWidgets('header: import pass', (t) => headerShot(t, 'header-import-importing', PassOrigin.import));
  testWidgets('header: user edit', (t) => headerShot(t, 'header-edit-updating', PassOrigin.userEdit));
  testWidgets('header: manual pass expanded',
      (t) => headerShot(t, 'header-manual-expanded', PassOrigin.manual, expand: true));
  testWidgets('header: background pass stays idle',
      (t) => headerShot(t, 'header-background-idle', PassOrigin.background, background: true));

  for (final (name, gap) in [('82s', 82), ('10min', 600)]) {
    testWidgets('day strip with a $name band gap', (t) async {
      _phone(t);
      SharedPreferences.setMockInitialValues({});
      await Prefs.reload();
      const last = 71200;
      final graph = DayGraph(dayStart: 35200, hr: List.generate(1440, (i) => 65 + (i % 30).toDouble()));
      await t.pumpWidget(RepaintBoundary(key: _shot, child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: buildTheme(Brightness.dark),
        home: Scaffold(body: Padding(padding: const EdgeInsets.fromLTRB(16, 60, 16, 16),
          child: SyncStripRow(
            window: SyncStripWindow(now: last + gap, last: last, connected: true, reportedNewest: last + gap - 2),
            count: 0, graphs: [graph], onOpen: () {})),
        ),
      )));
      await t.pump();
      await _save(t, 'strip-gap-$name');
      await t.pumpWidget(const SizedBox());
    });
  }

  testWidgets('Labs with Your day nested under Timelines', (t) async {
    _phone(t);
    SharedPreferences.setMockInitialValues({
      PilotFlag.homeHeader.key: true,
      PilotFlag.alarmScreen.key: false,
      PilotFlag.sleepSummary.key: true,
      PilotFlag.observations.key: true,
      PilotFlag.timelines.key: true,
      PilotFlag.wakeMethods.key: true,
      for (final id in ['settings_band', 'settings_alerts', 'settings_data_privacy',
        'settings_connections', 'settings_community'])
        accordionPrefKey(id): false,
    });
    await Prefs.reload();
    final app = _SettingsApp();
    final theme = ThemeController.seed(AppThemeChoice.dark, Brightness.dark);
    addTearDown(app.dispose);
    addTearDown(theme.dispose);
    await t.pumpWidget(pilotApp(app, MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: theme),
        ChangeNotifierProvider(create: (_) => LocaleController.seed(null)),
        ChangeNotifierProvider(create: (_) => ClockFormatController.seed(ClockFormat.h24)),
      ],
      child: RepaintBoundary(key: _shot, child: const MoreSettings()),
    )));
    await t.pumpAndSettle();
    await t.scrollUntilVisible(accordionById('settings_labs'), 300);
    await t.pumpAndSettle();
    await t.ensureVisible(find.text('Your day'));
    await t.pumpAndSettle();
    await _save(t, 'labs-your-day-nested');
  });

  testWidgets('pull wheel at the trigger line', (t) async {
    _phone(t);
    await pilotPrefs();
    final app = _PullApp();
    addTearDown(app.dispose);
    await withClock(Clock.fixed(pilotNow), () async {
      await t.pumpWidget(pilotApp(app, Scaffold(body: RepaintBoundary(key: _shot, child: pilotTab(ShellDomain.today)))));
      await t.pump();
      await t.pump(const Duration(milliseconds: 250));
      final g = await t.startGesture(const Offset(180, 130));
      await g.moveBy(const Offset(0, 25));
      await t.pump();
      for (var i = 0; i < 12; i++) {
        await g.moveBy(const Offset(0, 14));
        await t.pump(const Duration(milliseconds: 30));
      }
      await _save(t, 'pull-wheel-trigger');
      await g.up();
      await t.pumpAndSettle();
    });
  });
}

void _noop(String _) {}
