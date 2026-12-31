// Stored activity types and their tracking, load and calorie rules.
// The UI projects these same rows with icons, colors and translated names.

/// How a session is tracked — which decides which live screen it opens, and
/// therefore which parameters the user is asked for.
enum Track {
  /// Strength — reps, load, rest. Entered, never measured.
  sets,

  /// Running, cycling, swimming, rowing — distance and pace.
  distance,

  /// Sports and classes — anything simply timed.
  duration,

  /// HIIT, circuits, tabata — work/rest rounds.
  interval,

  /// Yoga, stretching, breathwork — time, breath, stillness.
  stillness,
}

class ActivityFacts {
  final String name;
  final Track track;

  /// Metabolic equivalent of task — the honest basis for a calorie estimate.
  /// Ainsworth et al., Compendium of Physical Activities, 2011 update,
  /// Med Sci Sports Exerc 43(8):1575-81.
  ///
  /// NULL for a row the compendium cannot price. 'General workout' means the
  /// user did not say what they did, and the compendium prices named
  /// activities; 'Padel' is named but has no compendium row at all. Every number that could go here
  /// would be a stand-in — which is the 'Custom activity' mistake below,
  /// whose MET of 4.0 was invented. So [kcal] returns null, the picker and
  /// the setup screen show no estimate, and the session still gets a REAL
  /// calorie figure afterwards: the post-session estimator in
  /// `compute/manual_session.dart` works from heart rate and never reads a
  /// MET. The guess is what is missing, not the calories.
  final double? met;

  /// Whether a route is worth recording. GPS activities get the map.
  final bool gps;

  /// Defaults the session's privacy toggle on. Not a different kind of
  /// activity — a different default, which the user can flip either way.
  final bool private;

  /// Locomotion on foot, so the strap's 100 Hz pedometer may count its steps.
  ///
  /// NOT the same question as [gps] — cycling records a route and takes no
  /// steps; a treadmill takes steps and records nothing. Default false: an
  /// activity is only gait when someone has said so, because the failure is
  /// silent and expensive. Wrist step error is UNBOUNDED ABOVE on rhythmic arm
  /// work (OxWalk: +199.5% worst case at the wrist against +5.3% at the hip),
  /// so rowing or boxing admitted here would bank hundreds of steps nobody
  /// took. `kGaitStepTypeKeys` is derived from this flag and pinned to it in
  /// both directions by test/gait_step_types_test.dart.
  final bool gait;

  const ActivityFacts(this.name, this.track, this.met,
      {this.gps = false, this.private = false, this.gait = false});

  /// kcal = MET × 3.5 × kg / 200 × minutes.
  ///
  /// Null when body weight is unknown, and null when the activity carries no
  /// MET. There is no default for either: both numbers would be
  /// indistinguishable from a real one on screen.
  int? kcal(double? kg, int minutes) => kg == null || kg <= 0 || met == null
      ? null
      : (met! * 3.5 * kg / 200 * minutes).round();

  /// The stored `sessions.type` for this activity.
  String get typeKey => name.toLowerCase().replaceAll(' ', '_');
}

/// Activities whose point is the weight carried. The setup screen asks for it
/// and the session keeps it (`sessions.load_kg`), because it changes from one
/// outing to the next and nothing can measure it.
const loadCarried = {'Rucking', 'Treadmill ruck'};

/// Activities done on a machine that shows its own distance. Nothing in this
/// app can measure it, so the summary takes what the machine said, typed by
/// the user, and keeps it apart from any measured distance
/// (`sessions.entered_distance_m`).
/// Whether a session keeps the body weight it was done at
/// (`sessions.body_kg`): a ruck for its share of body weight, a strength
/// session for the lifts in whole-body lifts, and only when it has one.
bool keepsBodyWeight(ActivityFacts a) =>
    loadCarried.contains(a.name) || a.track == Track.sets;

const distanceEntered = {'Treadmill ruck'};

class ActivityGroup {
  final String name;
  final List<ActivityFacts> items;
  const ActivityGroup(this.name, this.items);
}

