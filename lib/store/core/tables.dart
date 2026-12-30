// Feature descriptions own schema and disclosure policy. LocalDb owns the
// transaction in which the live file is repaired.
import 'package:sqflite/sqflite.dart' show Database, Transaction;

import '../../journal/core/tables.dart' show momentTable;
import 'files.dart';
import 'settings.dart';
import 'small_stores.dart' show longestClaim;
export 'settings.dart' show StoredKind;

sealed class Growth {
  const Growth();
}

final class KeptFor extends Growth {
  const KeptFor(this.age);
  final Duration age;
}

final class KeptForever extends Growth {
  const KeptForever({required this.bytesPerYear});
  final int bytesPerYear;
}

final class BoundedRows extends Growth {
  const BoundedRows(this.maximum);
  final int maximum;
}

final class StoredTable {
  const StoredTable(this.name, this.kind, {
    required this.create,
    required this.mergeKey,
    required this.growth,
    this.additions = const {},
    this.editStamp,
    this.eraseOwner,
    this.acceptsRestore,
    this.unreadableOwner,
    this.selectedBy = const [],
    this.privateWords = false,
    this.devOnly = false,
  });
  final String name;
  final StoredKind kind;
  final String create;
  final List<String> mergeKey;
  final Growth growth;
  final Map<String, String> additions;
  final String? editStamp;
  // Opt in only when an owner can verify a single text key. A selection
  // stores that same opaque ID, never the private row or its file path.
  final EraseOwner? eraseOwner;
  // Owners with immutable event identities can refuse a malformed incoming
  // record or a conflicting edit before a restore writes it on the page transaction.
  final bool Function(Map<String, Object?> row, Map<String, Object?>? local,
      int nowMs)? acceptsRestore;
  EraseKind? get eraseKind => eraseOwner?.kind;
  // Lets rows that cannot be read be listed and erased one at a time.
  final UnreadableOwner? unreadableOwner;
  final List<String> selectedBy;
  final bool privateWords;
  final bool devOnly;
}

final class FeatureStore {
  const FeatureStore(this.feature, {
    this.tables = const [],
    this.settings = const [],
    this.files = const [],
  });
  final List<StoredSetting<Object>> settings;
  final List<StoredFolder> files;
  final String feature;
  final List<StoredTable> tables;
}

// Own-line copies get a fresh marker so their numbers can be interpreted.
// Its contents never merge into the destination's own marker.
const buildLineTable = StoredTable(
  'build_line', StoredKind.record,
  create: 'CREATE TABLE IF NOT EXISTS build_line ('
      'line TEXT PRIMARY KEY, main_schema INTEGER NOT NULL, '
      'main_algo INTEGER NOT NULL, our_algo INTEGER NOT NULL)',
  mergeKey: ['line'],
  growth: BoundedRows(1),
);

enum EraseKind { alarm, note, moment }

const erasedTable = StoredTable(
  'erased', StoredKind.record,
  create: 'CREATE TABLE IF NOT EXISTS erased ('
      'kind TEXT NOT NULL, id TEXT NOT NULL, at_ms INTEGER NOT NULL, '
      'PRIMARY KEY (kind, id))',
  mergeKey: ['kind', 'id'], editStamp: 'at_ms',
  // Up to ten single-item deletions a day at about 200 bytes with index.
  growth: KeptForever(bytesPerYear: 730000),
  privateWords: true,
);

/// Each owner supplies its own fixed SQL and returns up to two candidates.
/// The private stage is already in a read transaction during inspection.
abstract interface class EraseOwner {
  EraseKind get kind;
  Future<List<Map<String, Object?>>> inspect(Database stage, String id);
  Future<List<Map<String, Object?>>> read(Transaction txn, String id);
  Future<int> remove(Transaction txn, String id);
}

/// Each owner supplies its own fixed SQL for one table. A key has the values
/// of the table's `mergeKey`, in that order.
abstract interface class UnreadableOwner {
  /// The whole row, or up to two if the key is not unique.
  Future<List<Map<String, Object?>>> read(Transaction txn, List<Object> key);

  /// The encoded size of a row that cannot be decoded, or null if it can.
  int? unreadableBytes(Map<String, Object?> row);
  Future<int> remove(Transaction txn, List<Object> key);
}

