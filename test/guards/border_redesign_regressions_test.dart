import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:yaml/yaml.dart';
import '../support/import_rules.dart';

void main() {
  test('R10 every CI suite shard fetches the pinned history', () async {
    final workflow = File('.github/workflows/test.yml').readAsStringSync();
    final suite = workflow.substring(workflow.indexOf('\n  suite:'));
    expect(
      suite.substring(0, suite.indexOf('subosito/flutter-action')),
      contains('fetch-depth: 0'),
    );
  });
  // why: ordered commands alone cannot prove a failed scan stops CI.
  // catches: job-level conditions or error handling and a custom scan shell.
  test('CI runs the source scan between analysis and the edge gate', () {
    final workflow = loadYaml(
      File('.github/workflows/test.yml').readAsStringSync(),
    );
    final checks = workflow['jobs']['checks'] as YamlMap;
    expect(checks.keys, isNot(contains('if')));
    expect(checks.keys, isNot(contains('continue-on-error')));

    const wrapper = 'bash .github/scripts/time_check.sh';
    const scan = '$wrapper scan-controls dart run tool/check_scan_controls.dart';
    final steps = (checks['steps'] as YamlList).whereType<YamlMap>();
    final scanStep = steps.singleWhere((step) => step['run'] == scan);
    expect(scanStep.keys, isNot(contains('shell')));

    final commands = steps
        .where((s) => !s.containsKey('if') && s['continue-on-error'] == null)
        .map((s) => s['run']);
    expect(
      commands,
      containsAllInOrder([
        '$wrapper analyze flutter analyze',
        scan,
        '$wrapper edges dart run tool/check_edges.dart --json',
      ]),
    );
  });

  test('R12 an old import pair is not credit for a new export', () async {
    const edge = 'lib/data/activity_store.dart -> lib/compute/a.dart';
    expect(
      (await ImportRules(
        {
          'lib/data/activity_store.dart':
              "import '../compute/a.dart'; export '../compute/a.dart';",
          'lib/data/rogue.dart': "import 'activity_store.dart';",
        },
        baseline: {edge},
        trustedBaseline: {edge},
      ).violations()),
      isNotEmpty,
    );
  });
  test('R12 reserved later folders cannot forward a main dependency', () async {
    expect(
      (await ImportRules({
        'lib/data/rogue.dart': "import '../lab/bridge.dart';",
        'lib/lab/bridge.dart': "export '../compute/a.dart';",
      }).violations()),
      isNotEmpty,
    );
  });
  for (final directive in [
    "import 'package:%73qflite/sqflite.dart';",
    "import 'safe.dart' if (dart.library.io) 'package:sqflite/sqflite.dart';",
  ]) {
    test(
      'R13 all resolved sqflite arms require a narrow show list: $directive',
      () async {
        expect(
          (await ImportRules({
            'lib/days/core/extra.dart': '$directive final f = deleteDatabase;',
          }).violations()),
          isNotEmpty,
        );
      },
    );
  }
  for (final expression in [
    '(BandBoard._)()',
    'BandBoard._.call()',
    'BandBoard._',
  ]) {
    test(
      'R14 private constructor reference is canonical only: $expression',
      () async {
        expect(
          (await ImportRules({
            'lib/band/core/band_board.dart':
                'final class BandBoard { BandBoard._(); } final bandBoard = BandBoard._(); final extra = $expression;',
          }).violations()),
          isNotEmpty,
        );
      },
    );
  }
  test('R16 public owner entry can export its selected private type', () async {
    expect(
      (await ImportRules({
        'lib/days/days.dart': "import '../store/store.dart' show T;",
        'lib/store/store.dart': "export 'details.dart' show T;",
        'lib/store/details.dart': 'class T {}',
      }).violations()),
      isEmpty,
    );
  });
}
