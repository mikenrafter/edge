import 'dart:io';
import 'package:flutter_test/flutter_test.dart';

const _base = 'f30e532c0eda2e0fb0704c0b4463c4be057ff308';

String _before(String path) {
  // e6484d719 adds ImportFault and translated failure details. Pin only
  // import_container to the incoming file. CSV and coach pins stay intact.
  const incoming = '73f3bd67658704424880f4d3fbe0644563ce4547';
  final ref = path == 'lib/import/import_container.dart' ? incoming : _base;
  final result = Process.runSync('git', ['show', '$ref:$path']);
  expect(result.exitCode, 0, reason: '${result.stderr}');
  return result.stdout as String;
}

String _between(String text, String start, String end) =>
    text.substring(text.indexOf(start), text.indexOf(end));

void main() {
  test('U37 moves complete sniff/types and CSV blocks byte-identically', () {
    for (final row in [
      ('lib/import/import_container.dart', 'lib/data/transfer_types.dart',
        '/// What the first bytes', '/// The header row every NOOP'),
      ('lib/import/journal_csv_import.dart', 'lib/data/csv_parser.dart',
        '/// RFC 4180 reader:', '/// True for a real calendar day'),
    ]) {
      final moved = File(row.$2);
      expect(moved.existsSync(), isTrue, reason: 'U37 extracts ${row.$2}');
      final block = _between(_before(row.$1), row.$3, row.$4);
      expect(moved.readAsStringSync(), contains(block));
      expect(File(row.$1).readAsStringSync(), isNot(contains(block)),
          reason: 'one declaration, with the old API re-exported');
    }
  });

  test('U37 keeps every remaining import-container helper unchanged', () {
    const path = 'lib/import/import_container.dart';
    const marker = '/// The header row every NOOP';
    var before = _before(path);
    // Owner's listed-adapter choice moves these byte-pinned blocks too.
    for (final boundaries in [
      ('const int _kFallbackInflatedBytes', '/// CSV files on disk'),
      ('/// Inflate a gzip file into', '/// If [path] is a NOOP full backup'),
    ]) {
      before = before.replaceFirst(_between(before, boundaries.$1, boundaries.$2), '');
    }
    final after = File(path).readAsStringSync();
    expect(after.substring(after.indexOf(marker)),
        before.substring(before.indexOf(marker)));
  });

  test('U37 default has one value and its existing CoachConfig API remains', () {
    final moved = File('lib/platform/coach_defaults.dart');
    expect(moved.existsSync(), isTrue);
    final value = RegExp(r"defaultBaseUrl = ('[^']*');")
        .firstMatch(_before('lib/coach/coach_config.dart'))!.group(1)!;
    expect(moved.readAsStringSync(), contains('kDefaultCoachBaseUrl = $value;'));
    expect(File('lib/coach/coach_config.dart').readAsStringSync(),
        contains('defaultBaseUrl = kDefaultCoachBaseUrl;'));
  });

  test('U37 data uses leaves and the approved same-folder gzip adapter', () {
    final db = File('lib/data/db.dart').readAsStringSync();
    expect(db, contains("import 'transfer_container.dart' show inflateGzip;"));
    expect(db, isNot(contains("import '../import/import_container.dart'")));
    expect(db, isNot(contains('CoachDb')),
        reason: 'LocalDb owns maintenance reader invalidation');
    expect(File('lib/data/food_csv_import.dart').readAsStringSync(),
        isNot(contains('../import/journal_csv_import.dart')));
    expect(File('lib/data/backup_extras.dart').readAsStringSync(),
        isNot(contains('../coach/coach_config.dart')));
  });
}
