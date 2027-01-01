import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/store/core/numbers.dart';
import 'package:openstrap_edge/store/core/schema_upgrade.dart';

class _Upgrade extends RecursiveAstVisitor<void> {
  final bodies = <Block>[];
  @override
  void visitNamedExpression(NamedExpression node) {
    if (node.name.label.name == 'onUpgrade') {
      bodies.add(((node.expression as FunctionExpression).body as BlockFunctionBody).block);
    }
    super.visitNamedExpression(node);
  }
}

Block _upgrade(String source) {
  final visitor = _Upgrade();
  parseString(content:source).unit.accept(visitor);
  expect(visitor.bodies,hasLength(1));
  return visitor.bodies.single;
}

List<String> _tokens(AstNode node) {
  final result = <String>[];
  var token = node.beginToken;
  while (true) {
    result.add(token.lexeme);
    if (token == node.endToken) return result;
    token = token.next!;
  }
}

void main() {
  test('every selected step is registered; historical SQL bodies stay intact', () {
    final pinned = Process.runSync('git',['show',
      '028711d038f2ed169ae3a1036c34b21083c589e3:lib/data/db.dart']);
    expect(pinned.exitCode,0);
    final old = _upgrade(pinned.stdout as String);
    final current = _upgrade(File('lib/data/db.dart').readAsStringSync());
    final before = {for (final s in old.statements.whereType<IfStatement>())
      ((s.expression as BinaryExpression).rightOperand as IntegerLiteral).value!:s.thenStatement};
    // 49d5f8465 creates beat_ts_ms before the step 44 archive replay.
    final main = Process.runSync('git', [
      'show', '73f3bd67658704424880f4d3fbe0644563ce4547:lib/data/db.dart',
    ]);
    expect(main.exitCode, 0);
    before[44] = _upgrade(main.stdout as String).statements
        .whereType<IfStatement>()
        .singleWhere((s) => s.expression.toSource() == 'oldV < 44')
        .thenStatement;
    // Main's step 67 is our 98.
    final pauses = Process.runSync('git', [
      'show', '7d36070ac5d32a4f0256e1b76e794eca8d71e5cd:lib/data/db.dart',
    ]);
    expect(pauses.exitCode, 0);
    before[98] = _upgrade(pauses.stdout as String).statements
        .whereType<IfStatement>()
        .singleWhere((s) => s.expression.toSource() == 'oldV < 67')
        .thenStatement;
    final after = <int,Statement>{};
    for (final s in current.statements.whereType<IfStatement>()) {
      final condition = s.expression;
      expect(condition,isA<MethodInvocation>());
      final call = condition as MethodInvocation;
      expect(call.target!.toSource(),'selected');
      expect(call.methodName.name,'contains');
      final version = (call.argumentList.arguments.single as IntegerLiteral).value!;
      expect(after, isNot(contains(version)),reason:'duplicate step $version');
      after[version] = s.thenStatement;
    }
    expect(after.keys,before.keys);
    for (final version in before.keys) {
      expect(_tokens(after[version]!),_tokens(before[version]!),reason:'step $version');
    }
    // 97 and 99 mark our builds and have no body.
    expect(kSchemaSteps.map((s)=>s.ours),[...[...after.keys,97,99]..sort()]);
    expect(kSchemaSteps.last.ours,kStoreSchemaVersion);
    for (final step in kSchemaSteps) {
      if (step.ours <= kMainNumbers.sharedSchema) {
        expect(step.main,step.ours);
      }
    }
    expect({
      for (final step in kSchemaSteps)
        if (step.ours > kMainNumbers.sharedSchema && step.main != null)
          step.ours: step.main,
    }, {
      for (final pair in kMainNumbers.schema) pair.ours: pair.main,
    }, reason: 'post-shared origins must match the signed number registry');
    final source = current.toSource();
    expect(source.indexOf('SchemaUpgrade.prepare'),lessThan(source.indexOf('selected.contains')));
    expect(source.indexOf('plan.remap(db)'),greaterThan(source.lastIndexOf('selected.contains')));
    expect(source.indexOf('markBuildLine(db)'),greaterThan(source.indexOf('plan.remap(db)')));
  });
}
