// Owner: _TimersTabState owns view state only (sub-tab, keypad entry, edit
// modes); every running thing lives in HubTimers. Layout from mock-up v8
// .timer / .ringw / .entry / .keys / .pres / .swt / .ived.
import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import '../../ui2/scroll_quiet.dart' show QuietTap;
import '../../ui2/theme.dart';
import 'hub_policy.dart' show kHubHr, kHubMed;
import 'hub_timers.dart';
import 'hub_widgets.dart';

class HubTimersTab extends StatefulWidget {
  const HubTimersTab({super.key, required this.timers, this.mode = 0, this.onMode, this.onBreathing, this.openIntervalEdit = -1});
  final HubTimers timers;
  final int mode; // 0 timer, 1 stopwatch, 2 intervals
  final ValueChanged<int>? onMode;
  final VoidCallback? onBreathing;
  final int openIntervalEdit;
  @override State<HubTimersTab> createState() => _TimersTabState();
}

class _TimersTabState extends State<HubTimersTab> {
  late int mode = widget.mode;
  String entry = '';
  bool editPresets = false;
  late int openEdit = widget.openIntervalEdit;
  HubTimers get t => widget.timers;

  @override void didUpdateWidget(HubTimersTab old) {
    super.didUpdateWidget(old);
    if (old.mode != widget.mode) mode = widget.mode;
    if (old.openIntervalEdit != widget.openIntervalEdit) openEdit = widget.openIntervalEdit;
  }

  Widget _btn(String label, VoidCallback? onTap, {bool primary = false, Key? key}) => Expanded(child: Opacity(opacity: onTap == null ? .4 : 1,
    child: QuietTap(key: key, onTap: onTap, behavior: HitTestBehavior.opaque, child: Container(constraints: const BoxConstraints(minHeight: 46), alignment: Alignment.center,
      decoration: BoxDecoration(color: primary ? kHubIndigo : const Color(0xFF232C3D), borderRadius: BorderRadius.circular(12)),
      child: Text(label, style: F.body.copyWith(color: primary ? Colors.white : P.of(context).ink))))));

  Widget _acts(List<Widget> kids) => Padding(padding: const EdgeInsets.only(top: 10), child: Row(children: [for (var i = 0; i < kids.length; i++) ...[if (i > 0) const SizedBox(width: 8), kids[i]]]));

  @override Widget build(BuildContext context) => ListenableBuilder(listenable: t, builder: (context, _) {
    final p = P.of(context);
    return ListView(padding: const EdgeInsets.fromLTRB(12, 0, 12, 16), children: [
      Padding(padding: const EdgeInsets.only(top: 4, bottom: 8), child: HubTabs(items: const ['Timer', 'Stopwatch', 'Intervals'], index: mode, onTap: (i) { setState(() => mode = i); widget.onMode?.call(i); },
        itemKeys: const [ValueKey('hub-timers-mode:timer'), ValueKey('hub-timers-mode:stopwatch'), ValueKey('hub-timers-mode:intervals')])),
      if (mode == 0) ..._timer(p) else if (mode == 1) ..._stopwatch(p) else ..._intervals(p),
      Padding(padding: const EdgeInsets.fromLTRB(2, 8, 2, 70), child: Text('Quiet time never holds a timer: you started it.', style: F.cap.copyWith(color: kHubSub, fontSize: 12))),
    ]);
  });

