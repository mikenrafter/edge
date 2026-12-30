// Presentation for the activity catalogue, plus the exercise picker data.

import 'package:flutter/widgets.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../days/core/activity_catalogue.dart' as facts;
import '../../l10n/app_localizations.dart';
import '../theme.dart';

export '../../days/core/activity_catalogue.dart'
    show Track, loadCarried, distanceEntered;

part 'wger_exercises.g.dart';

class Activity extends facts.ActivityFacts {
  final IconData icon;
  final Color color;

  const Activity(super.name, this.icon, this.color, super.track, super.met,
      {super.gps, super.private, super.gait});

  factory Activity._from(facts.ActivityFacts row) {
    final (icon, color) = _styles[row.name]!;
    return Activity(row.name, icon, color, row.track, row.met,
        gps: row.gps, private: row.private, gait: row.gait);
  }

  /// Localized display only; stored names and keys remain unchanged.
  String displayName(BuildContext c) => localizedName(AppLocalizations.of(c));

  String localizedName(AppLocalizations? l) => catalogueName(l, name);
}

class ActGroup {
  final String name;
  final IconData icon;
  final List<Activity> items;
  const ActGroup(this.name, this.icon, this.items);

  String displayName(BuildContext c) => localizedName(AppLocalizations.of(c));

  String localizedName(AppLocalizations? l) => catalogueName(l, name);
}

String catalogueName(AppLocalizations? l, String name) =>
    l?.activityCatalogueName(
      'k${name.toLowerCase().replaceAll(RegExp('[^a-z0-9]'), '')}',
      name,
    ) ??
    name;

const _groupIcons = {
  'Cardio': LucideIcons.heartPulse,
  'Strength': LucideIcons.dumbbell,
  'Sports': LucideIcons.trophy,
  'Athletics': LucideIcons.medal,
  'Outdoor': LucideIcons.trees,
  'Mind & body': LucideIcons.leaf,
  'Everyday': LucideIcons.house,
  'Other': LucideIcons.ellipsis,
};

