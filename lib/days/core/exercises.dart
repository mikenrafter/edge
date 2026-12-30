// Strength exercise definitions and lookup by stored strength_set key.

part 'wger_exercises.g.dart';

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
}

const edgeExerciseLibrary = <ExerciseDef>[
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

// The picker shows built-ins first. Their original keys and the generated
// wger UUIDs also identify exercises in saved workouts and CSV exports.
const exerciseLibrary = <ExerciseDef>[
  ...edgeExerciseLibrary,
  ..._wgerExerciseLibrary,
];

final coreExerciseCount = edgeExerciseLibrary.length;
final wgerExerciseCount = _wgerExerciseLibrary.length;

final Map<String, ExerciseDef> _exercisesByKey = {
  for (final e in exerciseLibrary) e.key: e,
};

ExerciseDef? exerciseByKey(String key) => _exercisesByKey[key];