  // ---- Timer ----
  List<Widget> _timer(P p) {
    final now = t.now();
    final d = entry.padLeft(6, '0');
    Widget unit(String digits, String u, bool on) => Text.rich(TextSpan(text: digits, children: [TextSpan(text: u, style: const TextStyle(fontSize: 16))]),
      style: kHubTabular.copyWith(fontSize: 42, fontWeight: FontWeight.w300, color: on ? p.ink : const Color(0xFF5C667A)));
    return [
      for (final r in t.timers) Container(key: ValueKey('hub-timer:${r.id}'), margin: const EdgeInsets.only(bottom: 8), padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(color: p.card, borderRadius: BorderRadius.circular(16)),
        child: Column(children: [
          Row(children: [Expanded(child: Text(r.name, style: F.body.copyWith(color: p.ink, fontWeight: FontWeight.w700))), Text(hubClock(r.totalMs ~/ 1000), style: F.cap.copyWith(color: kHubSub, fontSize: 12))]),
          Padding(padding: const EdgeInsets.symmetric(vertical: 2), child: SizedBox(width: 120, height: 120, child: Stack(alignment: Alignment.center, children: [
            CustomPaint(size: const Size(120, 120), painter: _RingPainter(r.totalMs == 0 ? 1 : 1 - r.leftMs(now) / r.totalMs, r.leftMs(now) > 0)),
            Text(hubClock((r.leftMs(now) / 1000).ceil()), key: ValueKey('hub-timer-left:${r.id}'), style: kHubTabular.copyWith(fontSize: 26, fontWeight: FontWeight.w300, color: p.ink))]))),
          _acts([
            _btn('+1:00', r.done ? null : () => t.addMinute(r), key: ValueKey('hub-timer-add:${r.id}')),
            _btn(r.paused ? 'Resume' : 'Pause', r.done ? null : () => t.pauseResume(r), key: ValueKey('hub-timer-pause:${r.id}')),
            _btn(r.leftMs(now) > 0 ? 'Cancel' : 'Done', () => t.cancel(r), primary: true, key: ValueKey('hub-timer-cancel:${r.id}')),
          ]),
        ])),
      Padding(padding: const EdgeInsets.only(top: 10, bottom: 6), child: Row(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.baseline, textBaseline: TextBaseline.alphabetic, children: [
        unit(d.substring(0, 2), 'h', entry.length > 4), const SizedBox(width: 10), unit(d.substring(2, 4), 'm', entry.length > 2), const SizedBox(width: 10), unit(d.substring(4, 6), 's', entry.isNotEmpty)])),
      GridView.count(shrinkWrap: true, physics: const NeverScrollableScrollPhysics(), crossAxisCount: 3, mainAxisSpacing: 8, crossAxisSpacing: 8, childAspectRatio: 2.6,
        children: [for (final k in ['1', '2', '3', '4', '5', '6', '7', '8', '9', '00', '0', '⌫']) QuietTap(key: ValueKey('hub-key:$k'), onTap: () => setState(() => entry = hubEntryKey(entry, k)), behavior: HitTestBehavior.opaque,
          child: Container(alignment: Alignment.center, decoration: BoxDecoration(color: p.card, borderRadius: BorderRadius.circular(14)),
            child: k == '⌫' ? Icon(LucideIcons.delete, size: 22, color: p.ink) : Text(k, style: F.body.copyWith(fontSize: 20, color: p.ink))))]),
      _acts([_btn('Start', entry.isEmpty || hubEntrySeconds(entry) == 0 ? null : () { t.start(hubEntrySeconds(entry)); setState(() => entry = ''); }, primary: true, key: const ValueKey('hub-timer-start'))]),
      Padding(padding: const EdgeInsets.fromLTRB(2, 14, 2, 6), child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
        Text('PRESETS', style: F.cap.copyWith(color: kHubSec, fontSize: 11, letterSpacing: .44)),
        HubChip(editPresets ? 'Done' : 'Edit', key: const ValueKey('hub-presets-edit'), onTap: () => setState(() => editPresets = !editPresets), bg: Colors.transparent, fg: kHubAccent)])),
      Wrap(spacing: 6, runSpacing: 6, children: [
        for (var i = 0; i < t.presets.length; i++) HubChip('${t.presets[i].name == null ? '' : '${t.presets[i].name} · '}${hubClock(t.presets[i].sec)}${editPresets ? '  ✕' : ''}', key: ValueKey('hub-preset:$i'),
          onTap: () { if (editPresets) { setState(() => t.presets.removeAt(i)); } else { t.start(t.presets[i].sec, name: t.presets[i].name); } }),
        if (editPresets && entry.isNotEmpty) HubChip('+ Save ${hubClock(hubEntrySeconds(entry))}', key: const ValueKey('hub-preset-save'), onTap: () { setState(() { t.presets.add((name: null, sec: hubEntrySeconds(entry))); entry = ''; }); }),
      ]),
    ];
  }

  // ---- Stopwatch ----
  List<Widget> _stopwatch(P p) => [
    _StopwatchFace(timers: t),
    _acts([
      _btn(t.swRunning ? 'Lap' : 'Reset', t.swRunning ? t.swLap : (t.swElapsedMs() > 0 ? t.swReset : null), key: const ValueKey('hub-sw-lap')),
      _btn(t.swRunning ? 'Pause' : (t.swElapsedMs() > 0 ? 'Resume' : 'Start'), t.swToggle, primary: true, key: const ValueKey('hub-sw-go')),
    ]),
    Container(margin: const EdgeInsets.only(top: 10), padding: const EdgeInsets.symmetric(horizontal: 10), decoration: BoxDecoration(color: p.card, borderRadius: BorderRadius.circular(16)),
      child: t.laps.isEmpty ? Padding(padding: const EdgeInsets.symmetric(vertical: 12), child: Text('Laps show here.', style: F.cap.copyWith(color: kHubSub, fontSize: 12)))
        : Column(children: [for (var i = 0; i < t.laps.length; i++) SizedBox(height: 40, child: Row(children: [
            SizedBox(width: 56, child: Text('Lap ${t.laps.length - i}', style: F.cap.copyWith(color: kHubSub, fontSize: 12))),
            Expanded(child: Text(hubClockTenths(t.laps[i].splitMs), style: kHubTabular.copyWith(color: p.ink))),
            Text(hubClockTenths(t.laps[i].atMs), style: kHubTabular.copyWith(color: kHubSub, fontSize: 12))]))])),
  ];

  // ---- Intervals ----
  List<Widget> _intervals(P p) {
    final run = t.running;
    final ph = run == null ? null : hubIntervalPhase(run, t.runElapsedMs());
    return [
      if (run != null && ph != null) Container(key: const ValueKey('hub-interval-run'), margin: const EdgeInsets.only(bottom: 8), padding: const EdgeInsets.all(12), decoration: BoxDecoration(color: p.card, borderRadius: BorderRadius.circular(16)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [Expanded(child: Text(run.name, style: F.body.copyWith(color: p.ink, fontWeight: FontWeight.w700))), Text('round ${ph.round} of ${run.rounds} · ${ph.working ? 'work' : 'rest'}', style: F.cap.copyWith(color: kHubSub, fontSize: 12))]),
          Text(hubClock(ph.leftSec), style: kHubTabular.copyWith(fontSize: 40, fontWeight: FontWeight.w300, color: p.ink)),
          ClipRRect(borderRadius: BorderRadius.circular(4), child: LinearProgressIndicator(value: ph.fraction, minHeight: 8, backgroundColor: const Color(0xFF121824), color: ph.working ? kHubHr : kHubIndigo)),
          _acts([_btn(t.runPaused ? 'Resume' : 'Pause', t.pauseResumeIntervals, key: const ValueKey('hub-interval-pause')), _btn('Stop', t.stopIntervals, primary: true, key: const ValueKey('hub-interval-stop'))]),
        ])),
      Padding(padding: const EdgeInsets.fromLTRB(2, 14, 2, 6), child: Text('SAVED', style: F.cap.copyWith(color: kHubSec, fontSize: 11, letterSpacing: .44))),
      for (var i = 0; i < t.saved.length; i++) _intervalCard(p, i),
      HubLink(icon: LucideIcons.wind, color: kHubMed, title: 'Breathing', sub: 'guided sessions live in Breathing', onTap: widget.onBreathing ?? () {}),
    ];
  }

  Widget _intervalCard(P p, int i) {
    final v = t.saved[i];
    Widget step(String label, String key, int value, String unit, int by, void Function(int) set) => SizedBox(height: 44, child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
      Text(label, style: F.cap.copyWith(color: kHubSub, fontSize: 12)),
      Row(children: [
        _stepBtn('−', ValueKey('hub-iv-$key-minus:$i'), () => setState(() => set(value - by))),
        SizedBox(width: 62, child: Text('$value${unit.isEmpty ? '' : ' $unit'}', textAlign: TextAlign.center, style: F.body.copyWith(color: p.ink, fontWeight: FontWeight.w500))),
        _stepBtn('+', ValueKey('hub-iv-$key-plus:$i'), () => setState(() => set(value + by)))])]));
    return Container(key: ValueKey('hub-interval:$i'), margin: const EdgeInsets.only(bottom: 8), padding: const EdgeInsets.fromLTRB(10, 8, 8, 8), decoration: BoxDecoration(color: p.card, borderRadius: BorderRadius.circular(16)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [const Icon(LucideIcons.repeat2, size: 18, color: kHubHr), const SizedBox(width: 10),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(v.name, style: F.body.copyWith(color: p.ink)),
            Text('${v.work} s on / ${v.rest} s off × ${v.rounds} · ${hubClock(v.totalSec)}', style: F.cap.copyWith(color: kHubSub, fontSize: 12))])),
          Semantics(button: true, label: 'Start ${v.name}', excludeSemantics: true, onTap: () => t.startIntervals(v), child: QuietTap(key: ValueKey('hub-interval-go:$i'), onTap: () => t.startIntervals(v), behavior: HitTestBehavior.opaque,
            child: SizedBox(width: 76, height: 40, child: Center(child: Container(width: 76, height: 40, alignment: Alignment.center, decoration: BoxDecoration(color: kHubCtl, borderRadius: BorderRadius.circular(11), border: Border.all(color: kHubCtlLine)),
              child: const Icon(LucideIcons.play, size: 17, color: kHubOn))))))]),
        if (openEdit == i) Padding(padding: const EdgeInsets.only(left: 28), child: Column(children: [
          step('Work', 'work', v.work, 's', 5, (n) => v.work = math.max(5, n)),
          step('Rest', 'rest', v.rest, 's', 5, (n) => v.rest = math.max(5, n)),
          step('Rounds', 'rounds', v.rounds, '', 1, (n) => v.rounds = math.max(1, n)),
          Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
            HubChip('Delete', key: ValueKey('hub-iv-delete:$i'), onTap: () => setState(() { t.saved.removeAt(i); openEdit = -1; }), bg: Colors.transparent, fg: kHubHr),
            HubChip('Done', key: const ValueKey('hub-iv-done'), onTap: () => setState(() => openEdit = -1), bg: Colors.transparent, fg: kHubAccent)]),
        ])) else Padding(padding: const EdgeInsets.only(left: 28), child: HubChip('Edit', key: ValueKey('hub-iv-edit:$i'), onTap: () => setState(() => openEdit = i), bg: Colors.transparent, fg: kHubAccent)),
      ]));
  }

  Widget _stepBtn(String label, Key key, VoidCallback onTap) => QuietTap(key: key, onTap: onTap, behavior: HitTestBehavior.opaque,
    child: Container(width: 40, height: 36, alignment: Alignment.center, decoration: BoxDecoration(color: const Color(0xFF232C3D), borderRadius: BorderRadius.circular(9)), child: Text(label, style: const TextStyle(color: Color(0xFFE8ECF3), fontSize: 16))));
}

