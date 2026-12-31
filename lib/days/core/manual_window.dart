/// Shortest window we accept. Below a minute the 1 Hz substrate cannot say
/// anything useful and the entry is almost certainly a mis-tap.
const int kMinManualWorkoutSec = 60;

/// Longest window we accept. This is TYPO PROTECTION (a wrong date turning a
/// 45-minute run into a 3-day session), not a physiological claim — 24 h still
/// admits a 100-mile ultra or an Ironman.
const int kMaxManualWorkoutSec = 24 * 60 * 60;

/// Why a proposed window was rejected. Ordered by check sequence.
enum ManualWindowError {
  /// end <= start — a zero or negative-length session.
  endNotAfterStart,

  /// Shorter than [kMinManualWorkoutSec].
  tooShort,

  /// Longer than [kMaxManualWorkoutSec].
  tooLong,

  /// The window ends after "now". We never accept a session from the future.
  inFuture,

  /// The window intersects one already in the log. Overlap would double-count
  /// the same minutes and confuse `savedSpans` auto-detect exclusion.
  overlapsExisting,

  /// Retiming a scored session whose new window has no 1 Hz heart rate left
  /// behind it (pruned past retention, or never on the band — a WHOOP import).
  /// The rescore would come back empty and the replace-write would blank the
  /// banked strain, calories, HR, zones and trace with nothing to rebuild
  /// them from, so the edit is refused instead.
  scoreNotRecomputable,
}

extension ManualWindowErrorMessage on ManualWindowError {
  /// User-facing copy. Plain, specific, no jargon.
  String get message => switch (this) {
        ManualWindowError.endNotAfterStart =>
          'The end time has to be after the start time.',
        ManualWindowError.tooShort => 'A workout has to be at least a minute.',
        ManualWindowError.tooLong => "That's longer than 24 hours — check the date.",
        ManualWindowError.inFuture => "That window hasn't happened yet.",
        ManualWindowError.overlapsExisting =>
          'That overlaps a workout already in your log.',
        ManualWindowError.scoreNotRecomputable =>
          "The heart rate behind this workout is no longer stored, so moving "
              "its times would erase its strain and calories.",
      };
}

/// Thrown by the repo when a proposed window fails [validateManualWindow].
///
/// The form validates as you type, but the form is not the only caller and its
/// overlap snapshot can be stale by the time you hit save — so the write path
/// checks again and refuses rather than trusting the UI.
class ManualWindowException implements Exception {
  final ManualWindowError error;
  const ManualWindowException(this.error);
  @override
  String toString() => 'ManualWindowException: ${error.message}';
}

/// A `[startSec, endSec]` span of a session already saved — used to reject an
/// overlapping entry. `id` lets an EDIT skip its own row.
class SessionSpan {
  final String id;
  final int startSec;
  final int endSec;
  const SessionSpan(this.id, this.startSec, this.endSec);
}

/// Validate a user-proposed window. Returns null when it is acceptable.
///
/// [editingId] is the row being retimed, if any — its own span is excluded
/// from the overlap check so a session never collides with itself.
///
/// A saved row with a null/absent `end_ts` (a still-running or stranded
/// `status='live'` row) is passed in by the caller with its end synthesized
/// as "now" so it still overlap-checks; a literal `endSec <= startSec` span
/// is treated as unusable and skipped.
ManualWindowError? validateManualWindow({
  required int startSec,
  required int endSec,
  required int nowSec,
  List<SessionSpan> existing = const [],
  String? editingId,
}) {
  if (endSec <= startSec) return ManualWindowError.endNotAfterStart;
  final dur = endSec - startSec;
  if (dur < kMinManualWorkoutSec) return ManualWindowError.tooShort;
  if (dur > kMaxManualWorkoutSec) return ManualWindowError.tooLong;
  if (endSec > nowSec) return ManualWindowError.inFuture;
  for (final s in existing) {
    if (s.id == editingId) continue;
    if (s.endSec <= s.startSec) continue; // stranded/live row — nothing to test
    // Half-open intersection: touching end-to-start is fine (back-to-back
    // sessions are legitimate), genuine overlap is not.
    if (startSec < s.endSec && s.startSec < endSec) {
      return ManualWindowError.overlapsExisting;
    }
  }
  return null;
}

/// `sessions.source` of a session scored from an imported workout's window.
/// The import came from the health store and the original is still there, so
/// writing this one as well would list the same workout twice.
const String kScoredImportSessionSource = 'scored_import';
