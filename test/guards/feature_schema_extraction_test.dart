import 'dart:io';
import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:flutter_test/flutter_test.dart';

// S04 has all 23 original bodies and remains reachable when S06b moves.
const _originalDb = 'de71a3e220d923b59edd798355fc0b1fe197269b';
const _db = 'lib/data/db.dart';
const _parts = {
  'db_schema_features.dart': [
    'CreateLiveWorkoutTally', 'CreateCycleSymptom', 'CreateNotifFired',
    'CreateNotifSlots', 'CreateAlarmSchedule', 'CreateAlarms', 'CreateSleepNap',
    'CreateSleepOverride', 'CreateJournalMetric', 'CreateJournalFieldDef',
    'CreateLabTables', 'CreateBreathingSessions', 'EnsureBreathingWindowColumns',
    'CreateStrengthTables', 'CreateUserTables', 'EnsureSessionTraceColumns',
    'EnsureSessionLoadColumns', 'EnsureSessionEnteredDistanceColumn',
    'EnsureSessionPausesColumn',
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
    // Only the coach views changed. effc0003a filters oxygen values and
    // 9d0381f55 returns the baseline timestamp in seconds.
    final incoming = Process.runSync('git', [
      'show', '73f3bd67658704424880f4d3fbe0644563ce4547:$_db',
    ]);
    expect(incoming.exitCode, 0);
    final coach = _methods(parseString(content: incoming.stdout as String).unit);
    // Main's step 67 added the pauses column, and the session schema calls it.
    final refold = Process.runSync('git', [
      'show', '7d36070ac5d32a4f0256e1b76e794eca8d71e5cd:$_db',
    ]);
    expect(refold.exitCode, 0);
    final pauses = _methods(parseString(content: refold.stdout as String).unit);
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
        var original = switch (s) {
          'EnsureCoachViews' => coach,
          'EnsureSessionPausesColumn' => pauses,
          _ => before,
        }[name]!.body.toSource();
        if (s == 'EnsureSessionSchema') {
          const last = 'await _ensureSessionEnteredDistanceColumn(db);';
          expect(original, contains(last));
          original = original.replaceFirst(
              last, '$last await _ensureSessionPausesColumn(db);');
        }
        final extracted = f.body.toSource().replaceAll('LocalDb._', '_')
            .replaceAll('servedDayJoin', '_servedDayJoin');
        expect(extracted, original, reason: name);
      }
    }
  });
}
