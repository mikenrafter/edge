import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:flutter_test/flutter_test.dart';

class _Calls extends RecursiveAstVisitor<void> {
  final names = <String>[];
  @override
  void visitMethodInvocation(MethodInvocation node) {
    names.add(node.methodName.name);
    super.visitMethodInvocation(node);
  }
}

Map<String, String> checkDbPart(String filename, Map<String, String> dispatch) {
  final source = File('lib/data/db.dart').readAsStringSync();
  final unit = parseString(content: source).unit;
  expect(
    unit.directives.whereType<PartDirective>().where((d) => d.uri.stringValue == filename),
    hasLength(1),
    reason: filename,
  );
  final file = File('lib/data/$filename');
  expect(file.existsSync(), isTrue);
  final part = parseString(content: file.readAsStringSync()).unit;
  expect(part.directives.single.toSource(), "part of 'db.dart';");
  final helpers = {
    for (final f in part.declarations.whereType<FunctionDeclaration>())
      f.name.lexeme: f.functionExpression.body.toSource(),
  };
  final methods = {
    for (final c in unit.declarations.whereType<ClassDeclaration>())
      if (c.namePart.typeName.lexeme == 'LocalDb')
        for (final m in (c.body as BlockClassBody).members.whereType<MethodDeclaration>())
          m.name.lexeme: m.body,
  };
  for (final entry in dispatch.entries) {
    final calls = _Calls();
    methods[entry.key]!.accept(calls);
    expect(calls.names.where((n) => n == entry.value), hasLength(1), reason: entry.key);
    expect(helpers, contains(entry.value));
    final mutant = methods[entry.key]!.toSource().replaceFirst(
      entry.value,
      '/* ${entry.value} */ removed',
    );
    final probe = _Calls();
    parseString(content: 'void probe() $mutant').unit.accept(probe);
    expect(probe.names, isNot(contains(entry.value)));
  }
  return {...helpers, for (final m in methods.entries) m.key: m.value.toSource()};
}
