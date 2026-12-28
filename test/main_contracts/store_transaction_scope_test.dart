import 'dart:io';
import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:flutter_test/flutter_test.dart';

class _Transactions extends RecursiveAstVisitor<void> {
  final bare = <String>[];
  @override
  void visitMethodInvocation(MethodInvocation node) {
    if (const {
      'transaction',
      'readTransaction',
    }.contains(node.methodName.name)) {
      bare.add(node.toSource());
    }
    super.visitMethodInvocation(node);
  }
}

void main() {
  test(
    'D2 main tracks transaction scope so StoreGate cannot deadlock on reentry',
    () {
      for (final file in Directory(
        'lib',
      ).listSync(recursive: true).whereType<File>()) {
        if (!file.path.endsWith('.dart') ||
            file.path == 'lib/store/core/transaction_scope.dart') {
          continue;
        }
        final visitor = _Transactions();
        parseString(content: file.readAsStringSync()).unit.accept(visitor);
        expect(visitor.bare, isEmpty, reason: file.path);
      }
      final control = _Transactions();
      parseString(
        content: 'void bad(dynamic db) { db.transaction((tx) async {}); }',
      ).unit.accept(control);
      expect(control.bare, hasLength(1));
    },
  );
}
