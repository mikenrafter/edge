// AIR AND YOUR NIGHTS: resting heart rate and HRV on the nights after bad-air
// days, beside the nights after clean ones.
//
// Opening it makes one air-quality request at the current rounded location and
// reads the nightly values already stored. Nothing is fetched before that and
// nothing is kept. It compares two groups of nights and names no cause.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../days/core/air_nights.dart';
import '../../data/day_label.dart';
import '../../days/core/night_values.dart';
import '../../l10n/locale_controller.dart' show displayFixed;
import '../activity/conditions.dart'
    show outdoorAirByDay, outdoorAirEnabled, outdoorAirSwitch;
import '../ui2.dart';
import 'detail_load.dart';
import 'metric_detail.dart' show detailScaffold;

typedef AirLabels = ({
  String airNightsTitle,
  String airNightsEntryMeta,
  String bpOpen,
  String airNightsErrorTitle,
  String airNightsErrorBody,
  String healthTryAgain,
  String airNightsOffTitle,
  String airNightsOffBody,
  String Function(String) airNightsDefinition,
  String Function(String, String) airNightsDays,
  String airNightsThinTitle,
  String healthRowRestingHr,
  String healthRowHrv,
  String airNightsCaveat,
  String Function(String, String, String) airNightsThin,
  String airNightsAfterBad,
  String airNightsAfterClean,
  String airNightsDifference,
  String Function(String, String) airNightsCounts,
});

/// Null when the weather integration is off: [fetch] then asks for nothing.
/// Throws when the air history or the stored nights cannot be read.
Future<AirNights?> loadAirNights({
  Future<Map?> Function() fetch = outdoorAirByDay,
  required ReadNights? read,
  DateTime? now,
}) async {
  final reply = await fetch();
  if (reply == null) return null;
  final pm25 = dailyPm25(reply, today: todayLabel(now));
  // The service answered with no readings: not the same as no bad-air days.
  if (pm25.isEmpty) throw StateError('no air readings');
  final first = pm25.keys.reduce((a, b) => a.compareTo(b) < 0 ? a : b);
  if (read == null) throw StateError('night readings unavailable');
  final nights = await read(NightComparison.air, first);
  return compareAirNights(
    pm25: pm25,
    rhr: nights.series['rhr']!,
    hrv: nights.series['rmssd']!,
    imported: nights.imported,
  );
}

/// The way in, on Health. Drawn only while the weather integration is on.
class AirNightsEntryCard extends StatefulWidget {
  const AirNightsEntryCard({super.key, required this.read, required this.labels});
  final AirLabels? Function(BuildContext) labels;
  final ReadNights? read;

  @override
  State<AirNightsEntryCard> createState() => _AirNightsEntryCardState();
}

class _AirNightsEntryCardState extends State<AirNightsEntryCard> {
  @override
  void initState() {
    super.initState();
    // Fills outdoorAirSwitch. A switch that cannot be read is an off one.
    unawaited(outdoorAirEnabled().catchError((_) => false));
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<bool>(
        valueListenable: outdoorAirSwitch,
        builder: (c, on, _) {
          if (!on) return const SizedBox.shrink();
          final l = widget.labels(c);
          return Padding(
            padding: const EdgeInsets.only(top: S.x4),
            child: ActionCard(
              l?.airNightsTitle ?? 'Air and your nights',
              l?.airNightsEntryMeta ??
                  'Resting heart rate and HRV after bad-air days',
              l?.bpOpen ?? 'Open',
              LucideIcons.wind,
              C.domHealth,
              onTap: () {
                final read = widget.read;
                final labels = widget.labels;
                Navigator.of(c).push(MaterialPageRoute<void>(
                    builder: (c) => AirNightsScreen(
                        labels: labels(c),
                        load: () => loadAirNights(read: read))));
              },
            ),
          );
        },
      );
}

class AirNightsScreen extends StatefulWidget {
  const AirNightsScreen({super.key, required this.load, required this.labels});
  final AirLabels? labels;

  /// Swappable for tests.
  final Future<AirNights?> Function() load;

  @override
  State<AirNightsScreen> createState() => _AirNightsScreenState();
}

const _key = 'air-nights';

/// The placeholder's layout: both cards, with no reading in them.
const AirSplit _noSplit =
    (badNights: 0, cleanNights: 0, badMean: 0, cleanMean: 0);
const AirNights _shape = (days: 0, badDays: 0, rhr: _noSplit, hrv: _noSplit);

class _AirNightsScreenState extends State<AirNightsScreen> {
  // In a record, so "switched off" (null) stays apart from "not read yet".
  final _model = DetailLoad<(AirNights?,)>(_key);

