import '../data/db.dart';
import '../store/core/small_stores.dart';
import '../store/core/tables.dart' show EraseKind;
import '../store/store.dart' show StoreGate, zoneAt;
import 'core/moments.dart';
import 'core/journal_days.dart';

/// Owns journal edits across repository instances and corrected CSV imports.
/// StoreGate serializes them with reset and restore on the existing writer.
final class JournalDayStore implements JournalDays {
  final _gate = StoreGate();

  @override
  Future<Step> edit(String dayId, JournalChange change) =>
      capture()(dayId, change);

  @override
  JournalEdit capture() => _bind().edit;

  @override
  Future<JournalBinding> openEditor() async {
    final binding = _bind();
    // An earlier wipe may be queued behind a writer. Loading even the first
    // field before our reservation runs could attach old intake to new data.
    await binding.check();
    return binding;
  }

  JournalBinding _bind() {
    final checkStore = LocalDb.captureStoreCheck();
    Future<Step> edit(String dayId, JournalChange change, {bool replace = false}) {
      if (!isJournalDayId(dayId)) {
        return Future.value(StepFailed(ArgumentError('Invalid journal day')));
      }
      return _gate.step((tx) async {
        await checkStore(tx);
        JournalDay? apply(JournalDay? stored) {
          final next = change(stored ?? JournalDay(dayId, const [], ''));
          if (next.dayId != dayId) throw ArgumentError('Journal day changed');
          // Explicitly saving an absent day still creates an empty stamped row.
          // Replaying an existing edit must keep its bytes and restore priority.
          return stored != null && stored.sameContent(next) ? null : next;
        }
        return LocalDb.editJournalIn(tx, dayId, (replace: replace, apply: apply));
      }, generation: LocalDb.generationForWrite);
    }
    return (edit: edit, check: checkStore);
  }
}

/// Owns moment creation. The producer supplies a stable group key before any
/// retry. Neither the journal nor a minute on the clock identifies a group.
final class MomentStore implements Moments {
  MomentStore({required EraseLog erased, int Function()? nowMs})
      : _erased = erased,
        _nowMs = nowMs ?? (() => DateTime.now().millisecondsSinceEpoch);

  final _gate = StoreGate();
  final EraseLog _erased;
  final int Function() _nowMs;

  @override
  Future<Step> record(Moment moment) => _gate.step((tx) async {
    final now = _nowMs();
    if (!moment.validAt(now)) throw ArgumentError('Invalid moment');
    if (await _erased.hasMark(tx, EraseKind.moment, moment.id)) {
      return false;
    }
    final key = moment.sourceKey;
    final rows = await tx.query('moment',
        where: key == null ? 'id = ?' : 'id = ? OR source_key = ?',
        whereArgs: key == null ? [moment.id] : [moment.id, key],
        limit: 2);
    if (rows.isNotEmpty) {
      final old = rows.length == 1 ? Moment.decode(rows.single, now) : null;
      // A repeated tap may carry a later clock correction. Only the original
      // capture belongs to this group. A screen id must also match its instant.
      if (old == null || old.id != moment.id || old.sourceKey != moment.sourceKey ||
          (old.sourceKey == null && old.time.atMs != moment.time.atMs)) {
        throw StateError('Conflicting moment identity');
      }
      return false;
    }
    await tx.insert('moment', moment.toRow(now));
    return true;
  }, generation: LocalDb.generationForWrite);

  @override
  Future<Step> erase(String id) => _gate.step(
      (tx) => _erased.deleteIn(tx, EraseKind.moment, id),
      generation: LocalDb.generationForWrite);

  @override
  Future<({Moment moment, String? zoneId})?> read(String id) =>
      _gate.write((tx) async {
    final rows = await tx.query('moment',
        where: 'id = ?', whereArgs: [id], limit: 2);
    if (rows.isEmpty) return null;
    final moment = Moment.decode(rows.single, _nowMs());
    if (moment == null) throw const FormatException('Unreadable moment');
    final time = moment.time;
    return (moment: moment, zoneId: await zoneAt(tx, time.atMs, time.offsetMin));
  }, generation: LocalDb.generationForWrite);
}