const _styles = {
  'Running': (LucideIcons.footprints, C.green),
  'Trail running': (LucideIcons.mountain, C.green),
  'Walking': (LucideIcons.footprints, C.teal),
  'Nordic walking': (LucideIcons.footprints, C.teal),
  'Hiking': (LucideIcons.mountainSnow, C.green),
  'Rucking': (LucideIcons.backpack, C.green),
  'Cycling': (LucideIcons.bike, C.blue),
  'Indoor bike': (LucideIcons.bike, C.blue),
  'Rowing': (LucideIcons.sailboat, C.teal),
  'Swimming': (LucideIcons.waves, C.blue),
  'Elliptical': (LucideIcons.activity, C.purple),
  'Stair climber': (LucideIcons.trendingUp, C.orange),
  'Treadmill': (LucideIcons.footprints, C.green),
  'Treadmill ruck': (LucideIcons.backpack, C.green),
  'Jump rope': (LucideIcons.circleDashed, C.red),
  'Weight training': (LucideIcons.dumbbell, C.purple),
  'Powerlifting': (LucideIcons.dumbbell, C.purple),
  'Bodyweight': (LucideIcons.personStanding, C.purple),
  'Calisthenics': (LucideIcons.personStanding, C.purple),
  'Kettlebell': (LucideIcons.dumbbell, C.orange),
  'CrossFit': (LucideIcons.flame, C.red),
  'HIIT': (LucideIcons.zap, C.red),
  'Circuit training': (LucideIcons.repeat2, C.orange),
  'Functional': (LucideIcons.boxes, C.purple),
  'Football': (LucideIcons.volleyball, C.green),
  'Soccer': (LucideIcons.volleyball, C.green),
  'Basketball': (LucideIcons.volleyball, C.orange),
  'Cricket': (LucideIcons.target, C.green),
  'Tennis': (LucideIcons.volleyball, C.yellow),
  'Badminton': (LucideIcons.volleyball, C.teal),
  'Table tennis': (LucideIcons.volleyball, C.blue),
  'Squash': (LucideIcons.volleyball, C.red),
  'Padel': (LucideIcons.volleyball, C.yellow),
  'Pickleball': (LucideIcons.volleyball, C.green),
  'Volleyball': (LucideIcons.volleyball, C.orange),
  'Hockey': (LucideIcons.target, C.blue),
  'Baseball': (LucideIcons.target, C.red),
  'Rugby': (LucideIcons.volleyball, C.green),
  'Golf': (LucideIcons.flag, C.green),
  'Bowling': (LucideIcons.circleDot, C.indigo),
  'Boxing': (LucideIcons.hand, C.red),
  'Martial arts': (LucideIcons.hand, C.red),
  'Wrestling': (LucideIcons.users, C.orange),
  'Climbing': (LucideIcons.mountain, C.orange),
  'Sprinting': (LucideIcons.zap, C.red),
  'Track intervals': (LucideIcons.timer, C.red),
  'Cross country': (LucideIcons.mountain, C.green),
  'Hurdles': (LucideIcons.zap, C.orange),
  'Long jump': (LucideIcons.moveUpRight, C.orange),
  'Shot put': (LucideIcons.circle, C.purple),
  'Javelin': (LucideIcons.moveUpRight, C.purple),
  'Pole vault': (LucideIcons.moveUp, C.orange),
  'Mountain biking': (LucideIcons.bike, C.green),
  'Kayaking': (LucideIcons.sailboat, C.blue),
  'Surfing': (LucideIcons.waves, C.blue),
  'Paddleboard': (LucideIcons.sailboat, C.teal),
  'Skiing': (LucideIcons.snowflake, C.blue),
  'Snowboarding': (LucideIcons.snowflake, C.indigo),
  'Skating': (LucideIcons.circleDashed, C.purple),
  'Skateboarding': (LucideIcons.circleDashed, C.orange),
  'Horse riding': (LucideIcons.rabbit, C.orange),
  'Yoga': (LucideIcons.personStanding, C.teal),
  'Pilates': (LucideIcons.personStanding, C.teal),
  'Stretching': (LucideIcons.personStanding, C.green),
  'Mobility': (LucideIcons.personStanding, C.green),
  'Tai chi': (LucideIcons.wind, C.teal),
  'Breathwork': (LucideIcons.wind, C.teal),
  'Meditation': (LucideIcons.brain, C.purple),
  'Housework': (LucideIcons.house, C.n500),
  'Gardening': (LucideIcons.sprout, C.green),
  'Dog walking': (LucideIcons.dog, C.teal),
  'Childcare': (LucideIcons.baby, C.pink),
  'DIY': (LucideIcons.hammer, C.orange),
  'Shopping': (LucideIcons.shoppingBag, C.n500),
  'Stairs': (LucideIcons.trendingUp, C.orange),
  'General workout': (LucideIcons.activity, C.purple),
  'Dancing': (LucideIcons.music, C.pink),
  'Intimacy': (LucideIcons.heart, C.pink),
  'Physiotherapy': (LucideIcons.stethoscope, C.blue),
  'Sauna': (LucideIcons.thermometer, C.orange),
  'Cold plunge': (LucideIcons.snowflake, C.blue),
};

final _activities = {
  for (final row in facts.allActivities) row: Activity._from(row),
};

final activityLibrary = List<ActGroup>.unmodifiable([
  for (final group in facts.activityLibrary)
    ActGroup(group.name, _groupIcons[group.name]!,
        List<Activity>.unmodifiable(group.items.map((row) => _activities[row]!))),
]);

final allActivities = _activities.values.toList();

final quickStart = List<Activity>.unmodifiable(
    facts.quickStart.map((row) => _activities[row]!));

Activity? activityByName(String? type) =>
    _activities[facts.activityByName(type)];

/// What the app has to say about a calorie figure, in one place because it was
/// said in four and drifted: one site kept quoting a "±15%" error bar that no
/// estimator computes, long after the others dropped it.
const kCalorieWhy = 'MET value × your weight, refined by heart rate — or '
    'heart rate alone, for an activity that carries no MET.';

