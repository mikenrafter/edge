// pilot-8 demo video capture: the real Home screen inside AppShell, Standard
// and Compact header, driven through one scripted 30 s sequence on a fake clock
// (15 fps, 450 frames each). Capture, not a regression test: it asserts nothing
// about pixels. Frames go to $VIDEO_OUT/<standard|compact>/f0000.png and the
// parent assembles them with ffmpeg. Tap and drag markers are painted inside
// the captured boundary and fade out about a second after the finger lifts.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/state/clock_format.dart';
import 'package:openstrap_edge/state/derive_progress.dart';
import 'package:openstrap_edge/ui2/app_shell.dart';
import 'package:openstrap_edge/ui2/home_header.dart';

import 'support/bundled_fonts.dart';
import 'support/header_rows_fakes.dart';
import 'support/home_header_pilot_fakes.dart';
import 'support/tabs_consistency_fakes.dart';

const _w = 412.0, _h = 915.0, _dpr = 1.5;
const _fps = 15;
final _frames = int.parse(Platform.environment['VIDEO_FRAMES'] ?? '450');
final _shot = GlobalKey();

class _Mark {
  _Mark(this.at, [this.to], {this.hold = 3, this.fade = 12});
  final int hold, fade; // frames kept bright after the lift, then frames to fade out
  final Offset at;
  Offset? to;
  int? lifted; // frame the finger came up
}

class _Marks extends ChangeNotifier {
  final marks = <_Mark>[];
  int frame = 0;
  _Mark add(Offset at, [Offset? to, int hold = 3, int fade = 12]) {
    final m = _Mark(at, to, hold: hold, fade: fade);
    marks.add(m);
    notifyListeners();
    return m;
  }

  void touch() => notifyListeners();
}

class _MarkPainter extends CustomPainter {
  _MarkPainter(this.marks) : super(repaint: marks);
  final _Marks marks;

  @override
  void paint(Canvas canvas, Size size) {
    for (final m in marks.marks) {
      // Gone about a second after the tap [owner m416]: a tap holds 3 frames and
      // fades over 12; a long press (held 9 frames) fades over 6 straight away.
      final age = m.lifted == null ? 0 : marks.frame - m.lifted!;
      final a = 0.95 * (1 - ((age - m.hold) / m.fade).clamp(0.0, 1.0));
      if (a <= 0) continue;
      final color = const Color(0xFFFFD60A).withValues(alpha: a);
      final line = Paint()..color = color..style = PaintingStyle.stroke..strokeWidth = 3;
      final fill = Paint()..color = color;
      if (m.to != null) canvas.drawLine(m.at, m.to!, line..strokeWidth = 4);
      canvas.drawCircle(m.at, 17, line..strokeWidth = 3);
      canvas.drawCircle(m.at, 6, fill);
      if (m.to != null) {
        canvas.drawCircle(m.to!, 17, line);
        canvas.drawCircle(m.to!, 6, fill);
      }
    }
  }

  @override
  bool shouldRepaint(_MarkPainter old) => true;
}

/// Home on the pilot's fixed day. A pull reloads Home on the repository's own
/// "today", which would otherwise be the machine's real date.
class _DayRepo extends EmptyTabsRepo {
  @override
  Future<Map<String, dynamic>> getToday() async => const {'status': {'today_day': '2026-11-19'}};
  @override
  Future<List<String>> availableDays() async => const ['2026-11-19', '2026-11-17'];
}

class _VideoApp extends PilotHeaderApp {
  _VideoApp() : super(pres: pilotIdle(), battery: 50, startEdge: pilotStartEdge) {
    repo = _DayRepo();
  }
  int refreshes = 0;
  @override
  Future<void> refreshData() async => refreshes++;
}

Future<void> _grab(WidgetTester t, String dir, int n) async {
  final boundary = t.renderObject<RenderRepaintBoundary>(find.byKey(_shot));
  await t.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: _dpr);
    try {
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      await File('$dir/f${n.toString().padLeft(4, '0')}.png').writeAsBytes(data!.buffer.asUint8List());
    } finally {
      image.dispose();
    }
  });
}

DateTime _lerp(DateTime a, DateTime b, double f) =>
    a.add(Duration(milliseconds: (b.difference(a).inMilliseconds * f).round()));

