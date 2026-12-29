// Exercise the CLI plugin loader as well as the ownership rule. A missing
// registration must fail even when the production tree is completely clean.
import 'dart:convert';
import 'dart:io';

Future<void> main() async {
  final scratch = await Directory.systemTemp.createTemp('edge-sql-rule-');
  try {
    void write(String path, String body) {
      File('${scratch.path}/$path')
        ..createSync(recursive: true)
        ..writeAsStringSync(body);
    }

    write('pubspec.yaml', '''
name: ownership_probe
environment:
  sdk: ^3.11.4
dependencies:
  sqflite_common: 2.5.8
''');
    final config = File('analysis_options.yaml').readAsStringSync();
    final plugin = RegExp(
      r'^plugins:\s*\n  edge_storage_rules:\s*\n    path: ([^\n]+)',
      multiLine: true,
    ).firstMatch(config);
    if (plugin == null) throw StateError('SQL ownership plugin is not enabled');
    final path = Directory(plugin[1]!).absolute.path;
    write('analysis_options.yaml', '''
plugins:
  edge_storage_rules:
    path: $path
''');
    write('lib/store/core/tables.dart', '''
class StoredTable {
  const StoredTable(String name);
}
const marker = StoredTable('build_line');
const log = StoredTable('dev_log');
''');
    write('lib/days/core/tables.dart', '''
import '../../store/core/tables.dart';
const outcome = StoredTable('day_outcome');
''');
    write('lib/data/keys.dart', '''
const key = 'day_result';
const table = 'dev_log';
const marker = 'build_line';
const sql = 'SELECT * FROM decoded_onehz';
''');

    const cases = <String, List<String>>{
      'lib/data/main.dart': [
        "db.rawQuery('SELECT * FROM day_result');",
        "db.rawQuery('SELECT * FROM dev_log'); // reject",
        "db.query(keys.marker); // reject",
        "final read = db.query;",
        "read(keys.table); // reject",
        "final alias = read;",
        "alias.call(keys.marker); // reject",
        "read(keys.key);",
        "forwardToOwner(db.rawQuery);",
        "final hidden = keys.table;",
        "db.query(hidden); // reject",
        "db.execute('CREATE TEMP TABLE dev_log(id INTEGER)'); // reject",
        "db.execute('CREATE TABLE refs(k REFERENCES dev_log(id))'); // reject",
        "db.execute('CREATE INDEX restricted ON dev_log(at_ms)'); // reject",
        "db.execute('CREATE TRIGGER t AFTER INSERT ON dev_log BEGIN SELECT 1; END'); // reject",
        "db.rawQuery('WITH dev_log AS (SELECT 1) SELECT * FROM main.dev_log'); // reject",
        "db.rawQuery('WITH anon AS (SELECT 1) SELECT * FROM anon');",
        "db.rawQuery('SELECT * FROM ' + keys.table); // reject",
        "db.execute('CREATE VIEW v_x AS SELECT * FROM [day_outcome]'); // reject",
        "db.rawQuery('SELECT 1 FROM journal j, main.dev_log AS d'); // reject",
        "db.rawQuery('SELECT 1 FROM journal /* JOIN dev_log */');",
        "db.rawQuery(\"SELECT 'dev_log' FROM journal\");",
      ],
      'lib/days/writer.dart': [
        "db.insert('day_outcome', {});",
        r"db.rawQuery('SELECT * FROM day_outcome $sql'); // reject",
        "db.rawQuery('SELECT * FROM day_outcome ' + sql); // reject",
        "db.rawQuery('WITH RECURSIVE seq(x) AS (SELECT 1) SELECT * FROM seq');",
        "db.rawQuery('WITH seq(x) AS (SELECT 1) SELECT * FROM seq');",
        "db.rawQuery('WITH a(x,y) AS (SELECT 1,2), b(z) AS (SELECT y FROM a) SELECT * FROM b');",
        "db.query('day_result'); // reject",
        "db.rawQuery(keys.sql); // reject",
        r"db.rawQuery('SELECT * FROM ${keys.table}'); // reject",
        "db.execute('CREATE VIEW v_x AS SELECT * FROM day_result'); // reject",
        "db.rawQuery('SELECT * FROM ' 'BUILD_LINE'); // reject",
        "db.rawQuery('SELECT * FROM main.\"dev_log\"'); // reject",
        "db.rawQuery('SELECT * FROM day_outcome WHERE id IN (SELECT id FROM sessions)'); // reject",
        "db.rawQuery(sql); // reject",
        r"db.rawQuery('$sql'); // reject",
        "final local = 'day_outcome';",
        "db.query(local);",
        r"db.rawQuery('SELECT * FROM $sql'); // reject",
        "db.rawQuery('SELECT * FROM day_outcome JOIN build_line ON 1'); // reject",
        "final other = db.query; // reject",
        "other('day_outcome');",
        "db.rawQuery('WITH tmp AS (SELECT * FROM day_result) SELECT * FROM tmp'); // reject",
        "final callback = db.rawQuery; // reject",
        "callback('SELECT * FROM dev_log'); // reject",
        "db.delete(keys.key); // reject",
        "db.rawQuery('SELECT * FROM day_outcome WHERE id = ?', [7]);",
        "db.rawQuery('SELECT * FROM day_outcome WHERE id = 1');",
        "db.execute('CREATE TABLE IF NOT EXISTS rogue(id INTEGER)'); // reject",
      ],
      'lib/store/reader.dart': [
        "db.rawQuery('SELECT * FROM build_line');",
        "db.query(keys.table);",
        "db.query('day_outcome'); // reject",
        "db.rawQuery('SELECT * FROM v_daily'); // reject",
        "db.rawQuery('SELECT * FROM ' + keys.key); // reject",
        "db.rawQuery('SELECT * FROM journal AS j JOIN dev_log AS d ON 1'); // reject",
      ],
    };
    final expected = <String>{};
    for (final file in cases.entries) {
      final lines = [
        "import '../data/keys.dart' as keys;",
        "import 'package:sqflite_common/sqlite_api.dart';",
        'void forwardToOwner(Function query) {}',
        'void check(DatabaseExecutor db, String sql) {',
        ...file.value,
        '}',
      ];
      write(file.key, lines.join('\n'));
      for (var i = 0; i < lines.length; i++) {
        if (lines[i].endsWith('// reject')) {
          expected.add('${file.key}:${i + 1}');
        }
      }
    }

    Future<ProcessResult> run(List<String> args) => Process.run(
      Platform.resolvedExecutable,
      args,
      workingDirectory: scratch.path,
    );
    final get = await run(['pub', 'get', '--offline']);
    if (get.exitCode != 0) throw StateError('${get.stdout}${get.stderr}');
    final result = await run(['analyze', '--format=machine']);
    final seen = <String>{};
    final other = <String>[];
    for (final line in const LineSplitter().convert(result.stdout as String)) {
      final fields = line.split('|');
      if (fields.length < 5) continue;
      if (fields[2].toLowerCase().endsWith('sql_ownership')) {
        final file = fields[3].substring(scratch.path.length + 1);
        seen.add('$file:${fields[4]}');
      } else if (fields.first == 'ERROR' || fields.first == 'WARNING') {
        other.add(line);
      }
    }
    if (seen.difference(expected).isNotEmpty ||
        expected.difference(seen).isNotEmpty ||
        other.isNotEmpty) {
      throw StateError(
        'Missing ${expected.difference(seen)}, '
        'unexpected ${seen.difference(expected)}\n${result.stdout}\n${result.stderr}',
      );
    }
    stdout.writeln(
      'SQL ownership plugin caught exactly ${seen.length} violations.',
    );
  } finally {
    await scratch.delete(recursive: true);
  }
}
