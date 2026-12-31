import 'dart:math' as math;

import 'package:openstrap_analytics/onehz.dart' as ana;

import '../days/core/hr_max.dart' show estimatedMaxHr;
import '../days/core/manual_zones.dart' show kHrHardCeilBpm;
export '../days/core/hr_max.dart';
export '../days/core/manual_zones.dart';

/// THE zone set every surface bands on — day zones, the day zone timeline and a
/// session's zone bands. One function so those three cannot drift (TS-03a's
/// unification, extended to the anchors rather than just the ceiling).
///
/// Which anchors it used is in `HeartRateZoneSet.source`, and the screens must
/// print it, because they are materially different claims:
///
/// * `karvonen` — %HRR bands between two heart rates the band MEASURED: the
///   observed ceiling ([observedCeilingBpm], TS-03) and the median of
///   [restingHrHistory]. Still a model — %HRR bands are a convention, not a
///   measurement of anyone's thresholds — but both ends are measured.
/// * `observed` — the ceiling is measured, the resting-HR history is still too
///   short for a reserve anchor ([HeartRateZones.reserveMinDays]), so these are
///   %HRmax bands off the observed ceiling.
/// * `tanaka` — no observed ceiling yet, OR one that does not reach the age
///   line: %HRmax off `208 − 0.7·age`, i.e. the AGE ESTIMATE. Byte-for-byte
///   what this app did before TS-03 landed.
/// * `entered` — as `tanaka`, off the maximum the user typed ([enteredMaxHr]).
///
/// THE CEILING IS `max(observed, estimate)`, AND THAT ASYMMETRY IS THE WHOLE
/// RULE. An observed ceiling is ONE-SIDED evidence. Holding 195 proves the
/// ceiling is AT LEAST 195 — real information the age line does not have, and
/// it wins. Holding 166 proves nothing about the top: "has never gone maximal"
/// and "genuinely maxes at 166" produce the identical number, and on a wrist
/// the first is by far the commoner. Preferring it in BOTH directions is how a
/// 25-year-old whose hardest HELD effort was 166 got Z5 at 0.9·166 ≈ 149 bpm
/// and banked 13 of the 16 minutes of a steady run in "Max effort", captioned
/// as the age estimate.
///
/// On the session-detail path the ceiling was even set by the session being
/// graded — `_zoneAnchors` takes the all-time max, today included. The day
/// pipeline and the live tick do not: `observedHrCeilingBpm` is
/// strictly-before-today by design, and the live `zoneSet` is pinned at start.
///
/// There is deliberately NO tolerance band below the estimate. A threshold at
/// `estimate − k` puts a cliff in the middle of the range the ceiling creeps
/// through: at 30 an observed 177 would anchor at 177 and 176.9 at 187, moving
/// every edge 10 bpm on a 0.1 bpm change, with nothing on screen to explain it.
/// `max` is continuous — at 186.9 vs 187.1 only the LABEL moves.
///
/// The cost, which is chosen and not overlooked: someone whose HRmax is
/// genuinely below their age line gets a Z5 they cannot reach. That is an
/// under-report — an absence — where the old behaviour was an affirmative
/// "max effort" the data did not support, and this app abstains before it
/// asserts. The set says `tanaka`, and the zones screen names the held ceiling
/// and why it is not being used (`maximal_effort`).
///
/// Null only when there is no ceiling at all — no observed ceiling AND no age.
/// An unstamped strap is no longer one of those cases: Tanaka does not read a
/// sensor, so it lands on `tanaka` with the estimate's label, not on nothing.
///
/// The age estimate is deliberately NOT run through Karvonen: reserve bands off
/// a guessed ceiling are one measured anchor and one guessed one, which is not
/// the claim `karvonen` makes here and not worth moving every existing user's
/// zone boundaries for.
/// [manualZoneLowerBpm] is the user's own override — five ascending BPM
/// thresholds, one per zone's LOWER edge. Zone 5 has no upper edge for
/// CLASSIFICATION ([zoneNumber] never checks it — same as every computed
/// set), but [_manualZones] still gives it a finite display value, because
/// `.round()` on `double.infinity` throws and every payload builder rounds
/// it unconditionally. When present and well-formed the override wins
/// outright: no age, no ceiling, no resting history is consulted. When
/// absent or
/// malformed it falls straight through to the computed set below — an
/// override that failed to save is not license to fabricate one, but nor is
/// it license to erase the honest default underneath it.
ana.HeartRateZoneSet? trainingZones({
  num? age,
  String? deviceFamily,
  double? observedCeilingBpm,
  List<double> restingHrHistory = const [],
  List<int>? manualZoneLowerBpm,
  int? enteredMaxHr,
}) {
  final manual = manualZoneLowerBpm;
  if (manual != null && manual.length == 5) return _manualZones(manual);
  final est = estimatedMaxHr(age, deviceFamily, entered: enteredMaxHr);
  if (observedCeilingBpm != null &&
      observedCeilingBpm > 0 &&
      (est == null || observedCeilingBpm >= est)) {
    return ana.HeartRateZones.reserveZones(
          restingHrHistory: restingHrHistory,
          maxHr: observedCeilingBpm,
        ) ??
        ana.HeartRateZones.zonesFromMaxHr(
          observedCeilingBpm,
          source: 'observed',
        );
  }
  return est == null
      ? null
      : ana.HeartRateZones.zonesFromMaxHr(est,
          source: enteredMaxHr == null ? 'tanaka' : 'entered');
}

/// Builds a zone set straight from five user-set bpm thresholds — no
/// percentage-of-anything, so `lowerPct`/`upperPct` (display metadata no
/// screen reads for a manual set) are left at 0.
///
/// Zone 5's upper edge is open-ended for classification ([zoneNumber] never
/// consults it there) but every caller of [trainingZones] still rounds it
/// for display, so it cannot be `double.infinity` — `.round()` on that
/// throws. [kHrHardCeilBpm] (no human sustains a heart rate above it) is the
/// same hard ceiling already used to bound implausible samples in
/// `days/core/hr_max.dart`.
ana.HeartRateZoneSet _manualZones(List<int> lowerBpm) {
  final z5Upper = math.max(
    lowerBpm[4] + 1,
    kHrHardCeilBpm,
  ).toDouble();
  return ana.HeartRateZoneSet(
    zones: [
      for (var i = 0; i < 5; i++)
        ana.HeartRateZone(
          number: i + 1,
          lower: lowerBpm[i].toDouble(),
          upper: i < 4 ? lowerBpm[i + 1].toDouble() : z5Upper,
          lowerPct: 0,
          upperPct: 0,
        ),
    ],
    maxHr: z5Upper,
    source: 'manual',
  );
}
