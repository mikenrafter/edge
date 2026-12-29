import 'package:sqflite/sqflite.dart' show DatabaseExecutor;

import '../store/core/numbers.dart';
import '../store/core/open_file.dart' show readBuildLine;
import '../store/core/schema_upgrade.dart';
import '../store/core/store_state.dart';

Future<Set<String>> _tableNames(DatabaseExecutor db) async => {
  for (final row in await db.rawQuery(
    "SELECT name FROM sqlite_master WHERE type='table'",
  ))
    row['name'] as String,
};

/// Run in the read-only snapshot before WAL configuration or a restore note,
/// then again inside the upgrade transaction before changing any identities.
Future<({List<String> tables, StoreState? refusal})> _mainTables(
  DatabaseExecutor db,
  Set<String> names,
  int stored,
  MainNumbers numbers,
) async {
  const unknown = (tables: <String>[], refusal: StoreUnknown());
  if (stored > numbers.foldedSchema) return unknown;
  final tables = <String>[];
  var highest = 0;
  for (final table in kMainAlgorithmTables) {
    if (!names.contains(table)) continue;
    final columns = await db.rawQuery('PRAGMA table_info($table)');
    if (!columns.any((row) => row['name'] == 'algo_version')) {
      // A day without its version is unreadable. Older auxiliary tables
      // without versioned outputs have nothing to remap.
      if (table == 'day_result') return unknown;
      continue;
    }
    final versions = await db.rawQuery('SELECT DISTINCT algo_version FROM $table');
    for (final row in versions) {
      final value = row['algo_version'];
      if (!knownMainAlgorithm(table, value, numbers)) {
        if (table == 'day_result' && stored > 0 &&
            value is int && value > numbers.foldedAlgo) {
          return const (tables: <String>[], refusal: StoreUnknown(newerDayAlgorithm: true));
        }
        return unknown;
      }
      if (value is int && value > highest) highest = value;
    }
    tables.add(table);
  }
  final refusal = judgeFile(
    stored: stored,
    line: null,
    highestAlgo: highest,
    pilotTables: false,
    numbers: numbers,
  );
  return (tables: tables, refusal: refusal);
}

Future<StoreState?> judgeDatabase(DatabaseExecutor db) async {
  final names = await _tableNames(db);
  if (names.contains('wake_meta')) return const StoreFromPilot();
  final stored =
      (await db.rawQuery('PRAGMA user_version')).single.values.single as int;
  if (!names.contains('build_line')) {
    return (await _mainTables(db, names, stored, kMainNumbers)).refusal;
  }
  final rows = await readBuildLine(db.rawQuery);
  if (rows.length != 1) return const StoreUnknown();
  final row = rows.single;
  if (row['line'] is! String ||
      row['our_algo'] is! int ||
      row['main_schema'] is! int ||
      row['main_algo'] is! int) {
    return const StoreUnknown();
  }
  final state = judgeFile(
    stored: stored,
    line: row['line'] as String,
    highestAlgo: row['our_algo'] as int,
    pilotTables: false,
  );
  if (state != null) return state;
  if ((row['main_schema'] as int) > kFoldedMainSchema ||
      (row['main_algo'] as int) > kFoldedMainAlgo) {
    return const StoreUnknown();
  }
  return null;
}

/// Prepared before the first upgrade write. Caller owns the upgrade transaction,
/// including all selected schema bodies, remapping, marker and user_version.
class SchemaUpgrade {
  SchemaUpgrade._(this.pending, this._tables, this._numbers);
  final List<int> pending;
  final List<String> _tables;
  final MainNumbers _numbers;

  static Future<SchemaUpgrade> prepare(
    DatabaseExecutor db, {
    required int stored,
    List<SchemaStep> steps = kSchemaSteps,
    MainNumbers numbers = kMainNumbers,
  }) async {
    final names = await _tableNames(db);
    if (names.contains('build_line')) {
      final marker = await readBuildLine(db.rawQuery, lineOnly: true);
      if (marker.length != 1 || marker.single['line'] != 'rebuild') {
        throw const StoreRefused(StoreUnknown());
      }
      return SchemaUpgrade._(
        schemaStepsToRun(stored: stored, fromMain: false, steps: steps), [], numbers,
      );
    }
    final (:tables, :refusal) = await _mainTables(db, names, stored, numbers);
    if (refusal != null) throw StoreRefused(refusal);
    return SchemaUpgrade._(
      schemaStepsToRun(stored: stored, fromMain: true, steps: steps), tables, numbers,
    );
  }

  /// SQL identities move; opaque payloads and checkpoint checksums do not.
  /// Their existing decoder can reject an old envelope and recompute safely.
  Future<void> remap(DatabaseExecutor db) async {
    final pairs = _numbers.algo.toList()..sort((a, b) => b.main.compareTo(a.main));
    for (final pair in pairs) {
      for (final table in _tables) {
        await db.rawUpdate('UPDATE $table SET algo_version=? WHERE algo_version=?',
            [pair.ours, pair.main]);
      }
    }
  }
}