/// TS-03 — what every zone chart in the app has to admit about its own edges.
///
/// The five bands are percentages of a ceiling nobody measured on this user:
/// `estimatedMaxHr(age, family)`, Tanaka's age line for the strap that recorded
/// it. At 30 that is 187 and a real ceiling can sit 20 bpm either side of it,
/// so every boundary drawn off it moves with it. Saying that on the chart is a
/// materially different claim from printing five confident bpm ranges, and it
/// is the claim we can actually support.
///
/// One string because two screens draw a full zone chart (the session summary
/// and the day-strain detail) and it has to say the same thing on both. The
/// compact bar on a history row does not carry it — that row taps straight
/// through to the summary, which does.
///
/// Never "fat burning zone", never "aerobic threshold": these are convention
/// edges on a guessed ceiling, not measurements of anything metabolic.
/// NOT "your age and your strap": [estimatedMaxHr] takes `deviceFamily` and
/// DELIBERATELY IGNORES IT (hr_max.dart) — Tanaka is a population regression on
/// age alone, and swapping the strap does not move it by one bpm. The sentence
/// named an input that provably has no effect on the number it describes.
const kZonesWhy = 'Zone edges are percentages of a maximum heart rate '
    'estimated from your age — not one measured on you.';

/// English, non-localized fallback/test seam — see [zonesWhyFootnote] and
/// [zonesWhy] for the localized callers actually used by the UI.
String zonesWhyFootnote([AppLocalizations? l]) => l?.catalogueZonesWhy ?? kZonesWhy;

/// THE sentence a zone chart carries, for the anchors THAT chart was banded on.
///
/// [source] is the set's own stamp (`karvonen` · `observed` · `tanaka`) and
/// [maxHr] the ceiling it is 100 % of. One function because the day-strain
/// detail and a session's summary card draw the same bands off the same
/// `trainingZones` set, and only one of them was reading the stamp: the summary
/// hard-coded [kZonesWhy] and so told a user whose zones were banded on a
/// MEASURED ceiling that they came from their age. A card that reports 13
/// minutes above a boundary its own footnote misattributes is unanswerable —
/// there is no number on screen to check it against.
///
/// [kZonesWhy] (via [zonesWhyFootnote]) is the fallback rather than a fourth
/// branch: an unknown stamp and a measured stamp with no ceiling to name are
/// both "we cannot say this was measured on you", which is what the estimate
/// sentence already says. [l] is optional so the non-UI test seam
/// (`hr_ceiling_zones_test.dart`) can call this with the plain English copy.
String zonesWhy(String? source, num? maxHr, [AppLocalizations? l]) => source ==
        'manual'
    // Typed-in bpm edges: no ceiling and no age behind them (the 220 stamped
    // as maxHr is a placeholder), so neither sentence below applies.
    ? l?.activityZonesAnchorManual ??
        'Set by you, not computed — these five thresholds override whatever '
            'your age or a measured ceiling would have given you.'
    : maxHr == null
    ? zonesWhyFootnote(l)
    : switch (source) {
        'karvonen' =>
          l?.dayStrainZoneFootnoteKarvonen(maxHr.round()) ??
              'Zone edges span the gap between your measured resting heart rate '
                  'and the highest we have seen (${maxHr.round()} bpm). Both '
                  'measured on you.',
        'observed' =>
          l?.dayStrainZoneFootnoteObserved(maxHr.round()) ??
              'Zone edges are percentages of the highest heart rate we have seen '
                  '(${maxHr.round()} bpm) — measured, not estimated.',
        _ => zonesWhyFootnote(l),
      };

// ── EXERCISES ──────────────────────────────────────────────────────────────
// The strength catalogue. The hand-written list keeps the strength_set keys
// already in use; the generated tail is a wger snapshot (see
// tool/update_wger_exercises.dart).

class ExerciseCredit {
  final String licenseName;
  final String licenseUrl;
  final String author;

  const ExerciseCredit(this.licenseName, this.licenseUrl, this.author);
}

class ExerciseDef {
  final String key;
  final String label;
  final List<String> primaryMuscles;
  final List<String> secondaryMuscles;
  final String category;
  final List<String> equipment;
  final List<String> aliases;

  /// Upstream translations for wger rows, hand-written for the core lifts;
  /// missing falls back to [label].
  final Map<String, String> localizedLabels;

  /// The plate/dumbbell increment this lift is normally loaded in, kg. A
  /// barbell moves in 2.5, a dumbbell in 2 — a single global step is what
  /// makes every strength app feel like a spreadsheet.
  final double step;

