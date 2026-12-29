// Feature descriptions own schema and disclosure policy. LocalDb owns the
// transaction in which the live file is repaired.
import 'package:sqflite/sqflite.dart' show Transaction;

import 'files.dart';
import 'settings.dart';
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
    this.eraseKind,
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
  final EraseKind? eraseKind;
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
  const FeatureStore('store', tables: [buildLineTable, devLogTable, erasedTable], files: storedFolders),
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

const _backupOnlyTables = {'backup_prefs', 'backup_secrets', 'backup_snapshot'};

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
        };

  final Map<String, ({String feature, StoredTable table})> entries;

  Iterable<String> get mergeNames => entries.keys.where((name) =>
      name != buildLineTable.name && !_localState.contains(name) &&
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
