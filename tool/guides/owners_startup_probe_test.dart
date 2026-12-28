import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/data/transaction_hooks.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  test(
    'R1 manual Flutter start registers before its first transaction',
    () async {
      expect(MainTransactionHooks.registered, isTrue);
      sqfliteFfiInit();
      final db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
      try {
        await db.transaction(
          (txn) => txn.execute('CREATE TABLE probe (value INTEGER)'),
        );
      } finally {
        await db.close();
      }
    },
  );
}
