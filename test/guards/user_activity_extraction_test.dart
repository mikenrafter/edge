import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:flutter_test/flutter_test.dart';

const _base = 'a988b1e92527c9aa49d7fd402d57beeb313f8b46';
const _part = 'db_user_activity.dart';
const _methods = [
  'putCycleSymptoms', 'toggleCycleSymptom', 'cycleSymptoms',
  'putJournal', 'journalRows', 'putJournalMetrics', 'journalMetricsForDay',
  'journalMetricsByDay', 'journalMetricFields', 'journalFieldDefs',
  'putJournalFieldDef', 'updateJournalFieldDef', 'deleteJournalFieldDef',
  'finishActivityReviews', 'putNapEdit', 'deleteNapEdit',
  'deleteLegacyNapsOverlapping', 'napEdits', 'napEditDays',
  'putBreathingSession', 'updateBreathingWindows', 'breathingSessions',
  'putLabResult', 'deleteLabResult', 'labResults', 'labMarkerDefs',
  'putLabMarkerDef', 'deleteLabMarkerDef', 'putCycleLog', 'deleteCycleLog',
  'addCycleLogIfAbsent', 'addCycleSymptomIfAbsent', 'addBreathingSessionIfAbsent',
  'cycleLogs',
];

Map<String, MethodDeclaration> _localDb(CompilationUnit unit) => {
  for (final c in unit.declarations.whereType<ClassDeclaration>())
    if (c.namePart.typeName.lexeme == 'LocalDb')
      for (final m in (c.body as BlockClassBody).members.whereType<MethodDeclaration>())
        m.name.lexeme: m,
};

class _Calls extends RecursiveAstVisitor<void> {
  final calls = <MethodInvocation>[];

  @override
  void visitMethodInvocation(MethodInvocation node) {
    if (node.methodName.name.startsWith('_ldb')) calls.add(node);
    super.visitMethodInvocation(node);
  }
}

// Inline each helper at its call site. This compares the transaction, hooks,
// decision order and SQL to the parent even when a wrapper keeps part of a loop.
void _verify(Map<String, MethodDeclaration> before,
    Map<String, MethodDeclaration> after, String part) {
  final unit = parseString(content: part).unit;
  expect(unit.directives.single.toSource(), "part of 'db.dart';");
  final helpers = {
    for (final f in unit.declarations.cast<FunctionDeclaration>())
      f.name.lexeme: f.functionExpression,
  };
  expect(helpers.length, unit.declarations.length);
  expect(helpers.keys, unorderedEquals([
    for (final name in _methods) '_ldb${name[0].toUpperCase()}${name.substring(1)}',
    '_ldbSameNote', '_ldbPendingActivityReviews', '_ldbActivityReviewResult',
    '_ldbEditJournalIn',
  ]));
  // The D9 read-modify-write adds one keyed read on the caller's handle.
  // It must use the existing writer without opening another transaction.
  expect(after['editJournalIn']!.body.toSource(), '=> _ldbEditJournalIn(tx, dayId, change);');
  final edit = helpers['_ldbEditJournalIn']!.body.toSource();
  expect(edit, isNot(contains('instance')));
  expect(edit, isNot(contains('Transaction(')));
  expect(edit, isNot(contains('.transaction(')));
  expect(edit, contains('_ldbPutJournal(tx, dayId, jsonEncode(next.tags), next.note)'));
  expect(after.containsKey('_sameNote'), isFalse);
  expect(helpers['_ldbSameNote']!.body.toSource(), before['_sameNote']!.body.toSource());
  expect(after['napOverlapsMainSleep']!.toSource(), before['napOverlapsMainSleep']!.toSource());

  for (final name in [..._methods, 'applyPendingActivityReviews']) {
    final original = before[name]!;
    final wrapper = after[name]!;
    expect(wrapper.isStatic, isTrue);
    expect(wrapper.parameters!.toSource(), original.parameters!.toSource(), reason: name);
    expect(wrapper.returnType!.toSource(), original.returnType!.toSource(), reason: name);
    final review = name == 'applyPendingActivityReviews';
    final calls = _Calls();
    wrapper.body.accept(calls);
    expect(calls.calls.map((c) => c.methodName.name), review
        ? ['_ldbPendingActivityReviews', '_ldbActivityReviewResult']
        : ['_ldb${name[0].toUpperCase()}${name.substring(1)}'], reason: name);
    var rebuilt = wrapper.body.toSource();
    for (final call in calls.calls) {
      final helper = helpers[call.methodName.name]!;
      final params = helper.parameters!.parameters;
      final handle = switch (name) {
        'toggleCycleSymptom' || 'putJournalMetrics' => 'txn',
        'applyPendingActivityReviews' || 'finishActivityReviews' ||
        'putNapEdit' || 'deleteNapEdit' => 'tx',
        _ => 'db',
      };
      final names = [
        if (review) ...['tx', if (call == calls.calls.last) 'day']
        else ...[
          if (!name.endsWith('IfAbsent')) handle,
          if (name == 'putJournalMetrics') 'now',
          for (final p in original.parameters!.parameters) p.name!.lexeme,
        ],
      ];
      expect(params.map((p) => p.name!.lexeme), names, reason: name);
      expect(call.target, isNull);
      expect(call.argumentList.arguments.map((a) => a.toSource()), [
        for (final p in params)
          if (p.isNamed) '${p.name!.lexeme}: ${p.name!.lexeme}' else p.name!.lexeme,
      ], reason: name);
      if (review) {
        final query = (helper.body as ExpressionFunctionBody).expression;
        rebuilt = rebuilt.replaceFirst(call.toSource(), query.toSource());
      } else {
        final statement = call.thisOrAncestorOfType<Statement>()!;
        final prefix = original.returnType!.toSource() == 'Future<void>' ? 'await' : 'return';
        expect(statement.toSource(), '$prefix ${call.toSource()};', reason: name);
        final body = (helper.body as BlockFunctionBody).block;
        rebuilt = rebuilt.replaceFirst(statement.toSource(),
            body.statements.map((s) => s.toSource()).join(' '));
      }
    }
    expect(rebuilt, original.body.toSource().replaceAll('_sameNote', '_ldbSameNote'),
        reason: name);
  }
}

void main() {
  test('user_activity_passes_the_original_transaction', () {
    final result = Process.runSync('git', ['show', '$_base:lib/data/db.dart']);
    expect(result.exitCode, 0, reason: '${result.stderr}');
    final before = _localDb(parseString(content: result.stdout as String).unit);
    final unit = parseString(content: File('lib/data/db.dart').readAsStringSync()).unit;
    expect(unit.directives.whereType<PartDirective>()
        .where((d) => d.uri.stringValue == _part), hasLength(1));
    final after = _localDb(unit);
    final part = File('lib/data/$_part').readAsStringSync();
    _verify(before, after, part);

    void reject(String method, String from, String to) {
      final source = after[method]!.toSource();
      expect(source, contains(from));
      final changed = source.replaceFirst(from, to);
      final mutant = _localDb(parseString(content: 'class LocalDb { $changed }').unit);
      expect(() => _verify(before, {...after, ...mutant}, part), throwsA(isA<TestFailure>()));
    }
    reject('putNapEdit', '_ldbPutNapEdit(tx,', '_ldbPutNapEdit(db,');
    reject('applyPendingActivityReviews', 'await hook(tx, revisions.keys.toSet());', '');
    reject('putJournal', 'await _ldbPutJournal', 'await instance; await _ldbPutJournal');
    expect(() => _verify(before, after, '$part\nvoid _ldbSecondWriter() {}'),
        throwsA(isA<TestFailure>()));
  });
}
