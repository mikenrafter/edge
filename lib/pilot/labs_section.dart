import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../l10n/app_localizations.dart';
import '../ui2/personal_day_widgets.dart' show PersonalDaySettings;
import '../ui2/profile/home_header_settings.dart';
import '../ui2/profile/profile.dart' show SettingsAccordion, SetRow;
import '../ui2/theme.dart';
import 'pilot_flags.dart';

class LabsSection extends StatefulWidget {
  const LabsSection({
    super.key,
    required this.hmm,
    required this.onHmm,
    this.onAlarmSourceChanged,
    this.alarmNotices,
  });

  final bool hmm;
  final VoidCallback? onHmm;
  final Future<void> Function()? onAlarmSourceChanged;
  final Widget? alarmNotices;

  @override
  State<LabsSection> createState() => _LabsState();
}

class _LabsState extends State<LabsSection> {
  String? _error;
  bool _saving = false;

  static const _flags = [
    PilotFlag.homeHeader,
    PilotFlag.alarmScreen,
    PilotFlag.wakeMethods,
    PilotFlag.alarmHairline,
    PilotFlag.alarmsHub,
    PilotFlag.timelines,
    PilotFlag.sleepSummary,
    PilotFlag.syncStrip,
    PilotFlag.observations,
    PilotFlag.fullWidthTabs,
  ];

  // One distinct icon per pilot row; every Labs row has one.
  static IconData _icon(PilotFlag flag) => switch (flag) {
    PilotFlag.homeHeader => LucideIcons.panelTop,
    PilotFlag.alarmScreen => LucideIcons.alarmClock,
    PilotFlag.wakeMethods => LucideIcons.bellRing,
    PilotFlag.alarmHairline => LucideIcons.separatorHorizontal,
    PilotFlag.alarmsHub => LucideIcons.layoutList,
    PilotFlag.timelines => LucideIcons.chartGantt,
    PilotFlag.sleepSummary => LucideIcons.moon,
    PilotFlag.syncStrip => LucideIcons.refreshCw,
    PilotFlag.observations => LucideIcons.eye,
    PilotFlag.fullWidthTabs => LucideIcons.columns3,
  };

  Future<void> _set(PilotFlag flag, bool enabled) async {
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await PilotFlags.set(flag, enabled);
      if (flag == PilotFlag.alarmScreen || flag == PilotFlag.wakeMethods) {
        await widget.onAlarmSourceChanged?.call();
      }
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context) ?? lookupAppLocalizations(const Locale('en'));
    return ListenableBuilder(
      listenable: PilotFlags.revision,
      builder: (context, _) => SettingsAccordion(l.pilotLabs, id: 'settings_labs', children: [
        for (final flag in _flags) ...[
          SwitchListTile(
            key: ValueKey(flag.key),
            secondary: Icon(_icon(flag)),
            title: Text(switch (flag) {
              PilotFlag.sleepSummary => 'Sleep summary',
              PilotFlag.observations => 'Observations',
              PilotFlag.alarmScreen => l.pilotAlarmScreen,
              PilotFlag.wakeMethods => l.pilotWakeMethods,
              PilotFlag.alarmHairline => l.pilotAlarmHairline,
              PilotFlag.alarmsHub => 'Alarms hub (with Alarm screen)',
              PilotFlag.timelines => l.pilotTimelines,
              PilotFlag.syncStrip => 'Sync strip',
              PilotFlag.homeHeader => 'Home header',
              PilotFlag.fullWidthTabs => l.labsFullWidthTabs,
            }),
            value: flag.enabled,
            onChanged: _saving ? null : (enabled) => _set(flag, enabled),
          ),
          if (flag.enabled && flag == PilotFlag.homeHeader)
            _nested(context, Column(children: [
              const HomeHeaderChoice(),
              SetRow(LucideIcons.circleHelp, C.blue, 'How Compact works',
                onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
                  builder: (_) => const HomeHeaderAppearance(),
                ))),
            ])),
          // Wake-to-wake and the other day boundaries only matter to the
          // shared timelines, so their setting lives under that toggle.
          if (flag.enabled && flag == PilotFlag.timelines)
            _nested(context, const PersonalDaySettings()),
          if (flag.enabled && flag == PilotFlag.alarmScreen && widget.alarmNotices != null)
            _nested(context, widget.alarmNotices!),
        ],
        SetRow(LucideIcons.flaskConical, C.indigo, l.experimentalSleepHmm,
          key: const ValueKey('experimental-sleep-hmm'),
          sub: l.experimentalSleepHmmDescription,
          value: widget.hmm ? l.stateOn : l.stateOff,
          onTap: widget.onHmm),
        if (_error != null) Text(_error!),
      ]),
    );
  }

  Widget _nested(BuildContext context, Widget child) => Padding(
    padding: const EdgeInsets.fromLTRB(S.x6, 0, S.x3, S.x2),
    child: DecoratedBox(
      decoration: BoxDecoration(color: P.of(context).card2, borderRadius: R.rMd),
      child: Padding(padding: const EdgeInsets.symmetric(horizontal: S.x3), child: child),
    ),
  );
}
