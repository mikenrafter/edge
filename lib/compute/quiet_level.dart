import 'derivation_engine.dart' as engine;

/// Keep the existing call surface for live workouts. A re-export would
/// expose the derivation engine through the workout controller's import.
const personalQuietLevelBefore = engine.personalQuietLevelBefore;
