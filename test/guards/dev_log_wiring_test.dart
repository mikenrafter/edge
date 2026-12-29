import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:flutter_test/flutter_test.dart';

class _RepairCalls extends RecursiveAstVisitor<void> {
  final arguments = <String>[];

  @override
  void visitMethodInvocation(MethodInvocation node) {
    if (node.methodName.name == 'repairStoreOnOpen') {
      arguments.add(node.argumentList.arguments.last.toSource());
    }
    super.visitMethodInvocation(node);
  }
}

void main() {
  // Flutter tests run with kDebugMode true. A hard-coded true looks identical
  // at runtime but would also create the log in release and profile builds.
  test('only debug builds request dev tables on live open', () {
    final calls = _RepairCalls();
    parseString(content: File('lib/data/db.dart').readAsStringSync())
        .unit.accept(calls);
    expect(calls.arguments, ['dev: kDebugMode']);
  });
}
