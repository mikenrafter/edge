import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:openstrap_edge/data/open_schema.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const _db = 'lib/data/db.dart';
const _part = 'db_schema_devices.dart';
const _steps = [
  'CreateEcgTables',
  'CreateStepCalibration',
  'EnsureLiveStepCalibrationCounterVersion',
  'CreateVendorSleepEpoch',
  'CreateImportedMeasurement',
  'CreateDevice',
  'CreateObservation',
  'CreateImportedWorkout',
  'CreateExternalHr',
  'CreateLiveCoverage',
  'CreateDeviceCoverage',
  'CreateSignalPriority',
  'EnsureLiveCoverageSource',
  'EnsureLiveCoverageDeviceId',
];

class _Sql extends RecursiveAstVisitor<void> {
  final arguments = <Expression>[];
  @override
  void visitMethodInvocation(MethodInvocation node) {
    if (node.methodName.name == 'execute') {
      arguments.add(node.argumentList.arguments.first);
    }
    super.visitMethodInvocation(node);
  }
}

Map<String, MethodDeclaration> _methods(CompilationUnit unit) => {
  for (final c in unit.declarations.whereType<ClassDeclaration>())
    if (c.namePart.typeName.lexeme == 'LocalDb')
      for (final m
          in (c.body as BlockClassBody).members.whereType<MethodDeclaration>())
        m.name.lexeme: m,
};

List<String> _tokens(AstNode node) {
  final result = <String>[];
  var t = node.beginToken;
  while (true) {
    if (t.lexeme == 'LocalDb' &&
        t.next?.lexeme == '.' &&
        t.next?.next?.lexeme == '_addColumnIfMissing') {
      t = t.next!.next!;
    }
    result.add(t.lexeme);
    if (t == node.endToken) return result;
    t = t.next!;
  }
}

void main() {
  test('device_ddl_uses_existing_literal_sql_and_one_handle', () async {
    final pinned = Process.runSync('git', [
      'show',
      'cb34e2588992f5c921f8f87395ece7e5bcf4c1d6:$_db',
    ]);
    expect(pinned.exitCode, 0);
    final before = _methods(parseString(content: pinned.stdout as String).unit);
    final source = File(_db).readAsStringSync();
    final unit = parseString(content: source).unit;
    expect(
      unit.directives.whereType<PartDirective>().map((d) => d.uri.stringValue),
      contains(_part),
    );
    final helpers = File('lib/data/$_part').readAsStringSync();
    List<String> errors(String parent, String part) {
      final problems = <String>[];
      final after = _methods(parseString(content: parent).unit);
      final parsed = parseString(content: part).unit;
      final sql = _Sql();
      parsed.accept(sql);
      if (sql.arguments.length != 28 ||
          sql.arguments.any((a) => a is! StringLiteral)) {
        problems.add('SQL');
      }
      final functions = {
        for (final f in parsed.declarations.whereType<FunctionDeclaration>())
          f.name.lexeme: f.functionExpression,
      };
      if (functions.length != _steps.length) problems.add('count');
      for (final step in _steps) {
        final name = '_${step[0].toLowerCase()}${step.substring(1)}';
        final target = '_ldb$step';
        final prior = before[name]!;
        final wrapper = after[name]!;
        final f = functions[target]!;
        if (!listEquals(_tokens(prior.body), _tokens(f.body))) {
          problems.add('body $step');
        }
        final constants = [
          if (step == 'CreateLiveCoverage' ||
              step == 'EnsureLiveCoverageSource')
            'kStepSourceBand',
          if (step == 'CreateLiveCoverage' ||
              step == 'EnsureLiveCoverageDeviceId')
            'kPrimaryDeviceId',
        ];
        final signature = prior.parameters!.parameters.single.toSource();
        final expected = [signature, for (final c in constants) 'String $c'];
        final actual = f.parameters!.parameters
            .map((p) => p.toSource())
            .toList();
        if (wrapper.parameters!.parameters.single.toSource() != signature ||
            !listEquals(expected, actual)) {
          problems.add('parameters $step');
        }
        final call =
            (wrapper.body as ExpressionFunctionBody).expression
                as MethodInvocation;
        final args = call.argumentList.arguments
            .map((a) => a.toSource())
            .toList();
        if (call.methodName.name != target ||
            call.target != null ||
            !listEquals(args, ['db', ...constants])) {
          problems.add('handle $step');
        }
      }
      return problems;
    }

    expect(errors(source, helpers), isEmpty);
    expect(
      errors(
        source,
        helpers.replaceFirst('idx_coverage_window', 'idx_changed'),
      ),
      contains('body CreateDeviceCoverage'),
    );
    final probe = _Sql();
    parseString(content: helpers).unit.accept(probe);
    final literal = probe.arguments.first;
    expect(
      errors(source, helpers.replaceRange(literal.offset, literal.end, 'sql')),
      contains('SQL'),
    );
    expect(
      errors(
        source.replaceFirst(
          '_ldbCreateEcgTables(db)',
          '_ldbCreateEcgTables(other)',
        ),
        helpers,
      ),
      contains('handle CreateEcgTables'),
    );

    sqfliteFfiInit();
    final db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    addTearDown(db.close);
    final trace = <String>[];
    final failure = StateError('second');
    await expectLater(
      createSchema(db, [
        (d) async {
          expect(d, same(db));
          trace.add('first');
        },
        (d) async {
          expect(d, same(db));
          trace.add('second');
          throw failure;
        },
        (d) async {
          trace.add('third');
        },
      ]),
      throwsA(same(failure)),
    );
    expect(trace, ['first', 'second']);
  });
}