  @override
  void initState() {
    super.initState();
    _load(LoadCause.initial);
  }

  void _load(LoadCause cause) {
    final about = About.undated(_key);
    _model.refresh(
        about, cause, () async => (await widget.load(),), (_) => about);
  }

  @override
  void dispose() {
    _model.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext c) {
    final l = widget.labels;
    return detailScaffold(c, l?.airNightsTitle ?? 'Air and your nights', [
      const SizedBox(height: S.x4),
      ShownScope(
        source: _model,
        builder: (c) => Shown.failed(c, _key)
            ? StatusCard(
                l?.airNightsErrorTitle ?? 'Could not compare your nights',
                l?.airNightsErrorBody ??
                    'The air quality for your location did not load. Check '
                        'your connection and location access.',
                fix: l?.healthTryAgain ?? 'Try again',
                icon: LucideIcons.refreshCw,
                onFix: () => _load(LoadCause.retry),
              )
            : detailRegion<(AirNights?,)>(c, _key,
                value: Shown.data<(AirNights?,)>(c, _key),
                shape: () => (_shape,),
                body: (v) => _body(c, v.$1)),
      ),
    ]);
  }

  Widget _body(BuildContext c, AirNights? a) {
    final l = widget.labels;
    if (a == null) {
      return StatusCard(
        l?.airNightsOffTitle ?? 'Weather and air is off',
        l?.airNightsOffBody ??
            'Turn it on in Profile > Connections to compare your nights.',
        icon: LucideIcons.wind,
      );
    }
    final note = F.cap.copyWith(color: P.of(c).ink3, height: 1.5);
    final limit = displayFixed(kBadAirPm25, 1);
    final definition = l?.airNightsDefinition(limit) ??
        'A bad-air day averaged more than $limit µg/m³ of fine '
            'particles (PM2.5).';
    final days = l?.airNightsDays('${a.days}', '${a.badDays}') ??
        'Days with an air reading: ${a.days}. Bad-air days: ${a.badDays}.';
    if (a.rhr.badMean == null && a.hrv.badMean == null) {
      // The measure that came closest speaks for both.
      int least(AirSplit s) =>
          s.badNights < s.cleanNights ? s.badNights : s.cleanNights;
      return StatusCard(
        l?.airNightsThinTitle ?? 'Not enough nights to compare yet',
        '$days ${_thin(l, least(a.rhr) >= least(a.hrv) ? a.rhr : a.hrv)}\n\n'
            '$definition',
        icon: LucideIcons.wind,
      );
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text('$definition $days', style: note),
      Section(l?.healthRowRestingHr ?? 'Resting heart rate',
          _card(l, a.rhr, 'bpm', note)),
      Section(l?.healthRowHrv ?? 'HRV', _card(l, a.hrv, 'ms', note)),
      const SizedBox(height: S.x4),
      Text(
        l?.airNightsCaveat ??
            'Air at your current location, so trips are not accounted for. '
                'Other things change these numbers too.',
        style: note,
      ),
    ]);
  }

  String _thin(AirLabels? l, AirSplit s) =>
      l?.airNightsThin(
          '${s.badNights}', '${s.cleanNights}', '$kMinAirNights') ??
      'Nights recorded after bad-air days: ${s.badNights}. After clean days: '
          '${s.cleanNights}. Each needs $kMinAirNights.';

  Widget _card(AirLabels? l, AirSplit s, String unit, TextStyle note) {
    final bad = s.badMean, clean = s.cleanMean;
    if (bad == null || clean == null) {
      return Surface(child: Text(_thin(l, s), style: note));
    }
    // Subtract what is shown, so the three figures always add up.
    final b = (bad * 10).round(), k = (clean * 10).round(), d = b - k;
    String one(int tenths) => displayFixed(tenths / 10, 1);
    final sign = d > 0 ? '+' : d < 0 ? '−' : '';
    return Surface(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        InlineMetrics([
          (l?.airNightsAfterBad ?? 'After bad-air days', '${one(b)} $unit',
              C.domHealth),
          (l?.airNightsAfterClean ?? 'After clean days', '${one(k)} $unit',
              C.domHealth),
          (l?.airNightsDifference ?? 'Difference',
              '$sign${one(d.abs())} $unit', C.domHealth),
        ], section: _key),
        const SizedBox(height: S.x3),
        Text(
          l?.airNightsCounts('${s.badNights}', '${s.cleanNights}') ??
              'Nights after bad-air days: ${s.badNights}. After clean days: '
                  '${s.cleanNights}.',
          style: note,
        ),
      ]),
    );
  }
}
