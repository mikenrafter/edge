import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:flutter_test/flutter_test.dart';

const _base = '8d30cc984e5c21bf3f22345654445efe0864ef22';
const _policies = ['kHeadlineFreezeMarginSec','kOvernightGiveUpSec',
  'overnightSettled','kWakeConfirmMarginSec','kPinWakeToleranceSec',
  'kMinPinWakeHour','kMinPinSleepSec','RecoveryState','RecoveryStateWire',
  'recoveryStateOf','pinnableNight','nextFrozenHeadline','servedReadiness'];

Map<String,AstNode> _declarations(String source) {
  final result = <String,AstNode>{};
  for (final node in parseString(content:source).unit.declarations) {
    if (node is FunctionDeclaration) result[node.name.lexeme] = node;
    if (node is TopLevelVariableDeclaration) {
      for (final v in node.variables.variables) { result[v.name.lexeme] = node; }
    }
    final match = RegExp(r'^(?:enum|extension)\s+(\w+)').firstMatch(node.toSource());
    if (match != null) result[match[1]!] = node;
  }
  return result;
}

List<String> _tokens(AstNode node) {
  final out = <String>[];
  // Declaration beginToken can be a documentation-comment token chain.
  var token = node is AnnotatedNode
      ? node.firstTokenAfterCommentAndMetadata
      : node.beginToken;
  while (true) {
    out.add(token.lexeme == '_headlineFreezeMarginSec' ? 'kHeadlineFreezeMarginSec' : token.lexeme);
    if (token == node.endToken) return out;
    final next = token.next;
    if (next == null) {
      throw StateError('${node.runtimeType} token stream ended before '
          '${node.endToken.lexeme}@${node.endToken.offset}; last ${token.lexeme}@${token.offset}');
    }
    token = next;
  }
}

void main() {
  // why: U02 moves existing recovery policies intact into the owner-approved core.
  // catches: a copied/changed policy or a lower-layer caller still routed through compute.
  test('U02 has one dependency-free policy declaration with unchanged behavior', () {
    final file = File('lib/days/core/recovery_policy.dart');
    expect(file.existsSync(),isTrue,reason:'shared policies leave compute');
    final unit = parseString(content:file.readAsStringSync()).unit;
    expect(unit.directives,isEmpty,reason:'pure dependency leaf');
    final before = <String,AstNode>{};
    for (final path in ['lib/compute/derivation_engine.dart','lib/compute/findings.dart']) {
      final old = Process.runSync('git',['show','$_base:$path']);
      expect(old.exitCode,0);
      before.addAll(_declarations(old.stdout as String));
      final current = _declarations(File(path).readAsStringSync());
      expect(current.keys.where(_policies.contains),isEmpty,reason:path);
    }
    final moved = _declarations(file.readAsStringSync());
    before['kHeadlineFreezeMarginSec'] = before['_headlineFreezeMarginSec']!;
    for (final name in _policies) {
      expect(moved,contains(name));
      expect(_tokens(moved[name]!),_tokens(before[name]!),reason:name);
    }
    for (final path in ['lib/data/db.dart','lib/data/local_repository_impl.dart',
        'lib/data/served_readiness.dart']) {
      final imports = parseString(content:File(path).readAsStringSync()).unit.directives
          .whereType<ImportDirective>().map((d)=>d.uri.stringValue).toList();
      expect(imports,contains('../days/core/recovery_policy.dart'),reason:path);
      expect(imports,isNot(contains('../compute/findings.dart')),reason:path);
      if (path.endsWith('/db.dart')) {
        expect(imports,isNot(contains('../compute/derivation_engine.dart')));
      }
    }
  });
}
