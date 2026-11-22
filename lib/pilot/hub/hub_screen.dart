// Owner: _HubState owns the selected tab and the timers sub-tab; HubController
// owns the stored alert prefs; HubTimers owns everything that is running.
// The hub is a Labs pilot (PilotFlag.alarmsHub): Alarms embeds the pilot alarm
// list unchanged, Timers / Reminders / Notifications are new. Mock-up v8.
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:provider/provider.dart';
import '../../notify/buzz_sequence.dart';
import '../../state/app_state.dart';
import '../../ui2/grammar.dart' show NavBar;
import '../../ui2/profile/haptics_settings.dart' show HapticsSettings;
import '../../ui2/profile/settings.dart' show NotificationSettings;
import '../../ui2/screens/calm_breathing.dart' show CalmBreathing;
import '../../ui2/screens/tracks_screen.dart' show TracksScreen;
import '../../ui2/screens/wellness_screen.dart' show WellnessScreen;
import '../../ui2/theme.dart';
import '../alarm_screen.dart' show PilotAlarmScreen;
import '../pilot_theme.dart';
import 'hub_controller.dart';
import 'hub_policy.dart';
import 'hub_sheet.dart';
import 'hub_timers.dart';
import 'hub_timers_ui.dart';
import 'hub_widgets.dart';

class AlarmsHubScreen extends StatefulWidget {
  const AlarmsHubScreen({super.key, this.initialTab = 0, this.controller, this.timers, this.alarmsTab,
      this.initialSheet, this.sheetTab = 0, this.sheetPattern, this.timersMode = 0, this.openIntervalEdit = -1});
  final int initialTab;
  final HubController? controller;
  final HubTimers? timers;
  /// The Alarms tab body; defaults to the pilot alarm list, embedded.
  final Widget? alarmsTab;
  /// Screenshot/test seams: open this item's sheet at once (tab, pattern list).
  final String? initialSheet;
  final int sheetTab;
  final String? sheetPattern;
  final int timersMode, openIntervalEdit;
  @override State<AlarmsHubScreen> createState() => _HubState();
}

class _HubState extends State<AlarmsHubScreen> {
  late int tab = widget.initialTab, tmode = widget.timersMode, ivOpen = widget.openIntervalEdit;
  late final HubController ctl;
  late final HubTimers timers = widget.timers ?? HubTimers.shared;
  AppState? _app;
  late final bool _ownsCtl = widget.controller == null;
  RelayHubChannels? _channels;

