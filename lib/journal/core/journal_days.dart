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

/// Join independent additions on distinct lines. Duplicate detection belongs
/// to the caller: a coach suggestion can repeat a phrase, two writers can
/// independently add the same text.
String joinJournalNotes(String existing, String addition) {
  if (existing.isEmpty) return addition;
  final next = addition.trimLeft();
  if (next.isEmpty) return existing;
  return existing.endsWith('\n') ? '$existing$next' : '$existing\n$next';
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
    // Match occurrences by tag and ordinal. Keep the stored order, including
    // additions the editor never saw. Apply a concurrent identical tag
    // change once, without collapsing repeated historical tags.
    Map<String, int> counts(List<String> values) {
      final result = <String, int>{};
      for (final tag in values) {
        result[tag] = (result[tag] ?? 0) + 1;
      }
      return result;
    }
    final before = counts(loaded.tags), after = counts(draft.tags);
    final current = <String, int>{}, proposed = <String, int>{};
    final merged = <String>[];
    for (final tag in tags) {
      final n = current[tag] = (current[tag] ?? 0) + 1;
      if (n <= (after[tag] ?? 0) || n > (before[tag] ?? 0)) merged.add(tag);
    }
    for (final tag in draft.tags) {
      final n = proposed[tag] = (proposed[tag] ?? 0) + 1;
      if (n > (before[tag] ?? 0) && n > (current[tag] ?? 0)) merged.add(tag);
    }
    return JournalDay(dayId, merged, _mergeNote(loaded.note, draft.note));
  }

  String _mergeNote(String loaded, String draft) {
    if (draft == loaded) return note;
    if (note == loaded) return draft;
    if (!note.startsWith(loaded) || !draft.startsWith(loaded)) {
      if (draft == note) return note;
      throw const JournalConflict();
    }
    // Two authors can append exactly the same text. Only JournalDraft knows
    // whether this submission has already committed.
    return joinJournalNotes(note, draft.substring(loaded.length));
  }
}

typedef JournalChange = JournalDay Function(JournalDay);

/// A replacement starts from an empty day, so a corrected sheet can heal
/// unreadable tags. Ordinary edits must always receive the actual stored day.
typedef JournalEdit = Future<Step> Function(String dayId, JournalChange change,
    {bool replace});

typedef JournalWrite = ({
  bool replace,
  JournalDay? Function(JournalDay? stored) apply,
});

/// A save belongs to this editor draft. Keep the object through retries.
/// A second editor gets its own identity even when every character matches.
/// This receipt lives as long as the draft. No note text is logged or cached
/// outside the editor, and a failed attempt can read the day again.
final class JournalDraft {
  JournalDraft(this.loaded, this.draft, this._edit);

  final JournalDay loaded;
  final JournalDay draft;
  final JournalEdit _edit;
  Future<Step>? _submission;

  Future<Step> submit() async {
    final previous = _submission;
    if (previous != null) {
      final result = await previous;
      return result is StepFailed ? result : const AlreadyDone();
    }
    final result = await (_submission = _attempt());
    if (result is StepFailed) _submission = null;
    return result;
  }

  Future<Step> _attempt() async {
    try {
      return await _edit(loaded.dayId,
          (current) => current.applyDraft(loaded, draft));
    } catch (error) {
      return StepFailed(error);
    }
  }
}

/// The numeric save and the text transform must name the same store.
typedef JournalBinding = ({JournalEdit edit, Future<void> Function() check});

abstract interface class JournalDays {
  /// Finish acquiring the store identity before the first form field is read.
  Future<JournalBinding> openEditor();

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
  Future<JournalBinding> openEditor() async => (edit: capture(), check: () async {});

  @override
  JournalEdit capture() =>
      (date, change, {bool replace = false}) => edit(date, change);

  @override
  Future<Step> edit(String dayId, JournalChange change) async =>
      StepFailed(StateError('Journal edits are unavailable'));
}
