/// A raw import can stop after committing some days. A reset or a
/// failure before any progress leaves no result to report.
sealed class ImportResult {
  const ImportResult(this.days);

  final int days;
}

final class ImportCompleted extends ImportResult {
  const ImportCompleted(super.days);
}

final class ImportStopped extends ImportResult {
  const ImportStopped(
    super.days, {
    required this.cause,
    required this.skippedDays,
    required this.lateRows,
    required this.strandedDays,
    required this.corruptTables,
  });

  final Object cause;
  final int skippedDays;
  final int lateRows;
  final int strandedDays;
  final Set<String> corruptTables;
}