/// The source supplies values only. Only a local description can name a
/// target. Every lookup and mutation uses the caller's current transaction.
final class EraseMarker {
  const EraseMarker._(this.kind, this.id, this.atMs);

  final EraseKind kind;
  final String id;
  final int atMs;

  static bool validId(Object? id) =>
      id is String && id.trim().isNotEmpty && !id.contains('\u0000');

  static EraseMarker? decode(Map<String, Object?> row, int nowMs) {
    final id = row['id'], at = row['at_ms'];
    if (!validId(id) || at is! int || at <= 0 || at > nowMs) return null;
    for (final kind in EraseKind.values) {
      if (kind.name == row['kind']) return EraseMarker._(kind, id as String, at);
    }
    return null;
  }

  bool suppresses(Object? edited, int nowMs) =>
      edited is! int || edited <= atMs || edited > nowMs;

  static Future<EraseMarker?> lookup(Transaction txn, EraseKind kind,
      String id, int nowMs) async {
    final row = await _row(txn, kind, id);
    return row == null ? null : decode(row, nowMs);
  }

  static Future<bool> hasMark(Transaction txn, EraseKind kind, String id) async =>
      await _row(txn, kind, id) != null;

  static Future<Map<String, Object?>?> _row(
      Transaction txn, EraseKind kind, String id) async {
    final rows = await txn.rawQuery(
        'SELECT kind,id,at_ms FROM erased WHERE kind = ? AND id = ? LIMIT 2',
        [kind.name, id]);
    if (rows.isEmpty) return null;
    if (rows.length != 1 || rows.single['id'] != id ||
        rows.single['kind'] != kind.name) {
      throw StateError('Ambiguous deletion key');
    }
    return rows.single;
  }

  /// Single-item and whole-day deletion share one transaction-level action.
  /// A missing item leaves no mark. A failed mark rolls back the removal.
  static Future<bool> deleteIn(Transaction txn, StoredTable target,
      String id, int nowMs) async {
    final mark = decode(
        {'kind': target.eraseKind!.name, 'id': id, 'at_ms': nowMs}, nowMs);
    if (mark == null) throw ArgumentError('A deletion needs an item id');
    if (!await mark.suppress(txn, target, nowMs)) return false;
    await mark.retain(txn, nowMs);
    return true;
  }

  /// Do not REPLACE. A second unique index may protect an unrelated row.
  Future<bool> retain(Transaction txn, int nowMs) async {
    final old = await lookup(txn, kind, id, nowMs);
    if (old != null && old.atMs >= atMs) return false;
    final changed = await txn.rawUpdate(
        'UPDATE erased SET at_ms = ? WHERE kind = ? AND id = ?',
        [atMs, kind.name, id]);
    if (changed == 0) {
      await txn.rawInsert('INSERT INTO erased(kind,id,at_ms) VALUES(?,?,?)',
          [kind.name, id, atMs]);
    }
    return true;
  }

  /// Null means absent. In particular, absence is not a replayed deletion.
  bool? matches(List<Map<String, Object?>> rows, StoredTable target, int nowMs) {
    if (target.eraseKind != kind) throw StateError('Wrong deletion owner');
    if (rows.isEmpty) return null;
    if (rows.length != 1 || rows.single[target.mergeKey.single] != id) {
      throw StateError('Ambiguous deletion target');
    }
    return suppresses(rows.single[target.editStamp], nowMs);
  }

  Future<bool> suppress(Transaction txn, StoredTable target, int nowMs) async {
    final owner = target.eraseOwner!;
    if (matches(await owner.read(txn, id), target, nowMs) != true) return false;
    final n = await owner.remove(txn, id);
    if (n != 1) throw StateError('Deletion did not affect one item');
    return true;
  }

  // SQLite resolves identifiers case-insensitively. Never read a view in
  // place of a table, or let a spelling change conceal its markers.
  static Future<bool> hasTable(Database db) async =>
      (await db.rawQuery("SELECT 1 FROM sqlite_master WHERE type='table' "
          "AND name = 'erased' COLLATE NOCASE")).isNotEmpty;