  /// wger rows only. Base data and each translation carry their own credit.
  final String? sourceId;
  final String? sourceUpdatedAt;
  final List<ExerciseCredit> sourceCredits;

  /// Done with the body as the load. With no history to seed from, the set
  /// starts as bodyweight instead of inheriting the last lift's kilos.
  final bool bodyweight;

  const ExerciseDef(
    this.key,
    this.label,
    this.primaryMuscles, {
    this.secondaryMuscles = const [],
    this.category = '',
    this.equipment = const [],
    this.aliases = const [],
    this.localizedLabels = const {},
    this.step = 2.5,
    this.sourceId,
    this.sourceUpdatedAt,
    this.sourceCredits = const [],
    this.bodyweight = false,
  });

  bool get fromWger => sourceId != null;

  /// The upstream record with its authors and licenses.
  String? get sourceUrl => sourceId == null
      ? null
      : 'https://wger.de/api/v2/exerciseinfo/?uuid=$sourceId';

  /// Russian and Italian name every exercise in their ARB, because wger has
  /// few or unreliable translations for them. Other languages read
  /// [localizedLabels]: wger's labels for wger exercises, and hand-written
  /// ones for the built-in lifts.
  String labelFor(String languageCode) {
    final arb = _arbExerciseLocalizations[languageCode];
    return arb != null
        ? arb.exerciseCatalogueName(
            'k${key.replaceAll(RegExp('[^A-Za-z0-9_]'), '')}',
            label,
          )
        : localizedLabels[languageCode] ?? label;
  }

  bool matches(String query, String languageCode) {
    final q = searchFold(query.trim());
    if (q.isEmpty) return true;
    return <String>{
      labelFor(languageCode),
      label,
      ...localizedLabels.values,
      ...aliases,
      ...primaryMuscles,
      ...secondaryMuscles,
      ...equipment,
      category,
    }.any((v) => searchFold(v).contains(q));
  }
}

const _searchFoldMap = {
  'à': 'a', 'á': 'a', 'â': 'a', 'ã': 'a', 'ä': 'a', 'å': 'a', 'ā': 'a',
  'ç': 'c', 'è': 'e', 'é': 'e', 'ê': 'e', 'ë': 'e', 'ē': 'e',
  'ì': 'i', 'í': 'i', 'î': 'i', 'ï': 'i', 'ī': 'i', 'ñ': 'n',
  'ò': 'o', 'ó': 'o', 'ô': 'o', 'õ': 'o', 'ö': 'o', 'ø': 'o', 'ō': 'o',
  'ù': 'u', 'ú': 'u', 'û': 'u', 'ü': 'u', 'ū': 'u', 'ý': 'y', 'ÿ': 'y',
  'ß': 'ss', 'œ': 'oe', 'æ': 'ae',
  // Typographic apostrophes, so "dell'anca" finds "dell’anca".
  '\u2019': "'", '\u2018': "'",
};

/// Lowercases [s] and drops Latin accents, so a search typed without them
/// ("elevacao", "souleve") still finds "Elevação" or "Soulevé". Fold both
/// the query and the text it is compared with. Accents typed as a separate
/// combining mark (U+0300 to U+036F, such as "e" followed by U+0301) are
/// dropped too, so
/// decomposed and precomposed text fold the same way.
String searchFold(String s) {
  final lower = s.toLowerCase();
  final out = StringBuffer();
  for (final r in lower.runes) {
    if (r >= 0x300 && r <= 0x36F) continue;
    final ch = String.fromCharCode(r);
    out.write(_searchFoldMap[ch] ?? ch);
  }
  return out.toString();
}

final _arbExerciseLocalizations = {
  'ru': lookupAppLocalizations(const Locale('ru')),
  'it': lookupAppLocalizations(const Locale('it')),
};

