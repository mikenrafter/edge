import 'dart:convert';

import 'package:collection/collection.dart';
import 'package:sqflite/sqflite.dart' show Transaction;

import '../data/db.dart';
import 'core/small_stores.dart';
import 'core/tables.dart';
import 'store_gate.dart';

/// Owns `unreadable_row`. It never builds SQL from a listed name: only a
/// table's own [UnreadableOwner] can read or delete a source row.
final class UnreadableRowList implements UnreadableRows {
  UnreadableRowList(this._gate, {Iterable<FeatureStore>? stores, int Function()? nowMs})
    : _sources = {
        for (final store in stores ?? kFeatureStores)
          for (final table in store.tables)
            if (table.unreadableOwner != null) table.name: table,
      },
      _nowMs = nowMs ?? (() => DateTime.now().millisecondsSinceEpoch) {
    for (final name in _sources.keys) {
      if (_evidence.contains(name.toLowerCase())) {
        throw StateError('$name may not be erased row by row');
      }
    }
  }
  final StoreGate _gate;
  final Map<String, StoredTable> _sources;
  final int Function() _nowMs;

  // The only copies of what a band sent, and the days made from them.
  static const _evidence = {
    'raw_archive', 'raw_archive_legacy', 'raw_archive_frames',
    'raw_archive_view', 'raw_records', 'decoded_onehz', 'decoded_rr',
    'substrate_archive', 'day_result',
  };
  static final _code = RegExp(r'^[a-z][a-z0-9_]{0,39}$');
  static const _same = DeepCollectionEquality();

  @override
  Future<Step> saw(String table, List<Object> key,
      {required int bytes, required String why}) => _gate.step((txn) async {
    final source = _source(table);
    if (!_fits(source, key) || bytes < 0 || !_code.hasMatch(why)) {
      throw ArgumentError('Invalid report of an unreadable row');
    }
    final rowKey = jsonEncode(key);
    if (await _listed(txn, table, rowKey)) return false;
    await txn.rawInsert(
        'INSERT INTO unreadable_row(table_name,row_key,bytes,first_seen_ms,why) '
        'VALUES(?,?,?,?,?)', [table, rowKey, bytes, _nowMs(), why]);
    if (!await _listed(txn, table, rowKey)) throw StateError('Row was not listed');
    return true;
  });

  @override
  Future<({int count, int bytes})> total() async {
    final row = (await (await LocalDb.instance).rawQuery(
        'SELECT COUNT(*) AS n, COALESCE(SUM(bytes), 0) AS size '
        'FROM unreadable_row')).single;
    return (count: row['n'] as int, bytes: row['size'] as int);
  }

  @override
  Future<List<UnreadableRow>> page({UnreadableRow? after}) async {
    final table = after?.table ?? '', key = after?.rowKey ?? '';
    final rows = await (await LocalDb.instance).rawQuery(
        'SELECT table_name,row_key,bytes,first_seen_ms,why FROM unreadable_row '
        'WHERE table_name > ? OR (table_name = ? AND row_key > ?) '
        'ORDER BY table_name,row_key LIMIT 400', [table, table, key]);
    return [
      for (final row in rows)
        UnreadableRow(
          table: row['table_name'] as String,
          rowKey: row['row_key'] as String,
          bytes: row['bytes'] as int,
          firstSeenMs: row['first_seen_ms'] as int,
          why: row['why'] as String,
        ),
    ];
  }

  @override
  Future<InspectedRow> inspect(UnreadableRow row) async {
    await LocalDb.instance;
    return _gate.write((txn) => _inspect(txn, row),
        generation: LocalDb.storeGeneration);
  }

  @override
  Future<Step> erase(InspectedRow target) => _gate.step((txn) async {
    final row = target.row;
    if (!await _listed(txn, row.table, row.rowKey)) return false;
    final current = await _inspect(txn, row);
    if (current.state != SourceState.unreadable ||
        !_same.equals(current.contents, target.contents)) {
      throw StateError('The row changed since it was inspected');
    }
    final source = _source(row.table);
    if (await source.unreadableOwner!.remove(txn, _key(source, row)) != 1) {
      throw StateError('The erase did not affect one row');
    }
    return _unlist(txn, row);
  });

  @override
  Future<Step> dismiss(UnreadableRow row) => _gate.step((txn) async {
    if (!await _listed(txn, row.table, row.rowKey)) return false;
    if ((await _inspect(txn, row)).state == SourceState.unreadable) {
      throw StateError('The row still cannot be read');
    }
    return _unlist(txn, row);
  });

  Future<InspectedRow> _inspect(Transaction txn, UnreadableRow row) async {
    final source = _source(row.table);
    final key = _key(source, row);
    // A view of this name could pass a delete on to other tables.
    final kind = await txn.rawQuery(
        'SELECT type FROM sqlite_master WHERE name = ? COLLATE NOCASE '
        "AND type IN ('table', 'view')", [source.name]);
    if (kind.length != 1 || kind.single['type'] != 'table') {
      throw StateError('The source is not a table');
    }
    final found = await source.unreadableOwner!.read(txn, key);
    if (found.isEmpty) return InspectedRow(row, SourceState.missing);
    if (found.length != 1 ||
        !_same.equals([for (final part in source.mergeKey) found.single[part]], key)) {
      throw StateError('The key does not name one row');
    }
    final bytes = source.unreadableOwner!.unreadableBytes(found.single);
    return InspectedRow(row,
        bytes == null ? SourceState.readable : SourceState.unreadable,
        bytes: bytes, contents: found.single);
  }

  StoredTable _source(String table) =>
      _sources[table] ?? (throw StateError('No owner can verify this table'));

  bool _fits(StoredTable source, List<Object?> key) =>
      key.length == source.mergeKey.length &&
      key.every((part) => part is int || part is String);

  List<Object> _key(StoredTable source, UnreadableRow row) {
    final key = jsonDecode(row.rowKey);
    if (key is! List || !_fits(source, key)) {
      throw const FormatException('Invalid row key');
    }
    return key.cast<Object>();
  }

  Future<bool> _listed(Transaction txn, String table, String rowKey) async =>
      (await txn.rawQuery('SELECT 1 FROM unreadable_row '
          'WHERE table_name = ? AND row_key = ?', [table, rowKey])).isNotEmpty;

  Future<bool> _unlist(Transaction txn, UnreadableRow row) async {
    if (await txn.rawDelete('DELETE FROM unreadable_row '
        'WHERE table_name = ? AND row_key = ?', [row.table, row.rowKey]) != 1) {
      throw StateError('The listing was not removed');
    }
    return true;
  }
}
