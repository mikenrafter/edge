// Owner: the sheet's State owns only view state (tab, pattern pick, pending
// choice). Every stored value is read from and written through HubController.
// Mock-up v8 .sheet: constant height, Where/How tabs, item settings pinned at
// the bottom, no Done button; drag down or tap outside closes it.
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import '../../haptics/builtin_patterns.dart' show alertSystemKey;
import '../../haptics/haptic_slots.dart' show slotPatternLabel;
import '../../haptics/pattern_store.dart' show SavedHapticPattern;
import '../../notify/alert_policy.dart' show AlertDestination;
import '../../notify/alert_rule.dart';
import '../../notify/buzz_sequence.dart';
import '../../notify/notification_prefs.dart';
import '../../ui2/scroll_quiet.dart' show QuietTap;
import '../../ui2/theme.dart';
import 'hub_controller.dart';
import 'hub_policy.dart';
import 'hub_widgets.dart';

/// Opens the sheet for [item]. [onPlay] previews a rhythm on the band;
/// [onOpenHaptics] and [onOpenQuiet] are the existing screens.
Future<void> showHubSheet(BuildContext context, {required HubController ctl, required HubItem item,
    Future<bool> Function(BuzzSequence)? onPlay, VoidCallback? onOpenHaptics, VoidCallback? onOpenQuiet,
    int initialTab = 0, String? previewPattern}) => showModalBottomSheet<void>(
  context: context, isScrollControlled: true, useSafeArea: true, backgroundColor: Colors.transparent,
  builder: (c) => HubSheet(ctl: ctl, item: item, onPlay: onPlay, onOpenHaptics: onOpenHaptics, onOpenQuiet: onOpenQuiet,
      initialTab: initialTab, previewPattern: previewPattern));

class HubSheet extends StatefulWidget {
  const HubSheet({super.key, required this.ctl, required this.item, this.onPlay, this.onOpenHaptics, this.onOpenQuiet,
      this.initialTab = 0, this.previewPattern});
  final HubController ctl;
  final HubItem item;
  final Future<bool> Function(BuzzSequence)? onPlay;
  final VoidCallback? onOpenHaptics, onOpenQuiet;
  final int initialTab;
  /// Opens straight on the pattern list with this pattern selected (screenshots).
  final String? previewPattern;
  @override State<HubSheet> createState() => _HubSheetState();
}

class _HubSheetState extends State<HubSheet> {
  late int tab = widget.initialTab;
  late bool picking = widget.previewPattern != null;
  String? pending; // 'default' or a pattern id; saved only on "Use <name>"
  String? toast;
  double? _drag;
  HubController get ctl => widget.ctl;
  HubItem get item => widget.item;
  @override void initState() { super.initState(); pending = widget.previewPattern ?? 'default'; }

  AlertRule? get rule => item.isRule ? ctl.rule(item.id) : null;
  HubRoute get route => ctl.routeOf(item);
  int get batteryPct => ctl.prefs.batteryAlertPct;

  String _currentPatternName() {
    if (!item.isRule) return 'Default';
    return slotPatternLabel(alertSystemKey(item.id), patterns: ctl.patterns, alerts: ctl.prefs, channels: const {}, cueAssignments: const {});
  }
  BuzzSequence? _currentSequence() {
    final r = rule;
    if (r == null || AlertCapabilityRegistry.destinationSupportReason(r, 'band') != null) return null;
    return ctl.prefs.buzzSequenceFor(item.id);
  }
  BuzzSequence? get _defaultSequence {
    final key = alertSystemKey(item.id);
    for (final p in ctl.patterns) { if (p.systemKey == key) return p.sequence; }
    return null;
  }

