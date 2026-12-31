import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../tool/borders/engine.dart' show resolveTarget;

const _db = 'lib/data/db.dart';
Set<String> _imports(String path, String source) => {
  for (final d in parseString(
    content: source,
  ).unit.directives.whereType<ImportDirective>())
    resolveTarget(path, d.uri.stringValue!),
};

void main() {
  test('db_imports_each_policy_from_its_only_leaf', () {
    final db = File(_db).readAsStringSync();
    for (final name in ['step_calibration_fit', 'sleep_profile_policy']) {
      final leaf = 'lib/days/core/$name.dart';
      final facade = 'lib/compute/$name.dart';
      final targets = _imports(_db, db);
      expect(targets, contains(leaf));
      expect(targets, isNot(contains(facade)));
      final detour = db.replaceAll(
        'days/core/$name.dart',
        'compute/$name.dart',
      );
      expect(_imports(_db, detour).intersection({leaf, facade}), {facade});
      final text = File(leaf).readAsStringSync();
      expect(
        _imports(leaf, text),
        name == 'sleep_profile_policy'
            ? {'dart:convert', 'dart:math'}
            : <String>{},
      );
      // e8beb68bd adds link-drop refusal. 0ac6cd0b7 drops isFinished and
      // isLegacy. Check both sides of the split against the complete inputs.
      final old = Process.runSync('git', [
        'show',
        '73f3bd67658704424880f4d3fbe0644563ce4547:$facade',
      ]);
      expect(old.exitCode, 0);
      final original = parseString(
        content: old.stdout as String,
      ).unit.declarations;
      final count = name == 'sleep_profile_policy'
          ? original.length
          : original.indexWhere(
              (n) =>
                  n is ClassDeclaration &&
                  n.namePart.typeName.lexeme == 'StepCategoryBand',
            );
      expect(count, greaterThan(0));
      final moved = parseString(content: text).unit.declarations;
      expect(
        moved.map((n) => n.toSource()),
        original.take(count).map((n) => n.toSource()),
      );
      final shim = parseString(content: File(facade).readAsStringSync()).unit;
      expect(
        shim.directives.whereType<ExportDirective>().map(
          (d) => resolveTarget(facade, d.uri.stringValue!),
        ),
        contains(leaf),
      );
      expect(
        shim.declarations.map((n) => n.toSource()),
        original.skip(count).map((n) => n.toSource()),
      );
    }
  });
}
