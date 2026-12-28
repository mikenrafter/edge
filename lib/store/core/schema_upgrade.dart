import 'package:sqflite/sqflite.dart';

import 'numbers.dart';
import 'store_state.dart';

/// A historical step's number on our line, and its origin on main, if any.
class SchemaStep {
  const SchemaStep(this.ours, {this.main});
  final int ours;
  final int? main;
}

/// Keep each body in LocalDb's sequential ladder; this is its single inventory.
/// Main never shipped steps 15 or 37. Our first marker is step 97.
const kSchemaSteps = [
  SchemaStep(2, main: 2), SchemaStep(3, main: 3),
  SchemaStep(4, main: 4), SchemaStep(5, main: 5),
  SchemaStep(6, main: 6), SchemaStep(7, main: 7),
  SchemaStep(8, main: 8), SchemaStep(9, main: 9),
  SchemaStep(10, main: 10), SchemaStep(11, main: 11),
  SchemaStep(12, main: 12), SchemaStep(13, main: 13),
  SchemaStep(14, main: 14), SchemaStep(16, main: 16),
  SchemaStep(17, main: 17), SchemaStep(18, main: 18),
  SchemaStep(19, main: 19), SchemaStep(20, main: 20),
  SchemaStep(21, main: 21), SchemaStep(22, main: 22),
  SchemaStep(23, main: 23), SchemaStep(24, main: 24),
  SchemaStep(25, main: 25), SchemaStep(26, main: 26),
  SchemaStep(27, main: 27), SchemaStep(28, main: 28),
  SchemaStep(29, main: 29), SchemaStep(30, main: 30),
  SchemaStep(31, main: 31), SchemaStep(32, main: 32),
  SchemaStep(33, main: 33), SchemaStep(34, main: 34),
  SchemaStep(35, main: 35), SchemaStep(36, main: 36),
  SchemaStep(38, main: 38), SchemaStep(39, main: 39),
  SchemaStep(40, main: 40), SchemaStep(41, main: 41),
  SchemaStep(42, main: 42), SchemaStep(43, main: 43),
  SchemaStep(44, main: 44), SchemaStep(45, main: 45),
  SchemaStep(46, main: 46), SchemaStep(47, main: 47),
  SchemaStep(48, main: 48), SchemaStep(49, main: 49),
  SchemaStep(50, main: 50), SchemaStep(51, main: 51),
  SchemaStep(52, main: 52), SchemaStep(53, main: 53),
  SchemaStep(54, main: 54), SchemaStep(55, main: 55),
  SchemaStep(56, main: 56), SchemaStep(57, main: 57),
  SchemaStep(58, main: 58), SchemaStep(59, main: 59),
  SchemaStep(60, main: 60), SchemaStep(61, main: 61),
  SchemaStep(62, main: 62), SchemaStep(63, main: 63),
  SchemaStep(64, main: 64), SchemaStep(65, main: 65),
  SchemaStep(66, main: 66), SchemaStep(97),
];

List<int> schemaStepsToRun({
  required int stored,
  required bool fromMain,
  List<SchemaStep> steps = kSchemaSteps,
}) => [
  for (final step in steps)
    if (fromMain ? step.main == null || step.main! > stored : step.ours > stored)
      step.ours,
];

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