  // Include the lowest signed rowid. Reject columns shadowing the cursor:
  // a foreign table must not hide a deletion behind a repeated page key.
  static Stream<List<Map<String, Object?>>> pages(Database db) async* {
    final columns = {
      for (final r in await db.rawQuery('PRAGMA table_info(erased)'))
        (r['name'] as String).toLowerCase(),
    };
    if (columns.isEmpty) return;
    if (columns.contains('rowid')) throw StateError('Invalid deletion cursor');
    final complete = columns.containsAll(const ['kind', 'id', 'at_ms']);
    var first = -0x8000000000000000;
    while (true) {
      // Count every row in an incomplete ledger without interpreting a
      // missing field as an identity or timestamp.
      // Darwin reads text up to the first NUL. Mask invalid identities
      // before they cross the driver, keeping the row for the report.
      final page = complete
          ? await db.rawQuery('SELECT rowid AS _cursor,'
              'CASE WHEN instr(kind, char(0)) = 0 THEN kind END AS kind,'
              'CASE WHEN instr(id, char(0)) = 0 THEN id END AS id,'
              'at_ms AS at_ms FROM erased WHERE rowid >= ? ORDER BY rowid LIMIT 400',
              [first])
          : await db.rawQuery('SELECT rowid AS _cursor FROM erased '
              'WHERE rowid >= ? ORDER BY rowid LIMIT 400', [first]);
      if (page.isEmpty) return;
      yield page;
      final last = page.last['_cursor'] as int;
      if (page.length < 400 || last == 0x7fffffffffffffff) return;
      first = last + 1;
    }
  }
}

const featureClaimTable = StoredTable(
  'feature_claim', StoredKind.claim,
  create: 'CREATE TABLE IF NOT EXISTS feature_claim ('
      'feature TEXT NOT NULL, key TEXT NOT NULL, at_ms INTEGER NOT NULL, '
      'forget_after_ms INTEGER NOT NULL, PRIMARY KEY (feature, key))',
  mergeKey: ['feature', 'key'],
  growth: KeptFor(longestClaim),
  privateWords: true,
);

// No edit stamp: a restored row never replaces one recorded on this phone.
const zoneSpanTable = StoredTable(
  'zone_span', StoredKind.record,
  create: 'CREATE TABLE IF NOT EXISTS zone_span ('
      'start_ms INTEGER PRIMARY KEY, zone_id TEXT NOT NULL, '
      'offset_min INTEGER NOT NULL)',
  mergeKey: ['start_ms'],
  // Up to a hundred changes a year, from clock changes and travel, at about
  // 60 bytes each.
  growth: KeptForever(bytesPerYear: 6000),
  privateWords: true,
);

const unreadableRowTable = StoredTable(
  'unreadable_row', StoredKind.running,
  create: 'CREATE TABLE IF NOT EXISTS unreadable_row ('
      'table_name TEXT NOT NULL, row_key TEXT NOT NULL, '
      'bytes INTEGER NOT NULL, first_seen_ms INTEGER NOT NULL, '
      'why TEXT NOT NULL, PRIMARY KEY (table_name, row_key))',
  mergeKey: ['table_name', 'row_key'],
  // Kept until erased. Up to a hundred new faults a year at about 200 bytes
  // with the index.
  growth: KeptForever(bytesPerYear: 20000),
  privateWords: true,
);

const devLogTable = StoredTable(
  'dev_log', StoredKind.running,
  create: 'CREATE TABLE IF NOT EXISTS dev_log ('
      'id INTEGER PRIMARY KEY, at_ms INTEGER NOT NULL, '
      'stage INTEGER, outcome INTEGER)',
  additions: {'stage': 'INTEGER', 'outcome': 'INTEGER'},
  mergeKey: ['id'],
  growth: KeptFor(Duration(days: 30)),
  privateWords: true,
  devOnly: true,
);

final kFeatureStores = List<FeatureStore>.unmodifiable([
  const FeatureStore('store', tables: [
    buildLineTable, devLogTable, erasedTable, featureClaimTable, zoneSpanTable,
    unreadableRowTable,
  ], files: storedFolders),
  const FeatureStore('journal', tables: [momentTable]),
  for (final entry in settingsByFeature.entries)
    FeatureStore(entry.key, settings: entry.value),
]);

final storedTables = List<StoredTable>.unmodifiable(
    kFeatureStores.expand((feature) => feature.tables));

final privateTables = Set<String>.unmodifiable(
    storedTables.where((t) => t.privateWords).map((t) => t.name));

