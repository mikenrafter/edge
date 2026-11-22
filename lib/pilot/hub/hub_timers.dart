// Owner: HubTimers owns every running timer, the stopwatch and the interval
// run (pilot-9). In memory on purpose: a timer survives leaving the tab and
// the screen, not the app being killed. Time is read from a clock, never
// counted in ticks, so a slow frame or a backgrounded app cannot drift it.
import 'dart:async';
import 'package:flutter/foundation.dart';

/// The clock and the finish listener are interfaces, not function fields: the
/// heavy-calc guard counts calls through a `Function` as unresolved work.
abstract interface class HubClock { DateTime now(); }

class SystemHubClock implements HubClock {
  const SystemHubClock();
  @override DateTime now() => DateTime.now();
}

abstract interface class HubFinishListener { void finished(String name); }

class HubTimer {
  HubTimer(this.id, this.name, this.totalMs, this._endsAt);
  final int id;
  final String name;
  int totalMs;
  DateTime? _endsAt;
  int? _pausedLeftMs;
  bool done = false;
  bool get paused => _pausedLeftMs != null;
  int leftMs(DateTime now) {
    final left = _pausedLeftMs ?? _endsAt!.difference(now).inMilliseconds;
    return left < 0 ? 0 : left;
  }
}

class HubLap { const HubLap(this.splitMs, this.atMs); final int splitMs, atMs; }

class HubIntervals {
  HubIntervals(this.name, this.work, this.rest, this.rounds);
  String name;
  int work, rest, rounds;
  int get totalSec => (work + rest) * rounds;
}

class HubIntervalPhase {
  const HubIntervalPhase(this.round, this.working, this.leftSec, this.fraction);
  final int round;
  final bool working;
  final int leftSec;
  final double fraction;
}

/// The phase at [elapsedMs] into an interval run: work then rest, [rounds]
/// times; null once the run is over.
HubIntervalPhase? hubIntervalPhase(HubIntervals v, int elapsedMs) {
  final per = (v.work + v.rest) * 1000;
  if (per <= 0 || elapsedMs >= per * v.rounds) return null;
  final round = elapsedMs ~/ per + 1, inRound = elapsedMs % per, working = inRound < v.work * 1000;
  final len = (working ? v.work : v.rest) * 1000, into = working ? inRound : inRound - v.work * 1000;
  return HubIntervalPhase(round, working, ((len - into) / 1000).ceil(), into / len);
}

class HubTimers extends ChangeNotifier {
  HubTimers({HubClock? clock, this.autoTick = true}) : _clock = clock ?? const SystemHubClock();

  /// The one engine the app uses, so running timers outlive the screen.
  static final shared = HubTimers();

  final HubClock _clock;
  final bool autoTick;

  /// Called once when a timer or interval run finishes: the band buzz.
  HubFinishListener? onFinished;

  final timers = <HubTimer>[];
  var _nextId = 1;
  Timer? _ticker;
  DateTime now() => _clock.now();

  // presets (Timer tab) and saved interval sets (Intervals tab)
  final presets = <({String? name, int sec})>[(name: null, sec: 60), (name: null, sec: 180), (name: null, sec: 300), (name: null, sec: 600), (name: 'Tea', sec: 240)];
  final saved = <HubIntervals>[HubIntervals('Tabata', 20, 10, 8)];

  HubTimer start(int sec, {String? name}) {
    final t = HubTimer(_nextId++, name ?? 'Timer', sec * 1000, _clock.now().add(Duration(seconds: sec)));
    timers.insert(0, t);
    _arm();
    notifyListeners();
    return t;
  }

  void addMinute(HubTimer t) {
    if (t.done) return;
    t.totalMs += 60000;
    if (t.paused) { t._pausedLeftMs = t._pausedLeftMs! + 60000; } else { t._endsAt = t._endsAt!.add(const Duration(minutes: 1)); }
    notifyListeners();
  }

