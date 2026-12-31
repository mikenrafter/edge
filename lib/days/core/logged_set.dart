/// One logged set. `loadKg` is nullable and that is load-bearing: a bodyweight
/// pull-up stored as 0 kg makes session volume report zero for a real session
/// (UI_WIRING §5.4).
class LoggedSet {
  final String exerciseKey;

  /// 0 for a hold, which has seconds instead ([holdSec]).
  final int reps;
  final double? loadKg;
  final int? rpe;
  final int? restSec;
  final int? holdSec;
  final String note;
  final DateTime at;

  const LoggedSet(this.exerciseKey, this.reps,
      {this.loadKg,
      this.rpe,
      this.restSec,
      this.holdSec,
      this.note = '',
      required this.at});

  LoggedSet copyWith({
    String? exerciseKey,
    int? reps,
    double? loadKg,
    bool clearLoadKg = false,
    int? rpe,
    bool clearRpe = false,
    int? restSec,
    int? holdSec,
    String? note,
    DateTime? at,
  }) =>
      LoggedSet(
        exerciseKey ?? this.exerciseKey,
        reps ?? this.reps,
        loadKg: clearLoadKg ? null : (loadKg ?? this.loadKg),
        rpe: clearRpe ? null : (rpe ?? this.rpe),
        restSec: restSec ?? this.restSec,
        holdSec: holdSec ?? this.holdSec,
        note: note ?? this.note,
        at: at ?? this.at,
      );

  bool get isHold => (holdSec ?? 0) > 0;

  /// Volume for this set, or null when the load was never recorded or the set
  /// is a hold: a time has no reps to multiply.
  double? get volume => loadKg == null || isHold ? null : loadKg! * reps;
}

/// Convert logged strength sets to database rows for storage.
List<Map<String, Object?>> strengthSetsToRows(List<LoggedSet> sets) {
  final perExercise = <String, int>{};
  return [
    for (final s in sets)
      {
        'exercise_key': s.exerciseKey,
        'set_index':
            perExercise[s.exerciseKey] = (perExercise[s.exerciseKey] ?? 0) + 1,
        'reps': s.isHold ? null : s.reps,
        'load_kg': s.loadKg,
        'rpe': s.rpe,
        'rest_sec': s.restSec,
        'hold_sec': s.holdSec,
        'note': s.note,
        'at_ts': s.at.millisecondsSinceEpoch ~/ 1000,
      },
  ];
}