/// The stopwatch digits redraw on their own 100 ms clock, so the rest of the
/// tab is not rebuilt ten times a second.
class _StopwatchFace extends StatefulWidget {
  const _StopwatchFace({required this.timers});
  final HubTimers timers;
  @override State<_StopwatchFace> createState() => _StopwatchFaceState();
}

class _StopwatchFaceState extends State<_StopwatchFace> {
  Timer? _clock;
  @override void initState() { super.initState(); _clock = Timer.periodic(const Duration(milliseconds: 100), (_) { if (widget.timers.swRunning && mounted) setState(() {}); }); }
  @override void dispose() { _clock?.cancel(); super.dispose(); }
  @override Widget build(BuildContext context) { return Padding(padding: const EdgeInsets.only(top: 24, bottom: 10),
    child: Text(hubClockTenths(widget.timers.swElapsedMs()), key: const ValueKey('hub-sw-time'), textAlign: TextAlign.center, style: kHubTabular.copyWith(fontSize: 52, fontWeight: FontWeight.w300, color: P.of(context).ink))); }
}

class _RingPainter extends CustomPainter {
  _RingPainter(this.progress, this.active);
  final double progress;
  final bool active;
  @override void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero), r = 52.0;
    canvas.drawCircle(c, r, Paint()..style = PaintingStyle.stroke..strokeWidth = 8..color = const Color(0xFF232C3D));
    canvas.drawArc(Rect.fromCircle(center: c, radius: r), -math.pi / 2, 2 * math.pi * (1 - progress.clamp(0, 1)), false,
      Paint()..style = PaintingStyle.stroke..strokeWidth = 8..strokeCap = StrokeCap.round..color = active ? kHubIndigo : kHubHr);
  }
  @override bool shouldRepaint(_RingPainter o) => o.progress != progress || o.active != active;
}
