import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  // why: U37 relocates the complete gzip/storage family without changing bytes or behavior.
  // catches: changed thresholds, omitted trailer checks, duplicated wrappers or an old DB detour.
  test('U37 moves the whole gzip family intact and preserves its feature API', () {
    final old = Process.runSync('git', [
      'show',
      // e6484d719 attaches ImportFault.damaged to gzip errors.
      '73f3bd67658704424880f4d3fbe0644563ce4547:lib/import/import_container.dart',
    ]);
    expect(old.exitCode, 0, reason: '${old.stderr}');
    final before = old.stdout as String;
    final moved = File('lib/data/transfer_container.dart');
    expect(moved.existsSync(), isTrue);
    final current = File('lib/import/import_container.dart').readAsStringSync();
    for (final boundaries in [
      ('const int _kFallbackInflatedBytes', '/// CSV files on disk'),
      ('/// Inflate a gzip file into', '/// If [path] is a NOOP full backup'),
    ]) {
      final block = before.substring(
        before.indexOf(boundaries.$1), before.indexOf(boundaries.$2));
      expect(moved.readAsStringSync(), contains(block));
      expect(current, isNot(contains(block)));
    }
    expect(current, contains("export '../data/transfer_container.dart'"));
    final db = File('lib/data/db.dart').readAsStringSync();
    expect(db, contains("import 'transfer_container.dart' show inflateGzip;"));
    expect(db, isNot(contains("import '../import/import_container.dart'")));
  });
}
