// D0 preserves legacy writes. D18/B4 add judgment and late-reading work
// here, inside main's supplied transaction; main never imports this file.
import 'package:sqflite/sqflite.dart' show Transaction;

Future<void> dayStored(Transaction txn, String dayId) async {}
Future<void> activityReviewed(Transaction txn, Set<String> days) async {}
Future<void> syncCommitted(Transaction txn) async {}
