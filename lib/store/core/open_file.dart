import 'package:sqflite/sqflite.dart' show Database, Transaction;
import 'derivation_identity.dart';
import 'numbers.dart';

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
