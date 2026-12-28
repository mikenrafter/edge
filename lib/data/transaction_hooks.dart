// LocalDb owns these named slots. Startup must register before writes.
import 'package:sqflite/sqflite.dart';
import 'package:flutter/foundation.dart' show debugPrint;

typedef DayStoredHook = Future<void> Function(Transaction txn, String dayId);
typedef ActivityReviewedHook =
    Future<void> Function(Transaction txn, Set<String> days);
typedef SyncCommittedHook = Future<void> Function(Transaction txn);

final class MissingTransactionHook implements Exception {
  const MissingTransactionHook(this.name);
  final String name;
  @override
  String toString() => 'MissingTransactionHook($name)';
}

abstract final class MainTransactionHooks {
  static DayStoredHook? dayStored;
  static ActivityReviewedHook? activityReviewed;
  static SyncCommittedHook? syncCommitted;
  static Object? _registration;
  static Object? get owner => _registration;
  static bool get registered =>
      dayStored != null && activityReviewed != null && syncCommitted != null;

  static Object register({
    required DayStoredHook day,
    required ActivityReviewedHook activity,
    required SyncCommittedHook sync,
    required Object owner,
  }) {
    final token = owner;
    _registration = token;
    dayStored = day;
    activityReviewed = activity;
    syncCommitted = sync;
    return token;
  }

  static bool unregister(Object token) {
    if (!identical(_registration, token)) return false;
    _registration = null;
    dayStored = null;
    activityReviewed = null;
    syncCommitted = null;
    return true;
  }

  static T require<T>(T? hook, String name) {
    if (hook != null) return hook;
    debugPrint('[transaction-hook] refused: missing $name');
    throw MissingTransactionHook(name);
  }
}
