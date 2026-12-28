import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/data/db.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'support/widget_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('separate widget fixtures never inherit the previous store', () async {
    sqfliteFfiInit();
    final previousFactory = databaseFactory;
    final previousName = LocalDb.dbName;
    final control = await Directory.systemTemp.createTemp('widget-control-');
    databaseFactory = databaseFactoryFfi;
    LocalDb.dbName = p.join(control.path, 'control.db');
    final controlName = LocalDb.dbName;
    try {
      final closeFirst = await openIsolatedWidgetStore();
      final first = await LocalDb.instance;
      final firstPath = first.path;
      try {
        await first.execute('CREATE TABLE fixture_seed (value TEXT)');
      } finally {
        await closeFirst();
      }
      expect(LocalDb.dbName, controlName);
      final closeSecond = await openIsolatedWidgetStore();
      final second = await LocalDb.instance;
      try {
        expect(await second.rawQuery(
            "SELECT name FROM sqlite_master WHERE name='fixture_seed'"), isEmpty);
        expect(second.path, isNot(firstPath));
        expect(second.path, isNot(controlName));
        expect(await File(firstPath).exists(), isFalse);
      } finally {
        await closeSecond();
      }
      expect(LocalDb.dbName, controlName);
    } finally {
      await LocalDb.close();
      LocalDb.dbName = previousName;
      databaseFactory = previousFactory;
      await control.delete(recursive: true);
    }
  });
}
