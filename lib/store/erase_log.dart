import 'package:sqflite/sqflite.dart' show Transaction;

import 'core/small_stores.dart';
import 'core/tables.dart';
import 'store_gate.dart';

/// Owns `erased` for deletions made on this phone. Restores apply the same
/// marks through [EraseMarker], so both sides keep one rule.
final class ItemEraseLog implements EraseLog {
  ItemEraseLog(this._gate, {Iterable<FeatureStore>? stores, int Function()? nowMs})
    : _targets = {
        for (final table in BackupTables(stores ?? kFeatureStores).owners)
          table.eraseKind!: table,
      },
      _nowMs = nowMs ?? (() => DateTime.now().millisecondsSinceEpoch);
  final StoreGate _gate;
  final Map<EraseKind, StoredTable> _targets;
  final int Function() _nowMs;

  @override
  Future<Step> delete(EraseKind kind, String id) =>
      _gate.step((txn) => deleteIn(txn, kind, id));

  @override
  Future<bool> deleteIn(Transaction txn, EraseKind kind, String id) async {
    final target = _targets[kind];
    if (target == null) throw StateError('No ${kind.name} owner is registered');
    return EraseMarker.deleteIn(txn, target, id, _nowMs());
  }

  @override
  Future<bool> hasMark(Transaction txn, EraseKind kind, String id) =>
      EraseMarker.hasMark(txn, kind, id);

  @override
  Future<int?> erasedAt(Transaction txn, EraseKind kind, String id) async =>
      (await EraseMarker.lookup(txn, kind, id, _nowMs()))?.atMs;
}
