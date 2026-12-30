import 'package:sqflite/sqflite.dart' show Database, Transaction;

import '../../store/core/tables.dart';
import 'moments.dart';

const momentTable = StoredTable(
  'moment', StoredKind.record,
  create: 'CREATE TABLE IF NOT EXISTS moment ('
      'id TEXT PRIMARY KEY, at_ms INTEGER NOT NULL, offset_min INTEGER, '
      "day_id TEXT NOT NULL, label TEXT NOT NULL DEFAULT '', "
      'source TEXT NOT NULL, source_key TEXT UNIQUE, updated_ms INTEGER NOT NULL)',
  mergeKey: ['id'], editStamp: 'updated_ms', privateWords: true,
  // Ten marks a day at about 400 bytes each with a short label and both indexes.
  growth: KeptForever(bytesPerYear: 1460000),
  eraseOwner: _MomentErase(),
  acceptsRestore: _accept,
);

// A new label may travel. A changed identity or time is a different event.
// Validate even when the destination is empty so an alias cannot sidestep a
// deletion recorded against the canonical id.
bool _accept(Map<String, Object?> row, Map<String, Object?>? here, int nowMs) {
  if (Moment.decode(row, nowMs) == null) return false;
  if (here == null) return true;
  for (final field in const ['source', 'source_key', 'at_ms', 'day_id', 'offset_min']) {
    if (here[field] != row[field]) return false;
  }
  return true;
}

/// Delete by frozen log day, which can differ from the phone's current day.
/// The caller chunks day parameters and owns the day deletion transaction.
Future<int> eraseMomentsForDays(Transaction txn, List<String> days, int nowMs) async {
  final slots = List.filled(days.length, '?').join(',');
  var deleted = 0;
  // Removing every selected row advances the page without an OFFSET.
  while (true) {
    final page = await txn.query('moment', columns: ['id'],
        where: 'day_id IN ($slots)', whereArgs: days, limit: 400);
    for (final row in page) {
      if (!await EraseMarker.deleteIn(txn, momentTable, row['id'] as String, nowMs)) {
        throw StateError('Selected moment was not deleted');
      }
      deleted++;
    }
    if (page.length < 400) return deleted;
  }
}

final class _MomentErase implements EraseOwner {
  const _MomentErase();

  @override
  EraseKind get kind => EraseKind.moment;

  static const _lookup = 'SELECT id,updated_ms FROM moment '
      'WHERE id COLLATE BINARY = ? LIMIT 2';

  @override
  Future<List<Map<String, Object?>>> inspect(Database stage, String id) =>
      stage.rawQuery(_lookup, [id]);

  @override
  Future<List<Map<String, Object?>>> read(Transaction txn, String id) =>
      txn.rawQuery(_lookup, [id]);

  @override
  Future<int> remove(Transaction txn, String id) =>
      txn.delete('moment', where: 'id COLLATE BINARY = ?', whereArgs: [id]);
}
