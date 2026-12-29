import 'package:sqflite/sqflite.dart' show Database, Transaction;
import 'derivation_identity.dart';
import 'numbers.dart';
import 'tables.dart';

typedef _Insert = Future<int> Function(String, [List<Object?>?]);
typedef BuildLineQuery = Future<List<Map<String, Object?>>> Function(String, [List<Object?>?]);

Future<List<Map<String, Object?>>> readBuildLine(BuildLineQuery query, {bool lineOnly = false}) =>
    query(lineOnly ? 'SELECT line FROM build_line' : 'SELECT * FROM build_line');

Future<void> markBuildLine(Database db) async {
  await db.execute(buildLineTable.create);
  await _stamp(db.rawInsert);
}

Future<void> markBuildLineIn(Transaction txn) async {
  await txn.execute(buildLineTable.create);
  await _stamp(txn.rawInsert);
}

/// Only the live file gets dev tables. Selected exports and wipes use the
/// marker-only entry points and keep their existing transaction boundaries.
Future<void> repairStoreOnOpen(Transaction txn, {required bool dev}) async {
  await repairFeatureTables(txn, dev: dev);
  await _stamp(txn.rawInsert);
}

Future<void> _stamp(_Insert insert) async {
  await insert(
    'INSERT OR REPLACE INTO build_line '
    '(line,main_schema,main_algo,our_algo) VALUES (?,?,?,?)',
    ['rebuild', kFoldedMainSchema, kFoldedMainAlgo, kAlgoVersion],
  );
}
