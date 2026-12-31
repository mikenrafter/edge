import 'metric_class.dart';

/// A missing column or method leaves the original day untouched.
typedef WearableClasses = MetricClass Function(String key)? Function(
  String? family, {Object? rawNight});

/// A stored day as the native cards (Today, Sleep, Strain) may show it: on a
/// wearable's day, every scalar its column serves as Estimated is taken out,
/// with the strain zones and curves when strain is one and the hypnogram when
/// the stages are. The labelled wearable cards show those, or hide them when
/// the person hides estimates; bare on a native card they would read as a
/// band's measurement. A band's day comes back as it is. The same goes for a
/// provisional readiness (a ring's partial composite on its provisional
/// temperature band), and for the hypnogram of a night that is our HR-led
/// window alone (`colmiNight`): it holds no stages, only "asleep".
///
/// ponytail: removed, not labelled; the native cards grow an Estimated label
/// if a wearable's estimates are wanted there.
Map<String, dynamic> withoutWearableEstimates(
  Map<String, dynamic> b, {
  required WearableClasses wearableClasses,
}) {
  final of = wearableClasses(b['device_family'] as String?, rawNight: b['raw_night']);
  final scalars = b['scalars'];
  if (of == null || scalars is! Map) return b;
  // A row the column serves as unavailable is not this wearable's number
  // either (an Oura's strain, which the engine still computes off its HR).
  bool est(String k) => switch (of(k)) {
    MetricClass.estimated || MetricClass.unavailable => true,
    MetricClass.ours || MetricClass.device => false,
  };
  final provisional =
      ((b['clinical'] as Map?)?['readiness_composite'] as Map?)?['provisional'] ==
          true;
  final out = {
    ...b,
    'scalars': {...scalars}..removeWhere(
        (k, _) => est('$k') || (k == 'readiness' && provisional)),
  };
  final series = b['series'];
  if (series is Map) {
    out['series'] = {
      ...series,
    }..removeWhere(
        (k, _) =>
            (k == 'hypnogram' &&
                (est('deep_min') || b['sleep_source'] == 'auto_fallback')) ||
            ((k == 'strain_curve' || k == 'zone_timeline') && est('strain')),
      );
  }
  if (est('strain')) out.remove('zones');
  // The night's stage minutes are the same estimate as deep_min: the Sleep
  // screen's stage block reads them off the accounting.
  final sleep = b['sleep'];
  final accounting = sleep is Map ? sleep['accounting'] : null;
  final acct = accounting is Map ? accounting['value'] : null;
  if (est('deep_min') && acct is Map) {
    out['sleep'] = {
      ...sleep as Map,
      'accounting': {
        ...accounting as Map,
        'value': {...acct}..removeWhere((k, _) =>
            const {'light_sec', 'deep_sec', 'rem_sec', 'nrem_sec'}.contains(k)),
      },
    };
  }
  return out;
}