const activityLibrary = <ActivityGroup>[
  ActivityGroup('Cardio', [
    ActivityFacts('Running', Track.distance, 9.8, gps: true, gait: true),
    ActivityFacts('Trail running', Track.distance, 10.5, gps: true, gait: true),
    ActivityFacts('Walking', Track.distance, 3.5, gps: true, gait: true),
    // No MET: no compendium row is confirmable from this repo, and a number
    // borrowed from plain walking would be a stand-in. HR-based estimate applies.
    // No gait flag: poles change the arm swing the step counter relies on.
    ActivityFacts('Nordic walking', Track.distance, null, gps: true),
    ActivityFacts('Hiking', Track.distance, 6.0, gps: true, gait: true),
    // Compendium 17010, backpacking. One flat rate, so it reads the same for
    // a light pack and a heavy one: the pack weight is stored on the session
    // ([loadCarried]) and is not yet part of any estimate.
    ActivityFacts('Rucking', Track.distance, 7.0, gps: true, gait: true),
    ActivityFacts('Cycling', Track.distance, 8.0, gps: true),
    ActivityFacts('Indoor bike', Track.duration, 7.0),
    ActivityFacts('Rowing', Track.distance, 7.0),
    ActivityFacts('Swimming', Track.distance, 8.3),
    ActivityFacts('Elliptical', Track.duration, 5.0),
    ActivityFacts('Stair climber', Track.duration, 9.0),
    // Tracked by duration, not distance: a treadmill belt reports nothing to
    // this app and a wrist cannot measure indoor distance, so the session is
    // its heart rate and its clock.
    ActivityFacts('Treadmill', Track.duration, 8.3, gait: true),
    // The indoor ruck, split off the way Treadmill is from Running: no route,
    // so its distance is what the belt's display said ([distanceEntered]).
    ActivityFacts('Treadmill ruck', Track.duration, 7.0, gait: true),
    ActivityFacts('Jump rope', Track.interval, 12.3),
  ]),
  ActivityGroup('Strength', [
    ActivityFacts('Weight training', Track.sets, 6.0),
    ActivityFacts('Powerlifting', Track.sets, 6.0),
    ActivityFacts('Bodyweight', Track.sets, 4.5),
    ActivityFacts('Calisthenics', Track.sets, 5.0),
    ActivityFacts('Kettlebell', Track.interval, 8.0),
    ActivityFacts('CrossFit', Track.interval, 9.0),
    ActivityFacts('HIIT', Track.interval, 10.0),
    ActivityFacts('Circuit training', Track.interval, 7.5),
    ActivityFacts('Functional', Track.sets, 5.5),
  ]),
  ActivityGroup('Sports', [
    ActivityFacts('Football', Track.duration, 8.0),
    ActivityFacts('Soccer', Track.duration, 8.0),
    ActivityFacts('Basketball', Track.duration, 8.0),
    ActivityFacts('Cricket', Track.duration, 5.0),
    ActivityFacts('Tennis', Track.duration, 7.3),
    ActivityFacts('Badminton', Track.duration, 5.5),
    ActivityFacts('Table tennis', Track.duration, 4.0),
    ActivityFacts('Squash', Track.duration, 12.0),
    // No MET: the compendium has no padel row. Tennis doubles and paddleball
    // are different games, and borrowing either would be a stand-in. The
    // post-session estimate still works from heart rate.
    ActivityFacts('Padel', Track.duration, null),
    // No MET for the same reason: the 2011 compendium predates pickleball as
    // a listed activity, and paddleball or tennis doubles would be a guess.
    ActivityFacts('Pickleball', Track.duration, null),
    ActivityFacts('Volleyball', Track.duration, 6.0),
    ActivityFacts('Hockey', Track.duration, 8.0),
    ActivityFacts('Baseball', Track.duration, 5.0),
    ActivityFacts('Rugby', Track.duration, 8.3),
    ActivityFacts('Golf', Track.duration, 4.8),
    // Compendium 15092, "bowling, indoor, bowling alley". This row IS the
    // alley — that assumption is the choice being made here, not a fact about
    // what users do — because the alternative is two near-identical rows. The
    // bare 15090 "bowling" is 3.0, and neither number is the measured one.
    ActivityFacts('Bowling', Track.duration, 3.8),
    ActivityFacts('Boxing', Track.interval, 12.8),
    ActivityFacts('Martial arts', Track.duration, 10.3),
    ActivityFacts('Wrestling', Track.duration, 6.0),
    ActivityFacts('Climbing', Track.duration, 8.0),
  ]),
  ActivityGroup('Athletics', [
    ActivityFacts('Sprinting', Track.interval, 23.0),
    ActivityFacts('Track intervals', Track.interval, 11.8),
    ActivityFacts('Cross country', Track.distance, 9.0, gps: true, gait: true),
    ActivityFacts('Hurdles', Track.interval, 10.0),
    ActivityFacts('Long jump', Track.duration, 6.0),
    ActivityFacts('Shot put', Track.duration, 4.0),
    ActivityFacts('Javelin', Track.duration, 4.0),
    ActivityFacts('Pole vault', Track.duration, 6.0),
  ]),
  ActivityGroup('Outdoor', [
    ActivityFacts('Mountain biking', Track.distance, 8.5, gps: true),
    ActivityFacts('Kayaking', Track.distance, 5.0, gps: true),
    ActivityFacts('Surfing', Track.duration, 5.0),
    ActivityFacts('Paddleboard', Track.distance, 6.0, gps: true),
    ActivityFacts('Skiing', Track.distance, 7.0, gps: true),
    ActivityFacts('Snowboarding', Track.distance, 5.3, gps: true),
    ActivityFacts('Skating', Track.distance, 7.0, gps: true),
    // Compendium 15580, "skateboarding, general, moderate effort". Timed, not
    // a route: a park session goes nowhere, and cruising is the longboard rows.
    ActivityFacts('Skateboarding', Track.duration, 5.0),
    ActivityFacts('Horse riding', Track.duration, 5.5),
  ]),
  ActivityGroup('Mind & body', [
    ActivityFacts('Yoga', Track.stillness, 3.0),
    ActivityFacts('Pilates', Track.stillness, 3.8),
    ActivityFacts('Stretching', Track.stillness, 2.3),
    ActivityFacts('Mobility', Track.stillness, 3.0),
    ActivityFacts('Tai chi', Track.stillness, 3.0),
    ActivityFacts('Breathwork', Track.stillness, 1.5),
    ActivityFacts('Meditation', Track.stillness, 1.3),
  ]),
  ActivityGroup('Everyday', [
    ActivityFacts('Housework', Track.duration, 3.3),
    ActivityFacts('Gardening', Track.duration, 3.8),
    ActivityFacts('Dog walking', Track.distance, 3.0, gps: true, gait: true),
    ActivityFacts('Childcare', Track.duration, 3.0),
    ActivityFacts('DIY', Track.duration, 4.5),
    ActivityFacts('Shopping', Track.duration, 2.3),
    ActivityFacts('Stairs', Track.duration, 8.0),
  ]),
  ActivityGroup('Other', [
    // The catch-all: nothing in the catalogue matched, or hunting for the
    // match was not worth it. NO MET, and that is the whole design of the row
    // — see [ActivityFacts.met]. 02060 "health club exercise, general" was the
    // near miss, and it prices a gym session, which is not what this row
    // means. Tracked by duration because the clock and the heart-rate trace
    // are everything the app knows about a workout nobody named.
    ActivityFacts('General workout', Track.duration, null),
    ActivityFacts('Dancing', Track.duration, 7.8),
    // A normal entry with a real MET and a privacy default, exactly as Apple
    // Health carries it. Coyness here would be its own kind of judgement.
    ActivityFacts('Intimacy', Track.duration, 5.8, private: true),
    ActivityFacts('Physiotherapy', Track.duration, 3.0),
    ActivityFacts('Sauna', Track.stillness, 1.5),
    ActivityFacts('Cold plunge', Track.stillness, 2.0),
    // There is no 'Custom activity' row. It carried a MET of 4.0, which is not
    // in the compendium and could not be — the whole point of a custom entry
    // is that the app does not know what it is — and every session made with
    // it banked a specific-looking calorie figure derived from nothing about
    // what the user did, under one shared type key, with no name field
    // anywhere to say what it had been.
  ]),
];

final allActivities = List<ActivityFacts>.unmodifiable([
  for (final g in activityLibrary) ...g.items,
]);

final Map<String, ActivityFacts> _byKey = {
  for (final a in allActivities) a.typeKey: a,
};

/// Resolve a stored `sessions.type` (or a display name) back to its entry.
/// Null for a type this build does not know — the caller renders the row with
/// what it has rather than guessing an icon and a MET.
ActivityFacts? activityByName(String? type) =>
    type == null ? null : _byKey[type.toLowerCase().replaceAll(' ', '_')];

/// A session walked under a pack: a ruck by type, or any row holding a weight.
/// The VO2max estimate reads the split's speed as unloaded, so it is neither
/// banked, served nor counted for one.
bool sessionCarriedLoad(Map<String, dynamic> r) =>
    loadCarried.contains(activityByName(r['type'] as String?)?.name) ||
    ((r['load_kg'] as num?) ?? 0) > 0;

final quickStart = List<ActivityFacts>.unmodifiable([
  for (final key in const [
    'running', 'weight_training', 'cycling', 'walking', 'football', 'yoga',
  ])
    _byKey[key]!,
]);