// Older files may contain state whose owner is not installed in this build.
// These names only deny transfer. They never introduce a creator or a reader.
const _localState = {
  'archived_day', 'health_export_redo', 'device_task', 'day_edit',
  'day_shown', 'outcome_reader', 'unreadable_row', 'band_fact',
  'feature_claim', 'sleep_streak_point',
};

const _backupOnlyTables = {
  'backup_prefs', 'backup_secrets', 'backup_snapshot',
  'backup_sounds', 'backup_sound_chunks',
};

Set<String> excludedFromCopy({
  required bool backup,
  Iterable<StoredTable>? descriptions,
}) => {
  ..._localState,
  ..._backupOnlyTables,
  for (final t in descriptions ?? storedTables)
    if (!t.kind.travels || (!backup && t.privateWords)) t.name,
};

/// The marker describes the file format. Only the destination may write it.
final class BackupTables {
  BackupTables(Iterable<FeatureStore> stores)
      : entries = {
          for (final store in stores)
            for (final table in store.tables)
              table.name: (feature: store.feature, table: table),
        } {
    for (final entry in entries.values) {
      final table = entry.table;
      final kind = table.eraseKind;
      if (kind == null) continue;
      if (!table.kind.travels || table.mergeKey.length != 1 ||
          _owners.containsKey(kind)) {
        throw StateError('Invalid deletion owner');
      }
      _owners[kind] = table;
      for (final key in table.selectedBy) {
        if (_selections.containsKey(key)) throw StateError('Duplicate selection');
        _selections[key] = table;
      }
    }
  }

  final Map<String, ({String feature, StoredTable table})> entries;

  final _owners = <EraseKind, StoredTable>{};
  final _selections = <String, StoredTable>{};
  Iterable<StoredTable> get owners => _owners.values;
  StoredTable? selectionOwner(String key) => _selections[key];

  Iterable<String> get mergeNames => entries.keys.where((name) =>
      name != buildLineTable.name && name != erasedTable.name &&
      !_localState.contains(name) &&
      entries[name]!.table.kind.travels);

  Set<String> excluded({required bool backup}) => excludedFromCopy(
      backup: backup, descriptions: entries.values.map((e) => e.table));
}

/// Called by the inventory check with the fixed pre-feature list. Missing
/// optional tables are fine. Duplicate owners and unaccounted storage fail.
void validateStores(List<FeatureStore> stores, Set<String> legacy, Set<String> actual) {
  final known = {for (final name in legacy) name.toLowerCase()};
  for (final table in stores.expand((s) => s.tables)) {
    final name = table.name;
    if (!known.add(name.toLowerCase())) throw StateError('Duplicate table $name');
    if (!RegExp(r'^[a-z][a-z0-9_]*$').hasMatch(name) ||
        !table.create.startsWith('CREATE TABLE IF NOT EXISTS ${table.name} (') ||
        table.mergeKey.isEmpty) {
      throw StateError('Invalid table declaration for $name');
    }
    final bounded = switch (table.growth) {
      KeptFor(:final age) => age > Duration.zero,
      KeptForever(:final bytesPerYear) => bytesPerYear > 0,
      BoundedRows(:final maximum) => maximum > 0,
    };
    if (!bounded || (table.kind == StoredKind.claim && table.growth is! KeptFor)) {
      throw StateError('Missing growth policy for $name');
    }
  }
  final unknown = actual.difference(known);
  if (unknown.isNotEmpty) throw StateError('Undescribed tables $unknown');
}

/// The caller has already admitted the file. Only schema-sized reads run here.
/// Failures propagate to the existing transaction, including the marker write.
Future<void> repairFeatureTables(Transaction txn, {required bool dev}) async {
  for (final table in storedTables) {
    if (table.devOnly && !dev) continue;
    await txn.execute(table.create);
    if (table.additions.isEmpty) continue;
    final info = await txn.rawQuery('PRAGMA table_info("${table.name}")');
    final columns = {for (final c in info) c['name']};
    for (final column in table.additions.entries) {
      if (!columns.contains(column.key)) {
        await txn.execute('ALTER TABLE "${table.name}" ADD COLUMN '
            '"${column.key}" ${column.value}');
      }
    }
  }
}