const _edgeExerciseLibrary = <ExerciseDef>[
  ExerciseDef(
    'bench_press',
    'Bench press',
    ['chest', 'triceps', 'shoulders'],
    category: 'Chest',
    equipment: ['Barbell', 'Bench'],
    localizedLabels: {
      'de': 'Bankdrücken',
      'es': 'Press de banca',
      'fr': 'Développé couché',
      'it': 'Panca piana',

      'pt': 'Supino reto',
    },
  ),
  ExerciseDef(
    'incline_db_press',
    'Incline DB press',
    ['chest', 'shoulders', 'triceps'],
    category: 'Chest',
    equipment: ['Dumbbell', 'Incline bench'],
    aliases: ['incline dumbbell press'],
    step: 2,
    localizedLabels: {
      'de': 'Schrägbankdrücken mit Kurzhanteln',
      'es': 'Press inclinado con mancuernas',
      'fr': 'Développé incliné haltères',
      'it': 'Panca inclinata con manubri',

      'pt': 'Supino inclinado com halteres',
    },
  ),
  ExerciseDef(
    'cable_fly',
    'Cable fly',
    ['chest', 'shoulders'],
    category: 'Chest',
    equipment: ['Cable machine'],
    localizedLabels: {
      'de': 'Fliegende am Kabelzug',
      'es': 'Aperturas en polea',
      'fr': 'Écarté à la poulie',
      'it': 'Croci ai cavi',

      'pt': 'Crucifixo no cabo',
    },
  ),
  ExerciseDef(
    'push_up',
    'Push-up',
    ['chest', 'triceps', 'shoulders'],
    category: 'Chest',
    equipment: ['none (bodyweight exercise)'],
    aliases: ['push up', 'push-ups', 'press-up'],
    localizedLabels: {
      'de': 'Liegestütz',
      'es': 'Flexión',
      'fr': 'Pompe',
      'it': 'Piegamenti',
      'pt': 'Flexão de braço',
    },
    bodyweight: true,
  ),
  ExerciseDef(
    'overhead_press',
    'Overhead press',
    ['shoulders', 'triceps', 'core'],
    category: 'Shoulders',
    equipment: ['Barbell'],
    aliases: ['OHP'],
    localizedLabels: {
      'de': 'Schulterdrücken',
      'es': 'Press militar',
      'fr': 'Développé militaire',
      'it': 'Lento avanti',

      'pt': 'Desenvolvimento militar',
    },
  ),
  ExerciseDef(
    'triceps_pushdown',
    'Triceps pushdown',
    ['triceps'],
    category: 'Arms',
    equipment: ['Cable machine'],
    localizedLabels: {
      'de': 'Trizepsdrücken am Kabel',
      'es': 'Extensión de tríceps en polea',
      'fr': 'Extension des triceps à la poulie',
      'it': 'Pushdown per tricipiti ai cavi',

      'pt': 'Tríceps na polia',
    },
  ),
  ExerciseDef(
    'overhead_extension',
    'Overhead extension',
    ['triceps'],
    category: 'Arms',
    aliases: ['overhead triceps extension'],
    localizedLabels: {
      'de': 'Trizepsstrecken über Kopf',
      'es': 'Extensión de tríceps sobre la cabeza',
      'fr': 'Extension des triceps au-dessus de la tête',
      'it': 'Estensioni per tricipiti sopra la testa',

      'pt': 'Tríceps francês',
    },
  ),
  ExerciseDef(
    'barbell_row',
    'Barbell row',
    ['back', 'biceps', 'core'],
    category: 'Back',
    equipment: ['Barbell'],
    localizedLabels: {
      'de': 'Langhantelrudern',
      'es': 'Remo con barra',
      'fr': 'Rowing barre',
      'it': 'Rematore con bilanciere',

      'pt': 'Remada curvada com barra',
    },
  ),
  ExerciseDef(
    'lat_pulldown',
    'Lat pulldown',
    ['back', 'biceps'],
    category: 'Back',
    equipment: ['Cable machine'],
    localizedLabels: {
      'de': 'Latziehen',
      'es': 'Jalón al pecho',
      'fr': 'Tirage vertical',
      'it': 'Lat machine',

      'pt': 'Puxada frontal',
    },
  ),
  ExerciseDef(
    'pull_up',
    'Pull-up',
    ['back', 'biceps', 'core'],
    category: 'Back',
    equipment: ['Pull-up bar'],
    aliases: ['pull up', 'pull-ups'],
    localizedLabels: {
      'de': 'Klimmzug',
      'es': 'Dominada',
      'fr': 'Traction',
      'it': 'Trazioni alla sbarra',
      'pt': 'Barra fixa',
    },
    bodyweight: true,
  ),
  ExerciseDef(
    'barbell_curl',
    'Barbell curl',
    ['biceps'],
    category: 'Arms',
    equipment: ['Barbell'],
    localizedLabels: {
      'de': 'Langhantelcurl',
      'es': 'Curl con barra',
      'fr': 'Curl barre',
      'it': 'Curl con bilanciere',

      'pt': 'Rosca direta com barra',
    },
  ),
  ExerciseDef(
    'back_squat',
    'Back squat',
    ['legs', 'glutes', 'core'],
    category: 'Legs',
    equipment: ['Barbell'],
    localizedLabels: {
      'de': 'Kniebeuge',
      'es': 'Sentadilla trasera',
      'fr': 'Squat arrière',
      'it': 'Squat con bilanciere',

      'pt': 'Agachamento livre',
    },
  ),
  ExerciseDef(
    'front_squat',
    'Front squat',
    ['legs', 'glutes', 'core'],
    category: 'Legs',
    equipment: ['Barbell'],
    localizedLabels: {
      'de': 'Frontkniebeuge',
      'es': 'Sentadilla frontal',
      'fr': 'Squat avant',
      'it': 'Front squat',

      'pt': 'Agachamento frontal',
    },
  ),
  ExerciseDef(
    'deadlift',
    'Deadlift',
    ['back', 'legs', 'glutes', 'core'],
    category: 'Back',
    equipment: ['Barbell'],
    localizedLabels: {
      'de': 'Kreuzheben',
      'es': 'Peso muerto',
      'fr': 'Soulevé de terre',
      'it': 'Stacco da terra',

      'pt': 'Levantamento terra',
    },
  ),
  ExerciseDef(
    'romanian_deadlift',
    'Romanian deadlift',
    ['glutes', 'legs', 'back'],
    category: 'Legs',
    equipment: ['Barbell'],
    aliases: ['RDL'],
    localizedLabels: {
      'de': 'Rumänisches Kreuzheben',
      'es': 'Peso muerto rumano',
      'fr': 'Soulevé de terre roumain',
      'it': 'Stacco rumeno',

      'pt': 'Levantamento terra romeno',
    },
  ),
  ExerciseDef(
    'hip_thrust',
    'Hip thrust',
    ['glutes', 'legs'],
    category: 'Legs',
    localizedLabels: {
      'de': 'Hip Thrust',
      'es': 'Empuje de cadera',
      'fr': 'Hip thrust',
      'it': 'Hip thrust',

      'pt': 'Elevação pélvica',
    },
  ),
  ExerciseDef(
    'leg_press',
    'Leg press',
    ['legs', 'glutes'],
    category: 'Legs',
    localizedLabels: {
      'de': 'Beinpresse',
      'es': 'Prensa de piernas',
      'fr': 'Presse à cuisses',
      'it': 'Leg press',

      'pt': 'Leg press',
    },
  ),
  ExerciseDef(
    'plank',
    'Plank',
    ['core'],
    category: 'Abs',
    equipment: ['none (bodyweight exercise)'],
    step: 0,
    localizedLabels: {
      'de': 'Unterarmstütz',
      'es': 'Plancha',
      'fr': 'Gainage',
      'it': 'Plank',
      'pt': 'Prancha',
    },
    bodyweight: true,
  ),
  ExerciseDef(
    'hanging_leg_raise',
    'Hanging leg raise',
    ['core'],
    category: 'Abs',
    equipment: ['Pull-up bar'],
    step: 0,
    localizedLabels: {
      'de': 'Hängendes Beinheben',
      'es': 'Elevación de piernas colgado',
      'fr': 'Relevé de jambes suspendu',
      'it': 'Sollevamento gambe alla sbarra',

      'pt': 'Elevação de pernas na barra',
    },
    bodyweight: true,
  ),
];

const exerciseLibrary = <ExerciseDef>[
  ..._edgeExerciseLibrary,
  ..._wgerExerciseLibrary,
];

final coreExerciseCount = _edgeExerciseLibrary.length;
final wgerExerciseCount = _wgerExerciseLibrary.length;

final Map<String, ExerciseDef> _exercisesByKey = {
  for (final e in exerciseLibrary) e.key: e,
};

ExerciseDef? exerciseByKey(String key) => _exercisesByKey[key];