void main() {
  setUpAll(loadFonts);
  setUp(h24);
  tearDown(ClockFormatController.debugReset);

  for (final compact in [false, true]) {
    final name = compact ? 'compact' : 'standard';
    testWidgets('video frames: $name header', timeout: const Timeout(Duration(minutes: 25)), (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(_w, _h);
      addTearDown(t.view.reset);
      final out = Platform.environment['VIDEO_OUT'] ?? '/tmp/p8v-frames';
      final dir = '$out/$name';
      await t.runAsync(() => Directory(dir).create(recursive: true));
      await pilotPrefs(compact: compact);
      final app = _VideoApp();
      addTearDown(app.dispose);
      final marks = _Marks();
      addTearDown(marks.dispose);

      await withClock(Clock.fixed(pilotNow), () async {
        await t.pumpWidget(pilotApp(app, RepaintBoundary(
          key: _shot,
          child: Stack(fit: StackFit.expand, children: [
            // A phone's status bar: the shell is laid out below it.
            Builder(builder: (c) => MediaQuery(
              data: MediaQuery.of(c).copyWith(
                padding: const EdgeInsets.only(top: 36),
                viewPadding: const EdgeInsets.only(top: 36),
              ),
              child: HomeHeaderOpening(child: AppShell(builder: (_, domain) => pilotTab(domain))),
            )),
            IgnorePointer(child: CustomPaint(painter: _MarkPainter(marks))),
          ]),
        )));

        // Beats, in frames at 15 fps.
        const pullStart = 108, pullEnd = 140, release = 149, calcStart = 180;
        const expandAt = 210, collapseAt = 285, doneAt = 360;
        final pill = find.byKey(const ValueKey('home-header-pill'));
        final bar = find.byKey(const ValueKey('day-nav-choose'));
        TestGesture? drag;
        _Mark? dragMark, pressMark;
        TestGesture? press;
        const dragFrom = Offset(206, 420);

        for (var f = 0; f < _frames; f++) {
          marks.frame = f;
          // Pull to sync: a real drag through PullToSync.
          if (f == pullStart) {
            drag = await t.startGesture(dragFrom);
            dragMark = marks.add(dragFrom, dragFrom);
          }
          if (drag != null && f > pullStart && f <= pullEnd) {
            double pos(int g) {
              final k = (g - pullStart) / (pullEnd - pullStart);
              return 210 * (1 - (1 - k) * (1 - k));
            }
            final step = pos(f) - pos(f - 1);
            await drag.moveBy(Offset(0, step));
            dragMark!.to = dragMark.to! + Offset(0, step);
            marks.touch();
          }
          if (f == release) {
            await drag!.up();
            dragMark!.lifted = f;
            marks.touch();
            drag = null;
          }
          // A few frames later: PullToSync reads the sync state after the release,
          // and a busy sync there opens the details sheet instead of refreshing.
          if (f == release + 6) {
            app.setPres(pilotSync('downloading', records: 40, newest: pilotNow, syncedThrough: pilotStartEdge));
          }
          // Download fills over ~2 s.
          if (f > release + 6 && f < calcStart && f % 3 == 0) {
            final k = (f - release) / (calcStart - release);
            app.setPres(pilotSync('downloading',
                records: 40 + (425 * k).round(),
                newest: pilotNow,
                syncedThrough: _lerp(pilotStartEdge, pilotNow, k)));
          }
          // The sync's own calculation, three days.
          if (f >= calcStart && f < doneAt && (f - calcStart) % 60 == 0) {
            final done = (f - calcStart) ~/ 60;
            app.derive.value = DeriveProgress(origin: PassOrigin.sync, dayIndex: done, dayTotal: 3);
            app.setPres(pilotSync('deriving', dayIndex: done, dayTotal: 3));
          }
          if (f == expandAt || f == collapseAt) {
            final target = compact ? bar : pill;
            final at = t.getCenter(target) + const Offset(-40, 0);
            pressMark = marks.add(at, null, compact ? 0 : 3, compact ? 6 : 12);
            if (compact) {
              press = await t.startGesture(at);
            } else {
              await t.tapAt(at);
              pressMark.lifted = f;
              marks.touch();
            }
          }
          if (press != null && (f == expandAt + 9 || f == collapseAt + 9)) {
            await press.up();
            press = null;
            pressMark!.lifted = f;
            marks.touch();
          }
          if (f == doneAt) {
            app.derive.value = null;
            app.setPres(pilotIdle(lastSync: pilotNow));
          }
          await t.pump(const Duration(microseconds: 1000000 ~/ _fps));
          marks.touch();
          await t.pump();
          await _grab(t, dir, f);
        }
        await t.pumpWidget(const SizedBox());
      });
    });
  }
}
