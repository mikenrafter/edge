import 'dart:async';
import 'package:sqflite/sqflite.dart' show Database, Transaction;

bool get insideStoreTransaction => Zone.current[#storeTransaction] == true;

/// Main and owners use the same transaction-local marker, without another lock.
extension StoreTransactionScope on Database {
  Future<T> scopedTransaction<T>(
    Future<T> Function(Transaction) body, {
    bool? exclusive,
  }) => transaction(
    (txn) => runZoned(() => body(txn), zoneValues: {#storeTransaction: true}),
    exclusive: exclusive,
  );
}
