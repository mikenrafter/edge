import 'package:sqflite/sqflite.dart' show Database, Transaction;
import 'derivation_identity.dart';
import 'numbers.dart';
import 'store_state.dart';

Future<StoreState?> judgeDatabase(Database db) async {
  final names = (await db.rawQuery(
    "SELECT name FROM sqlite_master WHERE type='table'",
  )).map((r) => r['name']).toSet();
  if (names.contains('wake_meta')) return const StoreFromPilot();
  final stored =
      (await db.rawQuery('PRAGMA user_version')).single.values.single as int;
  String? line;
  var highest = 0;
  if (names.contains('build_line')) {
    final rows = await db.rawQuery('SELECT * FROM build_line');
    if (rows.length != 1) return const StoreUnknown();
    final row = rows.single;
    if (row['line'] is! String ||
        row['our_algo'] is! int ||
        row['main_schema'] is! int ||
        row['main_algo'] is! int) {
      return const StoreUnknown();
    }
    line = row['line'] as String;
    highest = row['our_algo'] as int;
    final state = judgeFile(stored: stored, line: line,
        highestAlgo: highest, pilotTables: false);
    if (state != null) return state;
    if ((row['main_schema'] as int) > kFoldedMainSchema ||
        (row['main_algo'] as int) > kFoldedMainAlgo) {
      return const StoreUnknown();
    }
    return null;
  } else {
    if (stored > kFoldedMainSchema) return const StoreUnknown();
    if (names.contains('day_result')) {
      final value = (await db.rawQuery(
          'SELECT MAX(algo_version) AS highest FROM day_result')).single['highest'];
      if (value != null && value is! int) return const StoreUnknown();
      highest = value as int? ?? 0;
    }
  }
  return judgeFile(
    stored: stored,
    line: line,
    highestAlgo: highest,
    pilotTables: false,
  );
}

Future<void> markBuildLine(Database db) =>
    _markBuildLine(db.execute, db.rawInsert);
Future<void> markBuildLineIn(Transaction txn) =>
    _markBuildLine(txn.execute, txn.rawInsert);

Future<void> _markBuildLine(
  Future<void> Function(String, [List<Object?>?]) execute,
  Future<int> Function(String, [List<Object?>?]) insert,
) async {
  await execute(
    'CREATE TABLE IF NOT EXISTS build_line ('
    'line TEXT PRIMARY KEY, main_schema INTEGER NOT NULL, '
    'main_algo INTEGER NOT NULL, our_algo INTEGER NOT NULL)',
  );
  await insert(
    'INSERT OR REPLACE INTO build_line '
    '(line,main_schema,main_algo,our_algo) VALUES (?,?,?,?)',
    ['rebuild', kFoldedMainSchema, kFoldedMainAlgo, kAlgoVersion],
  );
}
