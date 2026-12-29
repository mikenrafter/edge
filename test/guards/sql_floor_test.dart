import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import '../../tool/sql_floor.dart';

void main() {
  test('sql_floor_rejects_known_new_syntax', () {
    for (final sql in [
      'INSERT INTO a VALUES (1) ON CONFLICT(x) DO UPDATE SET x=2',
      'insert into a values (1) on conflict do nothing',
      'DELETE FROM a RETURNING *',
      'CREATE TABLE a (x, y GENERATED ALWAYS AS (x + 1) STORED)',
      'CREATE TABLE a (x INT) STRICT',
      'SELECT row_number() OVER (ORDER BY x) FROM a',
      'ALTER TABLE a RENAME COLUMN old TO new',
      'ALTER TABLE a DROP COLUMN old',
      'VACUUM /* gap */ INTO ?',
    ]) {
      expect(sqlFloorViolations('lib/foo.dart', "const sql = '$sql';"), isNotEmpty,
          reason: sql);
    }
    expect(sqlFloorViolations('lib/foo.dart',
        "void test(dynamic db) { db.execute('INSERT INTO t VALUES (1) ' "
        "'ON CONFLICT DO NOTHING'); }"), isNotEmpty);
    expect(sqlFloorViolations('lib/foo.dart',
        r'''void test(dynamic db, String table) {
          db.execute('DELETE FROM $table RETURNING id');
        }'''), isNotEmpty);
    expect(sqlFloorViolations('lib/foo.dart', '''
      // VACUUM INTO
      const a = "INSERT OR REPLACE INTO a VALUES ('RETURNING')";
      const b = 'ALTER TABLE old RENAME TO new';
      const c = 'SELECT * FROM a WHERE active=1 -- RETURNING';
      const d = 'CREATE TABLE IF NOT EXISTS a (x INTEGER NOT NULL)';
    '''), isEmpty);
    final export = File('lib/data/db_export.dart').readAsStringSync();
    expect(sqlFloorViolations('lib/data/db_export.dart', export), isEmpty);
    expect(sqlFloorViolations('lib/data/db_export.dart',
        export.replaceFirst('await LocalDb._vacuumIntoSupported(db)', 'true')),
        isNotEmpty);
  });

  test('production_sql_stays_on_the_318_source_floor', () {
    final errors = <String>[];
    for (final file in Directory('lib').listSync(recursive: true, followLinks: false)
        .whereType<File>().where((f) => f.path.endsWith('.dart'))) {
      errors.addAll(sqlFloorViolations(file.path, file.readAsStringSync()));
    }
    expect(errors, isEmpty);
  });
}
