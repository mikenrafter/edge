import 'dart:io';

import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:flutter_test/flutter_test.dart';

const _base = '028711d038f2ed169ae3a1036c34b21083c589e3';
const _helpers = [
  '_createSyncCursor', '_createSyncState', '_ensureSyncStateSchema',
  '_ensureSyncCursorSchema', '_ensureSyncLedgerSchema',
  '_ensureSyncQuarantineSchema', '_createEvents', '_createLegacyRawArchive',
  '_createRawArchiveFrames', '_ensureRawArchiveView', '_createSubstrateArchive',
];

List<String> _tokens(AstNode node) {
  final result = <String>[];
  var token = node.beginToken;
  while (true) {
    if (token.lexeme == 'LocalDb' && token.next?.lexeme == '.') {
      token = token.next!.next!;
      continue;
    }
    result.add(switch (token.lexeme) {
      '_rawArchiveLegacy' => 'rawArchiveLegacy',
      '_rawArchiveHexSql' => 'rawArchiveHexSql',
      _ => token.lexeme,
    });
    if (token == node.endToken) break;
    token = token.next!;
  }
  return result;
}

Map<String, MethodDeclaration> _methods(String source) => {
  for (final c in parseString(content: source).unit.declarations.whereType<ClassDeclaration>())
    if (c.namePart.typeName.lexeme == 'LocalDb')
      for (final m in (c.body as BlockClassBody).members.whereType<MethodDeclaration>()) m.name.lexeme: m,
};

class _Transactions extends RecursiveAstVisitor<void> {
  final callbacks = <FunctionExpression>[];
  @override
  void visitMethodInvocation(MethodInvocation node) {
    if (node.methodName.name == 'scopedTransaction') {
      callbacks.add(node.argumentList.arguments.first as FunctionExpression);
    }
    super.visitMethodInvocation(node);
  }
}

void _expectForwarding(MethodInvocation call, FunctionDeclaration helper) {
  final parameters = helper.functionExpression.parameters!.parameters;
  final expected = <String>[];
  for (final parameter in parameters) {
    final name = parameter.name!.lexeme;
    final argument = switch (name) {
      'rawArchiveLegacy' => '_rawArchiveLegacy',
      'rawArchiveHexSql' => '_rawArchiveHexSql',
      _ => name,
    };
    expected.add(parameter.isNamed ? '$name: $argument' : argument);
  }
  expect(call.argumentList.arguments.map((a) => a.toSource()), expected,
      reason: helper.name.lexeme);
}

void main() {
  test('U12b raw and ledger helpers retain SQL, callbacks and open order', () {
    final old = Process.runSync('git', ['show', '$_base:lib/data/db.dart']);
    expect(old.exitCode, 0, reason: '${old.stderr}');
    final before = _methods(old.stdout as String);
    final after = _methods(File('lib/data/db.dart').readAsStringSync());
    final part = File('lib/data/db_schema_raw.dart');
    expect(part.existsSync(), isTrue, reason: 'U12b extracts complete handle-scoped bodies');
    final functions = {
      for (final f in parseString(content: part.readAsStringSync()).unit.declarations.whereType<FunctionDeclaration>())
        f.name.lexeme: f,
    };
    for (final name in _helpers) {
      final moved = '_ldb${name[1].toUpperCase()}${name.substring(2)}';
      expect(functions, contains(moved), reason: name);
      expect(_tokens(functions[moved]!.functionExpression.body),
          _tokens(before[name]!.body), reason: name);
      expect(after[name]!.body, isA<ExpressionFunctionBody>(), reason: name);
      final call = (after[name]!.body as ExpressionFunctionBody).expression as MethodInvocation;
      expect(call.methodName.name, moved, reason: name);
      _expectForwarding(call, functions[moved]!);
    }
    // Transaction ownership stays in LocalDb. Only complete callbacks move.
    for (final entry in {
      '_migrateLegacyTable': '_ldbMigrateLegacyTable',
      '_ensureRawArchiveStore': '_ldbMigrateRawArchiveStore',
    }.entries) {
      final oldTx = _Transactions();
      before[entry.key]!.accept(oldTx);
      final newTx = _Transactions();
      after[entry.key]!.accept(newTx);
      expect(oldTx.callbacks, hasLength(1));
      expect(newTx.callbacks, hasLength(1));
      expect(_tokens(functions[entry.value]!.functionExpression.body),
          _tokens(oldTx.callbacks.single.body), reason: entry.key);
      final call = (newTx.callbacks.single.body as ExpressionFunctionBody).expression as MethodInvocation;
      expect(call.methodName.name, entry.value);
      _expectForwarding(call, functions[entry.value]!);
    }
    // D3 now checks historical upgrade bodies separately in schema_steps_test.
    for (final name in ['_repairOpenSchema']) {
      expect(_tokens(after[name]!.body), _tokens(before[name]!.body), reason: name);
    }
  });
}