  @override Widget build(BuildContext context) {
    final h = MediaQuery.sizeOf(context).height;
    return ListenableBuilder(listenable: ctl, builder: (context, _) => Align(alignment: Alignment.bottomCenter,
      child: Container(key: const ValueKey('hub-sheet'), height: (h * .69).clamp(380, 600).toDouble(), width: double.infinity, padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
        decoration: const BoxDecoration(color: Color(0xFF1A2131), border: Border(top: BorderSide(color: Color(0xFF3A4560))),
          borderRadius: BorderRadius.vertical(top: Radius.circular(18))),
        child: Material(type: MaterialType.transparency, child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Center(child: Container(width: 40, height: 4, margin: const EdgeInsets.only(bottom: 8), decoration: BoxDecoration(color: kHubDim, borderRadius: BorderRadius.circular(2)))),
          Padding(padding: const EdgeInsets.fromLTRB(2, 0, 2, 8), child: Row(children: [Icon(item.icon, size: 18, color: item.color), const SizedBox(width: 8),
            Expanded(child: Text(item.name, style: F.body.copyWith(color: P.of(context).ink, fontSize: 15, fontWeight: FontWeight.w600)))])),
          if (!picking) HubTabs(items: const ['Where', 'How'], index: tab, onTap: (i) => setState(() => tab = i), itemKeys: const [ValueKey('hub-sheet-tab:where'), ValueKey('hub-sheet-tab:how')]),
          const SizedBox(height: 8),
          Expanded(child: picking ? _patternList(context) : SingleChildScrollView(key: const ValueKey('hub-sheet-scroll'), child: tab == 0 ? _where(context) : _how(context))),
          if (picking) _pickFooter(context) else _itemSettings(context),
        ])))));
  }

  Widget _where(BuildContext context) => Column(children: [for (final (r, name, desc) in hubRoutes) _pick(context, r, name, desc)]);

  Widget _pick(BuildContext context, HubRoute r, String name, String desc) {
    final reason = hubBlockReason(item, r, rule: rule, batteryPct: batteryPct), sel = route == r, p = P.of(context);
    return Semantics(button: true, enabled: reason == null, selected: sel, label: '$name${reason == null ? '' : '. $reason'}', excludeSemantics: true,
      onTap: reason == null ? () => ctl.setRoute(item, r) : null,
      child: QuietTap(key: ValueKey('hub-route:${r.name}'), onTap: reason == null ? () => ctl.setRoute(item, r) : null, behavior: HitTestBehavior.opaque,
        child: Container(constraints: const BoxConstraints(minHeight: 52), margin: const EdgeInsets.symmetric(vertical: 1), padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          decoration: BoxDecoration(color: sel ? const Color(0xFF232C3D) : null, borderRadius: BorderRadius.circular(10)),
          child: Row(children: [
            Opacity(opacity: reason == null ? 1 : .4, child: HubRouteButton(route: r, small: true)), const SizedBox(width: 10),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Opacity(opacity: reason == null ? 1 : .4, child: Text(name, style: F.body.copyWith(color: p.ink))),
              // The sub line keeps its height (min 16) so a reason never moves rows.
              SizedBox(height: 16, child: Text(reason ?? desc, maxLines: 1, overflow: TextOverflow.ellipsis, style: F.cap.copyWith(color: reason != null ? kHubWhy : kHubSub, fontSize: 12))),
            ])),
            SizedBox(width: 18, child: Text(sel ? '✓' : '', textAlign: TextAlign.center, style: const TextStyle(color: kHubAccent))),
          ]))));
  }

  Widget _how(BuildContext context) {
    final r = route, noBand = !hubHasBand(r), seq = _currentSequence(), ext = item.ext;
    final fallback = ctl.prefs.fallbackDestination == AlertDestination.phone ? 'Phone' : 'Band';
    String? patternWhy;
    if (!item.isRule) {
      patternWhy = 'Pick the rhythm under App notifications on the band';
    } else if (seq == null) {
      patternWhy = "This alert can't buzz the band yet";
    }
    return Column(children: [
      HubSettingRow(first: true, icon: LucideIcons.watch, title: 'Band buzz', disabled: noBand || seq == null, why: patternWhy,
        trailing: HubChip(_currentPatternName(), key: const ValueKey('hub-pattern-open'), leading: HubRhythm(seq ?? _defaultSequence),
          onTap: noBand || seq == null ? null : () => setState(() { picking = true; pending = _pendingStart(); }))),
      HubSettingRow(icon: LucideIcons.bell, title: 'Phone', disabled: true,
        why: ext != null ? "$ext, so we don't" : "Today: a notification. Your phone's own settings decide its sound; a style choice comes in a later pilot",
        trailing: const HubSeg<String>(options: [('notify', 'Notify'), ('vibrate', 'Vibrate'), ('sound', 'Sound')], value: 'notify',
          icons: {'notify': LucideIcons.bell, 'vibrate': LucideIcons.vibrate, 'sound': LucideIcons.volume2})),
      HubSettingRow(icon: LucideIcons.moon, title: 'Quiet time', disabled: true,
        why: item.isRule ? '${hubQuietText(hubQuietOf(rule!))} today; a choice per alert comes in a later pilot' : hubChannelQuietText(item.channel!),
        trailing: HubSeg<HubQuiet>(options: const [(HubQuiet.skip, 'Skip'), (HubQuiet.wait, 'Wait'), (HubQuiet.ring, 'Ring')],
          value: item.isRule ? hubQuietOf(rule!) : (item.channel == 'alarms' ? HubQuiet.ring : HubQuiet.wait))),
      HubSettingRow(icon: LucideIcons.bluetoothOff, title: 'Band away', disabled: noBand,
        why: 'Every alert: if the band is away, send to $fallback.',
        trailing: HubChip('Notification settings ›', onTap: widget.onOpenQuiet, bg: Colors.transparent, fg: kHubAccent)),
      if (widget.onOpenHaptics != null) Align(alignment: Alignment.centerLeft, child: HubChip('All patterns in Haptics ›', key: const ValueKey('hub-open-haptics'), onTap: widget.onOpenHaptics, bg: Colors.transparent, fg: kHubAccent)),
    ]);
  }

  String _pendingStart() {
    final id = rule == null ? null : ctl.prefs.alertRule(item.id).buzzSequence?.patternId;
    return id ?? 'default';
  }

  // ---- pattern list: Default, Your patterns, Built in; saved only on Use ----
  List<(String, String, BuzzSequence?)> get _choices => [
    ('default', 'Default', _defaultSequence),
    for (final s in ctl.patterns) if (!s.system) (s.id, s.name, s.sequence),
    for (final s in ctl.patterns) if (s.system && s.systemKey != alertSystemKey(item.id)) (s.id, s.name, s.sequence),
  ];

  Widget _patternList(BuildContext context) {
    final p = P.of(context), current = _pendingStart();
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
        HubChip('‹ How', key: const ValueKey('hub-pattern-back'), onTap: () => setState(() => picking = false), bg: Colors.transparent, fg: kHubAccent),
        if (widget.onOpenHaptics != null) HubChip('All patterns in Haptics ›', onTap: widget.onOpenHaptics, bg: Colors.transparent, fg: kHubAccent)]),
      Expanded(child: ListView(children: [for (final (id, name, seq) in _choices) QuietTap(key: ValueKey('hub-pattern:$id'), onTap: () => setState(() => pending = id), behavior: HitTestBehavior.opaque,
        child: Container(constraints: const BoxConstraints(minHeight: 54), padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          decoration: BoxDecoration(color: pending == id ? const Color(0xFF232C3D) : null, borderRadius: BorderRadius.circular(10)),
          child: Row(children: [SizedBox(width: 16, child: Text(pending == id ? '●' : '○', style: const TextStyle(color: kHubAccent))), const SizedBox(width: 10),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text.rich(TextSpan(text: name, children: [if (id == current) TextSpan(text: ' · current', style: F.cap.copyWith(color: kHubSub))]), style: F.body.copyWith(color: p.ink)),
              const SizedBox(height: 4), HubRhythm(seq)])),
            HubChip('▸ Preview', key: ValueKey('hub-preview:$id'), bg: kHubCtl, fg: kHubAccent, onTap: seq == null || widget.onPlay == null ? null : () async {
              setState(() { pending = id; toast = 'Band plays $name (preview, not saved)'; });
              await widget.onPlay!(seq);
            })])))])),
      if (toast != null) Padding(padding: const EdgeInsets.only(top: 4), child: Text(toast!, style: F.cap.copyWith(color: kHubSub))),
    ]);
  }

  Widget _pickFooter(BuildContext context) {
    final choice = _choices.where((c) => c.$1 == pending).firstOrNull, same = pending == _pendingStart();
    return Container(margin: const EdgeInsets.only(top: 6), padding: const EdgeInsets.only(top: 8), decoration: const BoxDecoration(border: Border(top: BorderSide(color: Color(0xFF2A3344)))),
      child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
        HubChip('Cancel', key: const ValueKey('hub-pattern-cancel'), onTap: () => setState(() => picking = false), bg: Colors.transparent, fg: kHubAccent),
        Opacity(opacity: same ? .4 : 1, child: QuietTap(key: const ValueKey('hub-pattern-use'), behavior: HitTestBehavior.opaque,
          onTap: same || choice == null ? null : () async {
            await ctl.setPattern(item.id, choice.$1 == 'default' ? null : choice.$3?.copyWith(patternId: choice.$1));
            if (mounted) setState(() => picking = false);
          },
          child: Container(constraints: const BoxConstraints(minHeight: 40), padding: const EdgeInsets.symmetric(horizontal: 14), alignment: Alignment.center,
            decoration: BoxDecoration(color: kHubIndigo, borderRadius: BorderRadius.circular(10)),
            child: Text('Use ${choice?.$2 ?? ''}', style: F.cap.copyWith(color: Colors.white, fontSize: 14))))),
      ]));
  }

  // ---- item settings pinned at the bottom (only those stored today) ----
  Widget _itemSettings(BuildContext context) {
    final prefs = ctl.prefs, rows = <Widget>[];
    Widget label(String t) => Text(t, style: F.cap.copyWith(color: kHubSub, fontSize: 12));
    if (item.id == 'water') {
      // Six choices do not fit beside the label on a phone: the row scrolls sideways under it.
      rows.add(Padding(padding: const EdgeInsets.only(top: 2, bottom: 4), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [label('Every'), const SizedBox(height: 4),
        SingleChildScrollView(scrollDirection: Axis.horizontal, child: HubSeg<int>(key: const ValueKey('hub-water-every'), options: [for (final e in hubWaterEvery) (e.$1, e.$2)], value: prefs.waterIntervalMin, onTap: ctl.setWaterEvery))])));
      rows.add(Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [Flexible(child: label('Each reminder logs one assumed glass')),
        Switch(key: const ValueKey('hub-water-assume'), value: prefs.waterAssumeDrank, onChanged: ctl.setWaterAssume)]));
    } else if (item.id == 'device') {
      // The stored floor is 5 % (NotificationPrefs.batteryPctMin); the mock-up's 0 % stop is not reachable until that moves.
      final level = (_drag ?? prefs.batteryAlertPct).clamp(NotificationPrefs.batteryPctMin, NotificationPrefs.batteryPctMax).toDouble();
      rows..add(label('Alert when the band drops to ${level.round()}%'))
        ..add(Slider(key: const ValueKey('hub-battery-level'), value: level, min: NotificationPrefs.batteryPctMin.toDouble(), max: NotificationPrefs.batteryPctMax.toDouble(),
          divisions: (NotificationPrefs.batteryPctMax - NotificationPrefs.batteryPctMin) ~/ 5, activeColor: kHubGrad,
          // Written on release: every write re-arms the battery alert.
          onChanged: (v) => setState(() => _drag = v),
          onChangeEnd: (v) { final pct = v.round(); setState(() => _drag = null); ctl.setBatteryPct(pct); }));
    }
    if (rows.isEmpty) return const SizedBox(height: 0);
    return Container(margin: const EdgeInsets.only(top: 6), padding: const EdgeInsets.only(top: 8), decoration: const BoxDecoration(border: Border(top: BorderSide(color: Color(0xFF2A3344)))),
      child: Column(key: const ValueKey('hub-item-settings'), crossAxisAlignment: CrossAxisAlignment.stretch, children: rows));
  }
}
