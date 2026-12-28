import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:flutter_test/flutter_test.dart';

const _base = 'bb9865ccb1489f11765ed54ec7341baa1bc3d211';
const _helpers = [
  '_ensureDecodedOneHzBandFields', '_ensureDeviceFamilyColumns',
  '_ensureSourceColumns', '_ensureBeatTimeColumn', '_createSamples',
  '_createDecodedStore', '_rebuildCanonicalDecodedStore',
  '_relaxDecodedSensorNulls', '_rebuildDdlBody', '_rekeyStoresByDeviceId',
  '_rekeyTableByDevice', '_rekeyByDeviceIdV51', '_relaxDecodedHrNull',
  '_rekeyDecodedStoreByRecTs', '_createRaw', '_backfillRecTs',
  '_backfillDecodedStore',
];

List<String> _tokens(AstNode body) {
  final result = <String>[];
  var token = body.beginToken;
  while (true) {
    // A part calls the same retained LocalDb helper through its class name.
    if (token.lexeme == 'LocalDb' && token.next?.lexeme == '.') {
      token = token.next!.next!;
      continue;
    }
    result.add(token.lexeme);
    if (token == body.endToken) break;
    token = token.next!;
  }
  return result;
}

Map<String, MethodDeclaration> _methods(String source) => {
  for (final c in parseString(content: source).unit.declarations.whereType<ClassDeclaration>())
    if (c.namePart.typeName.lexeme == 'LocalDb')
      for (final m in (c.body as BlockClassBody).members.whereType<MethodDeclaration>()) m.name.lexeme: m,
};

void main() {
  test('U12a decoded helpers move without a new scan or SQL change', () {
    final old = Process.runSync('git', ['show', '$_base:lib/data/db.dart']);
    expect(old.exitCode, 0, reason: '${old.stderr}');
    final before = _methods(old.stdout as String);
    final part = File('lib/data/db_schema_decoded.dart');
    expect(part.existsSync(), isTrue, reason: 'U12a must extract complete helper bodies');
    final functions = {
      for (final f in parseString(content: part.readAsStringSync()).unit.declarations.whereType<FunctionDeclaration>())
        f.name.lexeme: f,
    };
    final after = _methods(File('lib/data/db.dart').readAsStringSync());
    for (final name in _helpers) {
      final moved = '_ldb${name[1].toUpperCase()}${name.substring(2)}';
      expect(functions, contains(moved), reason: name);
      final partFunction = functions[moved]!.functionExpression;
      // Remove this comparison when a change deliberately edits a moved body.
      expect(_tokens(partFunction.body),
          _tokens(before[name]!.body), reason: name);
      final wrapper = after[name]!;
      final parameters = partFunction.parameters!.parameters;
      // Compare whole parameter declarations so default values are covered.
      expect(parameters.map((p) => p.toSource()), [
        for (final p in wrapper.parameters!.parameters) p.toSource(),
        if (name == '_rekeyByDeviceIdV51') 'required String kPrimaryDeviceId',
      ], reason: name);
      expect(wrapper.body, isA<ExpressionFunctionBody>(), reason: name);
      final call = (wrapper.body as ExpressionFunctionBody).expression;
      expect(call, isA<MethodInvocation>(), reason: name);
      expect((call as MethodInvocation).methodName.name, moved, reason: name);
      expect(call.argumentList.arguments.map((a) => a.toSource()), [
        for (final p in parameters)
          if (p.isNamed) '${p.name!.lexeme}: ${p.name!.lexeme}' else p.name!.lexeme,
      ], reason: name);
    }
    // Remove this anchor when the first new schema rung lands. The migration
    // ladder tests then cover _open and the repairs performed on every open.
    for (final name in ['_open', '_repairOpenSchema']) {
      expect(_tokens(after[name]!.body), _tokens(before[name]!.body), reason: name);
    }
  });
}
