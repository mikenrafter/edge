// How far a running derive pass has got, for screens that show it (the import
// screen's "recalculating" stage). Pure data. DeriveCoordinator.deriveProgress
// carries it; null whenever no pass runs.

/// What asked for a pass. The header labels a pass by it (SIGNED-OFF m397) and
/// shows nothing for [background]: the scheduler's light and heavy passes, the
/// charging sweep and the baseline rescan are not the user's business [m385].
enum PassOrigin { sync, manual, import, userEdit, background }

class DeriveProgress {
  /// Days finished so far and days the pass covers; null until the pass has
  /// said how many.
  final int? dayIndex, dayTotal;

  /// Label of the last finished day.
  final String? day;

  /// The pass is queued behind something else and has not started.
  final bool waiting;

  /// The daily results are stored; the cross-day rollup is running.
  final bool crossDay;

  /// Who asked. Never [PassOrigin.background]: those passes publish nothing.
  final PassOrigin origin;

  const DeriveProgress({
    required this.origin,
    this.dayIndex,
    this.dayTotal,
    this.day,
    this.waiting = false,
    this.crossDay = false,
  });
}

/// The ordinal shown while a pass runs. The engine publishes finished days.
int? calculationDayInProgress(int? done, int? total) {
  if (done == null || total == null || total <= 0) return null;
  return (done + 1).clamp(1, total);
}