  void pauseResume(HubTimer t) {
    if (t.done) return;
    if (t.paused) { t._endsAt = _clock.now().add(Duration(milliseconds: t._pausedLeftMs!)); t._pausedLeftMs = null; _arm(); }
    else { t._pausedLeftMs = t.leftMs(_clock.now()); }
    notifyListeners();
  }

  void cancel(HubTimer t) { timers.remove(t); notifyListeners(); }

  // ---- stopwatch ----
  int _swBaseMs = 0;
  DateTime? _swStart;
  final laps = <HubLap>[];
  bool get swRunning => _swStart != null;
  int swElapsedMs() => _swBaseMs + (_swStart == null ? 0 : _clock.now().difference(_swStart!).inMilliseconds);
  void swToggle() {
    if (_swStart == null) { _swStart = _clock.now(); } else { _swBaseMs = swElapsedMs(); _swStart = null; }
    notifyListeners();
  }
  void swLap() {
    if (_swStart == null) return;
    final at = swElapsedMs();
    laps.insert(0, HubLap(at - (laps.isEmpty ? 0 : laps.first.atMs), at));
    notifyListeners();
  }
  void swReset() { _swBaseMs = 0; _swStart = null; laps.clear(); notifyListeners(); }

  // ---- interval run ----
  HubIntervals? running;
  DateTime? _runStart;
  int? _runPausedMs;
  bool get runPaused => _runPausedMs != null;
  int runElapsedMs() => _runPausedMs ?? (_runStart == null ? 0 : _clock.now().difference(_runStart!).inMilliseconds);
  void startIntervals(HubIntervals v) { running = v; _runStart = _clock.now(); _runPausedMs = null; _arm(); notifyListeners(); }
  void pauseResumeIntervals() {
    if (running == null) return;
    if (_runPausedMs != null) { _runStart = _clock.now().subtract(Duration(milliseconds: _runPausedMs!)); _runPausedMs = null; _arm(); }
    else { _runPausedMs = runElapsedMs(); }
    notifyListeners();
  }
  void stopIntervals() { running = null; _runStart = null; _runPausedMs = null; notifyListeners(); }

  /// Finishes whatever has run out. Called by the ticker; tests call it with a
  /// moved clock.
  void tick() {
    final at = _clock.now();
    for (final t in timers) {
      if (!t.done && !t.paused && t.leftMs(at) == 0) { t.done = true; onFinished?.finished(t.name); }
    }
    final r = running;
    if (r != null && _runPausedMs == null && hubIntervalPhase(r, runElapsedMs()) == null) { running = null; _runStart = null; onFinished?.finished(r.name); }
    if (!_busy) { _ticker?.cancel(); _ticker = null; }
    notifyListeners();
  }

  bool get _busy => timers.any((t) => !t.done && !t.paused) || (running != null && _runPausedMs == null);
  void _arm() {
    if (!autoTick || _ticker != null) return;
    _ticker = Timer.periodic(const Duration(milliseconds: 250), (_) => tick());
  }

  @override void dispose() { _ticker?.cancel(); super.dispose(); }
}

String hubClock(int sec) {
  sec = sec < 0 ? 0 : sec;
  final h = sec ~/ 3600, m = sec % 3600 ~/ 60, s = sec % 60;
  return '${h > 0 ? '$h:${m.toString().padLeft(2, '0')}' : '$m'}:${s.toString().padLeft(2, '0')}';
}

String hubClockTenths(int ms) => '${hubClock(ms ~/ 1000)}.${ms % 1000 ~/ 100}';

/// The h/m/s keypad: digits shift in from the right, up to six.
int hubEntrySeconds(String entry) {
  final d = entry.padLeft(6, '0');
  return int.parse(d.substring(0, 2)) * 3600 + int.parse(d.substring(2, 4)) * 60 + int.parse(d.substring(4, 6));
}

String hubEntryKey(String entry, String key) {
  if (key == '⌫') return entry.isEmpty ? entry : entry.substring(0, entry.length - 1);
  var next = entry + key;
  if (next.length > 6) next = next.substring(0, 6);
  return next.replaceFirst(RegExp(r'^0+'), '');
}
