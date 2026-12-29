import 'dart:io';
import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:flutter_test/flutter_test.dart';

// Pin the pre-extraction file itself so rebasing its parent keeps the same proof.
const _originalDb = 'e7fd9477d8704c110b5e110e321bdaa2a6b22543';
const _db = 'lib/data/db.dart';
const _parts = {
  'db_schema_features.dart': [
    'CreateLiveWorkoutTally', 'CreateCycleSymptom', 'CreateNotifFired',
    'CreateNotifSlots', 'CreateAlarmSchedule', 'CreateAlarms', 'CreateSleepNap',
    'CreateSleepOverride', 'CreateJournalMetric', 'CreateJournalFieldDef',
    'CreateLabTables', 'CreateBreathingSessions', 'EnsureBreathingWindowColumns',
    'CreateStrengthTables', 'CreateUserTables', 'EnsureSessionTraceColumns',
    'EnsureSessionLoadColumns', 'EnsureSessionEnteredDistanceColumn',
    'EnsureSessionSchema', 'CreateWorkoutSuggestions', 'CreateWorkoutRoute',
    'CreateWorkoutSplit',
  ],
  'db_coach_views.dart': ['EnsureCoachViews'],
};

Map<String, MethodDeclaration> _methods(CompilationUnit unit) => {
  for (final c in unit.declarations.whereType<ClassDeclaration>())
    if (c.namePart.typeName.lexeme == 'LocalDb')
      for (final m in (c.body as BlockClassBody).members.whereType<MethodDeclaration>())
        m.name.lexeme: m,
};

void main() {
  test('feature_parts_keep_handles_sql_and_dispatch', () {
    final pinned = Process.runSync('git', ['cat-file', 'blob', _originalDb]);
    expect(pinned.exitCode, 0);
    final before = _methods(parseString(content: pinned.stdout as String).unit);
    final unit = parseString(content: File(_db).readAsStringSync()).unit;
    final after = _methods(unit);
    expect(unit.directives.whereType<PartDirective>().map((d) => d.uri.stringValue),
        containsAll(_parts.keys));
    for (final part in _parts.entries) {
      final helpers = parseString(
          content: File('lib/data/${part.key}').readAsStringSync()).unit;
      final functions = {
        for (final f in helpers.declarations.whereType<FunctionDeclaration>())
          f.name.lexeme: f.functionExpression,
      };
      expect(functions.keys, unorderedEquals(part.value.map((s) => '_ldb$s')));
      for (final s in part.value) {
        final name = '_${s[0].toLowerCase()}${s.substring(1)}';
        final target = '_ldb$s';
        final f = functions[target]!;
        final args = s == 'EnsureCoachViews' ? ', _servedDayJoin' : '';
        final params = s == 'EnsureCoachViews' ? ', String servedDayJoin' : '';
        expect(after[name]!.body.toSource(), '=> $target(db$args);');
        expect(f.parameters!.toSource(), '(Database db$params)');
        final original = before[name]!.body.toSource();
        final extracted = f.body.toSource().replaceAll('LocalDb._', '_')
            .replaceAll('servedDayJoin', '_servedDayJoin');
        expect(extracted, original, reason: name);
      }
    }
  });
}
