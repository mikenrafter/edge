import 'dart:async';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:openstrap_edge/coach/coach_db.dart';
import 'package:openstrap_edge/data/db.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tmp;
  late String oldName;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
  });
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await CoachDb.close();
    await LocalDb.close();
    oldName = LocalDb.dbName;
    tmp = await Directory.systemTemp.createTemp('maintenance_reader_');
    LocalDb.dbName = p.join(tmp.path, 'synthetic.db');
    await LocalDb.instance;
  });
  tearDown(() async {
    await CoachDb.close();
    await LocalDb.close();
    LocalDb.dbName = oldName;
    await tmp.delete(recursive: true);
  });

  for (final bloated in [false, true]) {
    test('U37 ${bloated ? 'bloated' : 'explicit'} vacuum awaits readers and reopens coach', () async {
      final db = await LocalDb.instance;
      // Real free pages make the threshold-driven path execute VACUUM too.
      await db.execute('CREATE TABLE maintenance_probe (value BLOB)');
      await db.execute('INSERT INTO maintenance_probe VALUES (zeroblob(262144))');
      await db.delete('maintenance_probe');
      final reader = await CoachDb.debugReader();
      await reader.rawQuery('SELECT 1');
      final entered = Completer<void>();
      final release = Completer<void>();
      final unregister = LocalDb.registerMaintenanceReader(() async {
        entered.complete();
        await release.future;
      });
      var complete = false;
      final operation = (bloated
          ? LocalDb.vacuumIfBloated(minFreeBytes: 1)
          : LocalDb.vacuumAndCheckpoint()).then((result) {
        expect(bloated ? (result as int) > 0 : result == true, isTrue);
        complete = true;
      });
      addTearDown(() async {
        if (!release.isCompleted) release.complete();
        unregister();
        await operation;
      });
      await entered.future.timeout(const Duration(seconds: 10));
      expect(reader.isOpen, isFalse);
      expect(complete, isFalse, reason: 'maintenance must await every closer');
      release.complete();
      await operation;
      final reopened = await CoachDb.debugReader();
      expect(identical(reader, reopened), isFalse);
      expect(await reopened.rawQuery('SELECT 1 AS alive'), [{'alive': 1}]);
    });
  }

  test('U37 unregister is repeatable and a closer failure is not swallowed', () async {
    var calls = 0;
    final unregister = LocalDb.registerMaintenanceReader(() async {
      calls++;
      throw StateError('reader close failed');
    });
    addTearDown(unregister);
    await expectLater(LocalDb.vacuumAndCheckpoint(), throwsStateError);
    expect(calls, 1);
    unregister();
    unregister();
    expect(await LocalDb.vacuumAndCheckpoint(), isTrue);
    expect(calls, 1);
  });
}
