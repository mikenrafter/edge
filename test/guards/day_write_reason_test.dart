import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:flutter_test/flutter_test.dart';

class _Writes extends RecursiveAstVisitor<void> {
  final missing = <int>[];
  int count = 0;

  @override
  void visitMethodInvocation(MethodInvocation node) {
    if (node.methodName.name == 'putDayResult') {
      count++;
      if (!node.argumentList.arguments.whereType<NamedExpression>().any(
          (arg) => arg.name.label.name == 'reason' &&
              arg.expression.unParenthesized is! NullLiteral)) {
        missing.add(node.offset);
      }
    }
    super.visitMethodInvocation(node);
  }
}

void main() {
  test('a reason in a comment, string or nested call cannot authorize a write', () {
    final visitor = _Writes();
    parseString(content: '''
      void example() {
        LocalDb.putDayResult(payloadJson: "reason: x"); // reason: x
        putDayResult(dayId: make(reason: x));
        db.putDayResult(reason: null);
        db.putDayResult(reason: DayResultWrite.ordinary);
      }
    ''').unit.accept(visitor);
    expect(visitor.count, 4);
    expect(visitor.missing, hasLength(3));
  });

  test('every production day writer states its authority explicitly', () {
    final missing = <String>[];
    var calls = 0;
    for (final file in Directory('lib').listSync(recursive: true).whereType<File>()) {
      if (!file.path.endsWith('.dart')) continue;
      final source = file.readAsStringSync();
      if (!source.contains('putDayResult')) continue;
      final parsed = parseString(content: source);
      final visitor = _Writes();
      parsed.unit.accept(visitor);
      calls += visitor.count;
      for (final offset in visitor.missing) {
        missing.add('${file.path}:${parsed.lineInfo.getLocation(offset).lineNumber}');
      }
    }
    expect(missing, isEmpty);
    expect(calls, greaterThanOrEqualTo(6));
  });
}
