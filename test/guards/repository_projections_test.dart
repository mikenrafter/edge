import 'dart:convert';
import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../tool/borders/engine.dart' show Area, resolveTarget;

const _core = 'lib/days/core/';
const _repo = 'lib/data/local_repository_impl.dart';
const _owners = {
  'absence_notes': (
    'onehz_pipeline',
    ['kUnknownAbsenceNote', 'needInputNote', 'skinTempAbsentNote'],
  ),
  'staging_provenance': ('staging_provenance', ['stagingProvenanceOf']),
  'profile': (
    'profile',
    [
      'Profile',
      'plausibleAgeYears',
      'plausibleWeightKg',
      'plausibleHeightCm',
      'bmiOf',
      'workoutSex',
    ],
  ),
  'manual_zones': (
    'hr_max',
    [
      'validManualZoneBounds',
      'manualZoneBoundsFromProfile',
      'kHrFloorBpm',
      'kHrHardCeilBpm',
    ],
  ),
  'hr_max': (
    'hr_max',
    [
      'estimatedMaxHr',
      'hrCeilingForAge',
      'zonesAreMeasured',
      'smoothedMaxHr',
      'smoothedMinHr',
      'cadenceAwareMaxHrAt',
      'RollingMaxHr',
    ],
  ),
  'skin_temp_policy': (
    'derivation_engine',
    ['kGen4TempCutover', 'skinTempAdmittedDates', 'isLegacyGen4Temp'],
  ),
};

CompilationUnit _unit(String path) =>
    parseString(content: File(path).readAsStringSync()).unit;

// Inspect the complete dependency closure, including parts, re-exports and
// inactive conditional branches. A directory name alone cannot prove purity.
Set<String> _forbidden(String root, String Function(String) read) {
  final seen = <String>{};
  final bad = <String>{};
  void walk(String path) {
    if (!seen.add(path)) return;
    for (final d in parseString(content: read(path)).unit.directives) {
      for (final literal in switch (d) {
        NamespaceDirective() => [d.uri, ...d.configurations.map((c) => c.uri)],
        PartDirective() => [d.uri],
        _ => <StringLiteral>[],
      }) {
        final to = resolveTarget(path, literal.stringValue!);
        if (to.startsWith('dart:') && to != 'dart:io' && to != 'dart:ui') {
          continue;
        }
        if (Area(to).core) {
          walk(to);
        } else {
          bad.add('$path -> $to');
        }
      }
    }
  }

  walk(root);
  return bad;
}

Set<String> _names(CompilationUnit unit) => {
  for (final node in unit.declarations)
    if (node is FunctionDeclaration)
      node.name.lexeme
    else if (node is TopLevelVariableDeclaration)
      ...node.variables.variables.map((v) => v.name.lexeme)
    else if (node is ClassDeclaration)
      node.namePart.typeName.lexeme,
};

Set<String> _imports(String file) => {
  for (final d in _unit(file).directives.whereType<ImportDirective>())
    resolveTarget(file, d.uri.stringValue!),
};

void main() {
  test('projection_leaves_have_no_reverse_path', () {
    const bridge = '${_core}bridge.dart';
    const root = '${_core}root.dart';
    for (final (target, route) in [
      ('lib/compute/profile.dart', "export '../../compute/profile.dart';"),
      ('lib/data/db.dart', "import 'package:openstrap_edge/data/db.dart';"),
      (
        'package:openstrap_analytics/onehz.dart',
        "import 'dart:math' if (dart.library.io) 'package:openstrap_analytics/onehz.dart';",
      ),
      (
        'package:flutter/foundation.dart',
        "import 'package:flutter/foundation.dart';",
      ),
    ]) {
      for (final hop in ['import', 'export', 'part']) {
        final files = {root: "$hop 'bridge.dart';", bridge: route};
        expect(_forbidden(root, (p) => files[p]!), {'$bridge -> $target'});
      }
    }
    for (final path in [
      for (final name in _owners.keys) '$_core$name.dart',
      'lib/band/core/wearable_mask.dart',
    ]) {
      expect(File(path).existsSync(), isTrue, reason: path);
      expect(
        _forbidden(path, (p) => File(p).readAsStringSync()),
        isEmpty,
        reason: path,
      );
    }
  });

  for (final MapEntry(key: name, value: (old, names)) in _owners.entries) {
    test('single owner and compatibility export for $name', () {
      final path = '$_core$name.dart';
      final prior = 'lib/compute/$old.dart';
      final shell = _unit(prior);
      expect(_names(shell).intersection(names.toSet()), isEmpty, reason: prior);
      expect(
        shell.directives.whereType<ExportDirective>().map(
          (d) => resolveTarget(prior, d.uri.stringValue!),
        ),
        contains(path),
      );
      expect(_names(_unit(path)), containsAll(names));
    });
  }

  test('repository uses the projection leaves and retires exhausted pairs', () {
    final inventory =
        jsonDecode(
              File('test/guards/import_baseline.json').readAsStringSync(),
            )['edges']
            as Map;
    for (final (from, to) in [
      for (final name in [
        'onehz_pipeline',
        'staging_provenance',
        'profile',
        'derivation_engine',
        'hr_max',
        'inputs/canonical',
      ])
        (_repo, 'lib/compute/$name.dart'),
      ('lib/compute/profile.dart', 'lib/compute/hr_max.dart'),
      ('lib/compute/hr_max.dart', 'lib/compute/profile.dart'),
    ]) {
      expect(_imports(from), isNot(contains(to)), reason: from);
      expect(
        (inventory[from] as List?) ?? const [],
        isNot(contains(to)),
        reason: from,
      );
    }
    expect(
      _imports(_repo),
      containsAll([
        for (final name in [
          'absence_notes',
          'staging_provenance',
          'profile',
          'hr_max',
        ])
          '$_core$name.dart',
      ]),
    );
    expect(_imports(_repo), contains('lib/band/core/wearable_mask.dart'));
    expect(
      _names(_unit('lib/compute/hr_max.dart')),
      containsAll(['trainingZones', '_manualZones']),
    );
    expect(
      _imports('lib/compute/derivation_engine.dart'),
      contains('${_core}skin_temp_policy.dart'),
    );
  });
}
