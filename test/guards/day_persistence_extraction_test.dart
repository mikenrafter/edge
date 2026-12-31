import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:flutter_test/flutter_test.dart';

// Only methods changed in this fold use the incoming implementation.
final _upstream = _methods(Process.runSync('git', [
  'show', '73f3bd67658704424880f4d3fbe0644563ce4547:lib/data/db.dart',
]).stdout as String);

const _base = '8fbad02258d8f7f33a7e45f46be87907e493b9f6';
const _writes = ['putDayResult', 'rewriteDayPayload'];
const _reads = [
  'dayResult', '_eachServedBundleBatch', 'storedNaps', 'storedNightClock',
  'recentDayResults', 'recentDayResultsMeta', 'recentDayScalars',
  'dayResultVersions', 'sleepWindowRows', 'sleepWindowJsonFor',
  'dayResultDayIdsDesc', 'hypnogramRowsNoJson1', 'daysWithSleepTst',
  'availableDayIds', 'dayResultIds', '_ensureDayResultServedIndex',
  'finalizedDayIds',
];

Map<String, MethodDeclaration> _methods(String source) => {
  for (final c in parseString(content: source).unit.declarations.whereType<ClassDeclaration>())
    if (c.namePart.typeName.lexeme == 'LocalDb')
      for (final m in (c.body as BlockClassBody).members.whereType<MethodDeclaration>())
        m.name.lexeme: m,
};

class _Calls extends RecursiveAstVisitor<void> {
  _Calls(this.name);
  final String name;
  final calls = <MethodInvocation>[];

  @override
  void visitMethodInvocation(MethodInvocation node) {
    if (node.methodName.name == name) calls.add(node);
    super.visitMethodInvocation(node);
  }
}

String _helper(String name) {
  final stem = name.startsWith('_') ? name.substring(1) : name;
  return '_ldb${stem[0].toUpperCase()}${stem.substring(1)}';
}

// Only the scope of these symbols changes when a body leaves LocalDb.
String _moved(String source) {
  for (final name in ['_servedDayJoin', '_servedNewestDaysJoin',
      '_servedVersions', '_servedOn', '_importedPayloadLike']) {
    source = source.replaceAll('\$$name', '\${LocalDb.$name}');
  }
  for (final name in ['_servedAlgoCeiling', '_withDate', 'hasJson1',
      '_ensureDayResultImportedFlag']) {
    source = source.replaceAll(name, 'LocalDb.$name');
  }
  for (final name in ['_eachServedBundleBatch', '_ensureDayResultServedIndex']) {
    source = source.replaceAll(name, _helper(name));
  }
  return source;
}

void main() {
  final old = Process.runSync('git', ['show', '$_base:lib/data/db.dart']);
  if (old.exitCode != 0) throw StateError('${old.stderr}');
  final before = _methods(old.stdout as String);
  final source = File('lib/data/db.dart').readAsStringSync();
  final after = _methods(source);

  for (final (part, names) in [
    ('db_day_results.dart', _writes),
    ('db_day_reads.dart', _reads),
  ]) {
    test('$part retains complete bodies and forwards current handles', () {
      expect(source.contains("part '$part';"), isTrue, reason: part);
      final unit = parseString(content: File('lib/data/$part').readAsStringSync()).unit;
      final functions = {
        for (final f in unit.declarations.whereType<FunctionDeclaration>())
          f.name.lexeme: f,
      };
      for (final name in names) {
        final original = (const {'putDayResult', 'sleepWindowJsonFor'}.contains(name)
            ? _upstream : before)[name]!;
        final helper = _helper(name);
        final moved = functions[helper]!.functionExpression;
        final body = moved.body as BlockFunctionBody;
        if (name.startsWith('_')) {
          expect(after, isNot(contains(name)));
          expect(moved.parameters!.toSource(), original.parameters!.toSource());
          expect(body.toSource(), _moved(original.body.toSource()), reason: name);
          continue;
        }
        final wrapper = after[name]!;
        final writer = name == 'putDayResult';
        final oldParams = original.parameters!.parameters.map((p) => p.toSource());
        final params = wrapper.parameters!.parameters;
        if (writer) {
          expect(params.first.toSource(), 'DayResultWrite reason = DayResultWrite.ordinary');
          expect(params.skip(1).map((p) => p.toSource()), oldParams);
          expect(wrapper.returnType!.toSource(), 'Future<DayResultWriteResult>');
        } else {
          expect(wrapper.parameters!.toSource(), original.parameters!.toSource());
          expect(wrapper.returnType!.toSource(), original.returnType!.toSource());
        }
        final visitor = _Calls(helper);
        wrapper.accept(visitor);
        final call = visitor.calls.single;
        final parameters = moved.parameters!.parameters;
        final forwarded = [
          if (writer) ...['txn', 'now'] else 'db',
          for (final p in original.parameters!.parameters)
            if (p.name!.lexeme != 'executor') p.name!.lexeme,
        ];
        expect(parameters.map((p) => p.name!.lexeme), forwarded, reason: name);
        expect(call.argumentList.arguments.map((a) => a.toSource()), [
          for (final p in parameters)
            if (p.isNamed) '${p.name!.lexeme}: ${p.name!.lexeme}' else p.name!.lexeme,
        ], reason: name);

        if (writer) {
          // S04c gates admission inside the original transaction. The admitted
          // write still runs every original statement between its two hooks.
          List<Statement> transaction(MethodDeclaration method) {
            final calls = _Calls(method == original ? 'transaction' : 'scopedTransaction');
            method.accept(calls);
            final action = calls.calls.single.argumentList.arguments.single as FunctionExpression;
            return (action.body as BlockFunctionBody).block.statements;
          }
          final old = transaction(before[name]!);
          final incoming = transaction(original);
          final current = transaction(wrapper);
          expect(body.block.statements.map((s) => s.toSource()),
              incoming.map((s) => s.toSource()));
          expect(current.first.toSource(), old.first.toSource());
          expect(current[current.length - 2].toSource(), old.last.toSource());
          expect(call.offset, greaterThan(current.first.end));
          expect(call.end, lessThan(current[current.length - 2].offset));
          continue;
        }
        // Splice the SQL back at its call site. This also checks the order
        // of validation, executor selection, transaction and both hooks.
        final statement = call.thisOrAncestorOfType<Statement>()!;
        final sql = body.block.statements.map((s) => s.toSource()).join(' ');
        final rebuilt = wrapper.body.toSource().replaceFirst(statement.toSource(), sql);
        expect(rebuilt, _moved(original.body.toSource()), reason: name);
      }
    });
  }
}
