import '../../store/core/small_stores.dart';

/// A local calendar label shared by the writer and spreadsheet validation.
bool isJournalDayId(String value) {
  if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value)) return false;
  final y = int.parse(value.substring(0, 4));
  final m = int.parse(value.substring(5, 7));
  final d = int.parse(value.substring(8));
  final day = DateTime(y, m, d);
  return day.year == y && day.month == m && day.day == d;
}

/// The stored note and draft both changed since the editor loaded them.
final class JournalConflict implements Exception {
  const JournalConflict();
}

/// One day's text. Numeric fields have their own dates and write queue.
final class JournalDay {
  // Two legacy taps in one minute have the same tag. Their order and count
  // must survive reads, note edits and explicit whole-day replacements.
  JournalDay(this.dayId, Iterable<String> tags, this.note)
      : tags = List.unmodifiable(tags);

  final String dayId;
  final List<String> tags;
  final String note;

  bool sameContent(JournalDay other) {
    if (note != other.note || tags.length != other.tags.length) return false;
    for (var i = 0; i < tags.length; i++) {
      if (tags[i] != other.tags[i]) return false;
    }
    return true;
  }

  /// Apply only the fields edited since [loaded] to this freshly read day.
  JournalDay applyDraft(JournalDay loaded, JournalDay draft) {
    if (loaded.dayId != dayId || draft.dayId != dayId) {
      throw ArgumentError('Journal day changed');
    }
    final removed = loaded.tags.toSet().difference(draft.tags.toSet());
    final added = draft.tags.toSet().difference(loaded.tags.toSet());
    return JournalDay(dayId, [
      ...tags.where((tag) => !removed.contains(tag)),
      for (final tag in added)
        if (!tags.contains(tag)) tag,
    ], _mergeNote(loaded.note, draft.note));
  }

  String _mergeNote(String loaded, String draft) {
    if (draft == loaded || draft == note) return note;
    if (note == loaded) return draft;
    if (!note.startsWith(loaded) || !draft.startsWith(loaded)) {
      throw const JournalConflict();
    }
    final suffix = draft.substring(loaded.length);
    if (note.substring(loaded.length).endsWith(suffix)) return note;
    return note + suffix;
  }
}

typedef JournalChange = JournalDay Function(JournalDay);
typedef JournalEdit = Future<Step> Function(String dayId, JournalChange change);

abstract interface class JournalDays {
  /// Read the current day, transform once synchronously and commit atomically.
  Future<Step> edit(String dayId, JournalChange change);

  /// Bind before loading a draft or parsing a file. A replacement store must
  /// refuse the old input, even if the operation starts after the replacement.
  JournalEdit capture();
}

/// Read-only repositories and fixtures must fail visibly on a write.
final class UnavailableJournalDays implements JournalDays {
  const UnavailableJournalDays();

  @override
  JournalEdit capture() => edit;

  @override
  Future<Step> edit(String dayId, JournalChange change) async =>
      StepFailed(StateError('Journal edits are unavailable'));
}
