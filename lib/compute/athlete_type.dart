// The athlete type's three readings off the stored sessions. What they mean is
// in lib/days/core/athlete_type.dart.
//
// Pure: the caller passes session rows and the decoder for their curves.
import 'dart:convert';

import 'package:openstrap_analytics/onehz.dart' as ana;

import '../days/core/activity_catalogue.dart'
    show activityByName, sessionCarriedLoad;
import '../days/core/athlete_type.dart';
import 'vo2max_standing_read.dart';

/// Shortest workout a drift is read from.
const int _minSteadySec = 30 * 60;

/// Activities normally done at one even effort. `hrDriftPct` never sees pace,
/// so intervals or games would read as drift. It still cannot tell a steady run
/// from one that speeds up. Carried-load walks are left out with the games.
const kSteadyActivities = {
  'Running',
  'Trail running',
  'Treadmill',
  'Walking',
  'Nordic walking',
  'Hiking',
  'Cycling',
  'Indoor bike',
  'Rowing',
};

/// Opens a stored curve (`SeriesCodec.decodeCurve`).
typedef CurveDecoder = Object? Function(Object? raw);

/// [sessions] are stored rows, scores already masked for switched-off sensors
/// (`LocalDb.sessionsInRange`). Private ones stay out, as in every summary.
AthleteReadings readAthleteReadings(
  List<Map<String, dynamic>> sessions, {
  required int nowSec,
  required CurveDecoder decodeCurve,
  AthleteType? previous,
}) {
  final rows = [
    for (final r in sessions)
      if (r['private'] != 1 &&
          r['start_ts'] is int &&
          (r['start_ts'] as int) <= nowSec &&
          (r['start_ts'] as int) >= nowSec - kVo2maxStandingWindowSec)
        r,
  ];
  final vo2max = readVo2maxStanding([
    for (final r in rows)
      if (!sessionCarriedLoad(r)) r,
  ], nowSec: nowSec);
  final hrr = [
    for (final r in rows)
      if (r['hrr_bpm'] case final num v when v.isFinite) v.toDouble(),
  ];
  final drift = [for (final r in rows) ?_driftOf(r, decodeCurve)];
  return AthleteReadings(
    vo2max: vo2max,
    hrrBpm: ana.median(hrr),
    hrrCount: hrr.length,
    driftPct: ana.median(drift),
    driftCount: drift.length,
    previous: previous,
  );
}

/// Drift over one session's stored minute curve, or null. Reads only the trace
/// saved when the session was scored; it never rescores one.
double? _driftOf(Map<String, dynamic> r, CurveDecoder decodeCurve) {
  final start = r['start_ts'], end = r['end_ts'], json = r['trace_json'];
  if (start is! int || end is! int || end - start < _minSteadySec) return null;
  if (json is! String || sessionCarriedLoad(r)) return null;
  if (!kSteadyActivities.contains(activityByName(r['type'] as String?)?.name)) {
    return null;
  }
  final Object? curve;
  try {
    curve = decodeCurve((jsonDecode(json) as Map)['hr']);
  } catch (_) {
    return null; // an unreadable trace is no reading
  }
  if (curve is! List) return null;
  // The curve skips minutes with no heart rate; hrDriftPct wants a slot for
  // every elapsed minute, so a gap has to be put back as one.
  final first = start ~/ 60;
  final minutes = List<double?>.filled((end - 1) ~/ 60 - first + 1, null);
  for (final e in curve) {
    if (e is! Map) continue;
    final t = e['t'], v = e['v'];
    if (t is! num || v is! num) continue;
    final i = t ~/ 60 - first;
    if (i >= 0 && i < minutes.length) minutes[i] = v.toDouble();
  }
  return ana.hrDriftPct(minutes).value?.pct;
}
