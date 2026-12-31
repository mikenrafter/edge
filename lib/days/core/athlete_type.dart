// ATHLETE TYPE: three measured numbers, each high or low, give one of eight
// names. A plain summary of things training changes, not a talent verdict.
//
//   Engine      the standing VO2max against the average for the person's age
//               and sex (the HUNT 3 table behind the fitness age; it holds
//               means, so "average" and not "median").
//   Rebound     the median one-minute heart rate drop after effort.
//   Durability  the median heart-rate drift over steady workouts.
//
// Pure: the readings and the VO2max average are handed in. A missing axis stays
// unknown and there is no type without all three. lib/compute/athlete_type.dart
// takes the readings off the stored sessions.

/// Fewest workouts a Rebound or Durability median is read from.
const int kAthleteMinReadings = 3;

/// ESTIMATE. Cole 1999 (NEJM 341:1351-7) found a drop of 12 bpm or less
/// abnormal in a clinical cohort. No single paper gives 18 as the split for
/// healthy people.
const double kReboundHighBpm = 18;

/// ESTIMATE. Under 5% drift is coaching practice for "held", not a paper.
const double kDurabilityDriftPct = 5;

/// How far past its line a reading has to go before an axis changes side, so
/// someone sitting on a line does not change type every few days. JUDGEMENT:
/// none of the three comes from a paper.
const double kEngineMargin = 1; // mL/kg/min
const double kReboundMargin = 1; // bpm
const double kDurabilityMargin = 0.5; // percentage points

/// Whether [value] is on the upper side of [line]. An axis that was already on
/// a side ([wasAbove]) keeps it until the value is more than [margin] past the
/// line. With no previous side the plain line decides.
bool resolveAbove(bool? wasAbove, double value, double line, double margin) =>
    switch (wasAbove) {
      null => value >= line,
      true => value >= line - margin,
      false => value > line + margin,
    };

/// The sides last resolved ([AthleteType.sides]): what the margins hold on to.
/// Written only by `checkAthleteTypeChange`; the readings just carry it.
const String kAthleteTypeSidesKey = 'athlete_type.sides';

/// The screens call these Power, Regen and Endurance. The code keeps its first
/// names for them, here and in the string keys.
enum AthleteAxis { engine, rebound, durability }

/// The names are proper names, the same in every language.
enum AthleteType {
  gladiator('Gladiator', true, true, true),
  raider('Raider', true, true, false),
  knight('Knight', true, false, true),
  berserker('Berserker', true, false, false),
  ranger('Ranger', false, true, true),
  ninja('Ninja', false, true, false),
  guardian('Guardian', false, false, true),
  adventurer('Adventurer', false, false, false);

  const AthleteType(this.label, this.engine, this.rebound, this.durability);
  final String label;
  final bool engine, rebound, durability;

  /// The English line under the name. The notification sends it as is; the
  /// screens translate it.
  String get line => switch (this) {
        gladiator => 'High power, fast regen, strong endurance.',
        raider => 'High power and fast regen; endurance has room to grow.',
        knight => 'High power and strong endurance; regen has room to grow.',
        berserker => 'High power; regen and endurance have room to grow.',
        ranger => 'Fast regen and strong endurance; power has room to grow.',
        ninja => 'Fast regen; power and endurance have room to grow.',
        guardian => 'Strong endurance; power and regen have room to grow.',
        adventurer => 'Power, regen and endurance all have room to grow.',
      };

  /// What is stored: the three sides, so a renamed type keeps its history.
  String get sides =>
      [engine, rebound, durability].map((h) => h ? 'H' : 'L').join();

  /// Null for nothing stored, or for anything that is not three sides.
  static AthleteType? fromSides(String? sides) =>
      values.where((t) => t.sides == sides).firstOrNull;
}

/// What the last 90 days of sessions hold. A value is null with no readings;
/// whether there are enough of them is [athleteTypeOf]'s decision.
class AthleteReadings {
  final double? vo2max, hrrBpm, driftPct;
  final int hrrCount, driftCount;

  /// The type these sides were last resolved to, or null before the first one.
  final AthleteType? previous;
  const AthleteReadings({
    this.vo2max,
    this.hrrBpm,
    this.hrrCount = 0,
    this.driftPct,
    this.driftCount = 0,
    this.previous,
  });
}

/// One known axis: the number, the line it is judged against, the verdict.
class AxisReading {
  final double value, threshold;
  final bool high;
  const AxisReading(this.value, this.threshold, {required this.high});

  /// How far from its line, as a share of it.
  double get distance => (value - threshold).abs() / threshold;
}

class AthleteResult {
  /// Only the axes that are known.
  final Map<AthleteAxis, AxisReading> axes;
  const AthleteResult(this.axes);

  int get measured => axes.length;

  /// Null until all three axes are known.
  AthleteType? get type {
    final e = axes[AthleteAxis.engine];
    final r = axes[AthleteAxis.rebound];
    final d = axes[AthleteAxis.durability];
    if (e == null || r == null || d == null) return null;
    return AthleteType.values.firstWhere((t) =>
        t.engine == e.high && t.rebound == r.high && t.durability == d.high);
  }

  /// The axis nearest its threshold; null without a type.
  AthleteAxis? get closest => type == null
      ? null
      : axes.keys.reduce(
          (a, b) => axes[b]!.distance < axes[a]!.distance ? b : a);
}

/// [average] is the VO2max average for the person's age and sex, or null when
/// the profile has no answer (`vo2maxAverageFor`).
AthleteResult athleteTypeOf(AthleteReadings r, {required double? average}) {
  final vo2 = r.vo2max;
  final hrr = r.hrrCount >= kAthleteMinReadings ? r.hrrBpm : null;
  final drift = r.driftCount >= kAthleteMinReadings ? r.driftPct : null;
  final was = r.previous;
  return AthleteResult({
    if (vo2 != null && average != null)
      AthleteAxis.engine: AxisReading(vo2, average,
          high: resolveAbove(was?.engine, vo2, average, kEngineMargin)),
    if (hrr != null)
      AthleteAxis.rebound: AxisReading(hrr, kReboundHighBpm,
          high:
              resolveAbove(was?.rebound, hrr, kReboundHighBpm, kReboundMargin)),
    // The one axis that is high when it is UNDER its line.
    if (drift != null)
      AthleteAxis.durability: AxisReading(drift, kDurabilityDriftPct,
          high: !resolveAbove(was == null ? null : !was.durability, drift,
              kDurabilityDriftPct, kDurabilityMargin)),
  });
}

/// The English body of the change notification.
String athleteTypeChangeBody(AthleteType from, AthleteType to) =>
    '${from.label} to ${to.label}. ${to.line}';
