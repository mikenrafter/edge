import '../data/db.dart';
import '../store/core/small_stores.dart';
import '../store/store.dart' show StoreGate;
import 'core/journal_days.dart';

/// Owns journal edits across repository instances and corrected CSV imports.
/// StoreGate serializes them with reset and restore on the existing writer.
final class JournalDayStore implements JournalDays {
  final _gate = StoreGate();

  @override
  Future<Step> edit(String dayId, JournalChange change) =>
      capture()(dayId, change);

  @override
  JournalEdit capture() {
    final generation = LocalDb.generationForWrite;
    return (dayId, change) {
      if (!isJournalDayId(dayId)) {
        return Future.value(StepFailed(ArgumentError('Invalid journal day')));
      }
      return _gate.step((tx) => LocalDb.editJournalIn(tx, dayId, (stored) {
        final next = change(stored ?? JournalDay(dayId, const [], ''));
        if (next.dayId != dayId) throw ArgumentError('Journal day changed');
        // Explicitly saving an absent day still creates an empty stamped row.
        // Replaying an existing edit must keep its bytes and restore priority.
        return stored != null && stored.sameContent(next) ? null : next;
      }), generation: generation);
    };
  }
}