  @override void initState() {
    super.initState();
    _app = context.read<AppState?>();
    final app = _app;
    if (widget.controller != null) {
      ctl = widget.controller!;
    } else {
      _channels = app == null ? null : RelayHubChannels(app.notificationRelay);
      ctl = HubController(channels: _channels, schedules: StoredHubSchedules(app), after: app == null ? null : (next) async {
        await app.refreshAiReminders();
        await app.armWaterReminder(next);
        await app.refreshBatteryThreshold(next);
      })..load();
    }
    // The band buzz at the end goes through the existing dispatcher (the same
    // path as a pattern preview), so it is queued and logged like any buzz.
    if (app != null) timers.onFinished = _BuzzWhenDone(app);
    if (widget.initialSheet != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) { final it = hubItemById(widget.initialSheet!); if (it != null && mounted) _open(it, tab: widget.sheetTab, pattern: widget.sheetPattern); });
    }
  }

  @override void dispose() { if (_ownsCtl) ctl.dispose(); _channels?.dispose(); super.dispose(); }

  void _push(Widget w) => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => w));

  void _open(HubItem it, {int tab = 0, String? pattern}) => showHubSheet(context, ctl: ctl, item: it, initialTab: tab, previewPattern: pattern,
    onPlay: _app?.previewBuzzSequence,
    onOpenHaptics: () => _push(const HapticsSettings()), onOpenQuiet: () => _push(const NotificationSettings()));

  String _hhmm(int m) => '${(m ~/ 60).toString().padLeft(2, '0')}:${(m % 60).toString().padLeft(2, '0')}';

  Widget _row(HubItem it) {
    final prefs = ctl.prefs;
    final rule = it.isRule ? ctl.rule(it.id) : null;
    final q = rule != null ? hubQuietOf(rule) : (it.channel == 'alarms' ? HubQuiet.ring : null);
    return HubRow(key: ValueKey('hub-row:${it.id}'), item: it, route: ctl.routeOf(it),
      sub: hubSubtitle(it, waterMin: prefs.waterIntervalMin, batteryPct: prefs.batteryAlertPct, apps: ctl.channels?.apps ?? (0, 0), times: ctl.times),
      hairline: rule == null || ctl.times.of(it.id).isEmpty ? null : HubHairline(key: ValueKey('hub-hair:${it.id}'), times: ctl.times.of(it.id), color: it.color, prefs: prefs, dimmed: (m) => hubDimmed(prefs, rule, m)),
      quiet: rule != null ? hubQuietText(q!) : hubChannelQuietText(it.channel!), quietKind: q, onTap: () => _open(it));
  }

  Widget _quietBar() => HubQuietBar(key: const ValueKey('hub-quiet-bar'), onTap: () => _push(const NotificationSettings()),
    text: ctl.prefs.quietEnabled ? 'Quiet ${_hhmm(ctl.prefs.quietStartMin)}–${_hhmm(ctl.prefs.quietEndMin)}' : 'Quiet hours are off');

  HubItem _it(String id) => hubItemById(id)!;

  Widget _reminders() => ListenableBuilder(listenable: ctl, builder: (context, _) => ListView(key: const ValueKey('hub-tab:reminders'), padding: const EdgeInsets.fromLTRB(12, 0, 12, 90), children: [
    _quietBar(),
    const HubSection('AT SET TIMES'), for (final id in ['meds', 'checkIn', 'reminders']) HubCard(children: [_row(_it(id))]),
    const HubSection('REPEATING'), HubCard(children: [_row(_it('water'))]),
    const HubSection('WHEN SOMETHING HAPPENS'), for (final id in ['movement', 'windDown']) HubCard(children: [_row(_it(id))]),
    const HubSection('ELSEWHERE'),
    HubLink(icon: LucideIcons.pill, color: kHubMed, title: 'Meds & habits', sub: 'doses, streaks and what each reminder logs', onTap: () => _push(const WellnessScreen(initialTab: WellnessScreen.medsTab))),
    HubLink(icon: LucideIcons.flaskConical, color: const Color(0xFFC084FC), title: 'Tracks', sub: 'experiments that send reminders', onTap: () => _push(const TracksScreen())),
  ]));

  Widget _notifications() => ListenableBuilder(listenable: ctl, builder: (context, _) => ListView(key: const ValueKey('hub-tab:notifs'), padding: const EdgeInsets.fromLTRB(12, 0, 12, 16), children: [
    _quietBar(),
    const HubSection('FROM YOUR DATA'), HubCard(children: [for (final id in ['health', 'recovery', 'autoDetect', 'napDetect', 'stepGoal']) _row(_it(id))]),
    const HubSection('DEVICE'), HubCard(children: [_row(_it('device'))]),
    const HubSection('FROM OTHER APPS'), HubCard(children: [for (final id in ['relay', 'calls', 'clock']) _row(_it(id))]),
  ]));

  bool get _fab => tab == 0 || tab == 2 || (tab == 1 && tmode == 2);

  @override Widget build(BuildContext context) {
    final p = P.of(context);
    return PilotTheme(child: Builder(builder: (context) => Theme(
      // Mock-up v8 .fab: 56 px, radius 16, #5c5fd6.
      // The Alarms tab keeps the pilot list's own FAB: same colour and shape, flat (the Material elevation shadow is the dark halo).
      data: Theme.of(context).copyWith(floatingActionButtonTheme: const FloatingActionButtonThemeData(backgroundColor: kHubIndigo, foregroundColor: Colors.white,
        elevation: 0, focusElevation: 0, hoverElevation: 0, highlightElevation: 0, shape: RoundedRectangleBorder(borderRadius: BorderRadius.all(Radius.circular(16))))),
      child: Scaffold(backgroundColor: p.bg,
        floatingActionButton: tab == 0 || !_fab ? null : HubFab(key: const ValueKey('hub-fab'), icon: LucideIcons.plus, tooltip: tab == 2 ? 'New reminder' : 'New intervals', onTap: () {
          if (tab == 2) { ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('New reminders come in a later pilot'))); }
          else { setState(() { timers.saved.add(HubIntervals('New intervals', 30, 30, 5)); ivOpen = timers.saved.length - 1; }); }
        }),
        body: SafeArea(child: Column(children: [
          const NavBar('Alarms'),
          Padding(padding: const EdgeInsets.fromLTRB(12, 0, 12, 4), child: HubTabs(items: const ['Alarms', 'Timers', 'Reminders', 'Notifications'], index: tab, onTap: (i) => setState(() => tab = i),
            itemKeys: const [ValueKey('hub-tab-button:alarms'), ValueKey('hub-tab-button:timers'), ValueKey('hub-tab-button:reminders'), ValueKey('hub-tab-button:notifs')])),
          Expanded(child: IndexedStack(index: tab, children: [
            widget.alarmsTab ?? const PilotAlarmScreen(embedded: true),
            HubTimersTab(timers: timers, mode: tmode, onMode: (m) => setState(() => tmode = m), openIntervalEdit: ivOpen, onBreathing: () => _push(const CalmBreathing())),
            _reminders(), _notifications(),
          ])),
        ]))))));
  }
}

class _BuzzWhenDone implements HubFinishListener {
  _BuzzWhenDone(this.app);
  final AppState app;
  @override void finished(String name) { app.previewBuzzSequence(BuzzSequence([0, 500, 1000])); }
}
