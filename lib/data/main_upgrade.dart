import 'package:sqflite/sqflite.dart' show DatabaseExecutor;

import '../store/core/numbers.dart';
import '../store/core/schema_upgrade.dart';
import '../store/core/store_state.dart';

const _algorithmTables = [
  'day_result', 'metric_series_version', 'day_checkpoint',
  'sleep_session_candidates', 'wake_day_features', 'compute_jobs',
];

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
    final names = (await db.rawQuery(
      "SELECT name FROM sqlite_master WHERE type='table'",
    )).map((row) => row['name']).toSet();
    if (names.contains('build_line')) {
      final marker = await db.rawQuery('SELECT line FROM build_line');
      if (marker.length != 1 || marker.single['line'] != 'rebuild') {
        throw const StoreRefused(StoreUnknown());
      }
      return SchemaUpgrade._(
        schemaStepsToRun(stored: stored, fromMain: false, steps: steps), [], numbers,
      );
    }
    if (stored > numbers.foldedSchema) {
      throw const StoreRefused(StoreUnknown());
    }
    final tables = <String>[];
    final mapped = {for (final pair in numbers.algo) pair.main};
    for (final table in _algorithmTables) {
      if (!names.contains(table)) continue;
      final columns = await db.rawQuery('PRAGMA table_info($table)');
      if (!columns.any((row) => row['name'] == 'algo_version')) continue;
      // Only versioned outputs, never decoded input. Validate every identity
      // before a step can mutate anything. NULL jobs remain unassigned.
      for (final row in await db.rawQuery('SELECT DISTINCT algo_version FROM $table')) {
        final value = row['algo_version'];
        if (value != null && (value is! int ||
            (value > numbers.sharedAlgo && !mapped.contains(value)))) {
          throw const StoreRefused(StoreUnknown());
        }
      }
      tables.add(table);
    }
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
