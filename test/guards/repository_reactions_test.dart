import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../tool/borders/engine.dart' show resolveTarget;

CompilationUnit _parse(String path) =>
    parseString(content: File(path).readAsStringSync()).unit;

String _method(String path, String owner, String name) {
  final type = _parse(path).declarations
      .whereType<ClassDeclaration>()
      .singleWhere((c) => c.namePart.typeName.lexeme == owner);
  return (type.body as BlockClassBody).members
      .whereType<MethodDeclaration>()
      .singleWhere((m) => m.name.lexeme == name)
      .body
      .toSource()
      .replaceAll(RegExp(r'\s+|,(?=\))'), '');
}

void main() {
  test('no_data_health_or_import_reaction_path', () {
    // Check imports from data and its parts, then follow re-exports through
    // other libraries. Include inactive conditional branches in either case.
    final seen = <(String, bool)>{};
    final bad = <String>{};
    void walk(String path, bool inData) {
      if (!seen.add((path, inData))) return;
      for (final d in _parse(path).directives) {
        if (!inData && d is ImportDirective) continue;
        for (final uri in switch (d) {
          NamespaceDirective() => [
            d.uri,
            ...d.configurations.map((c) => c.uri),
          ],
          PartDirective() => [d.uri],
          _ => <StringLiteral>[],
        }) {
          final to = resolveTarget(path, uri.stringValue!);
          if (!to.startsWith('lib/')) continue;
          if (to.startsWith('lib/health/') || to.startsWith('lib/import/')) {
            bad.add('$path -> $to');
          } else {
            walk(to, inData && d is PartDirective);
          }
        }
      }
    }

    for (final f in Directory('lib/data').listSync(recursive: true)) {
      if (f is File && f.path.endsWith('.dart')) walk(f.path, true);
    }
    expect(bad, isEmpty);
  });

  test('required_commands_own_the_external_reactions', () {
    // repository_construction_test pins this same required owner in every
    // process, including the guide, tests and both headless entry points.
    String repo(String name) => _method(
      'lib/data/local_repository_impl.dart',
      'LocalRepositoryImpl',
      name,
    );
    String command(String name) => _method(
      'lib/state/repository_commands.dart',
      '_ManualActivityCommands',
      name,
    );
    for (final name in ['deleteWorkout', 'setWorkoutPrivate', 'endWorkout']) {
      expect(repo(name), startsWith('=>_commands.$name('));
    }
    final confirm = repo('confirmActivity');
    expect(confirm, contains('await_commands.confirmNap('));
    expect(confirm, endsWith('_activitiesChangedInBackground();}'));
    expect(
      command('confirmWorkout'),
      endsWith('unawaited(HealthExporter.exportWorkoutId(id));}'),
    );
    expect(
      command('setWorkoutPrivate'),
      contains(
        'awaitLocalDb.setSessionPrivate(id,private);unawaited(HealthExporter.exportWorkoutId(id));',
      ),
    );
    expect(
      command('endWorkout'),
      contains(
        'if(ended>0){unawaited(HealthExporter.exportWorkoutId(workoutId));}',
      ),
    );
    expect(
      command('deleteWorkout'),
      matches(
        RegExp(
          r'if\(id.startsWith\(WhoopImporter.workoutIdPrefix\)\)\{awaitWhoopImporter.rememberDeletedWorkout\(id,.+awaitLocalDb.session\(id\).+\}awaitLocalDb.deleteSession\(id\);',
        ),
      ),
    );
    expect(command('confirmNap'), contains('HealthExporter.confirmNap('));
    final nap = _method(
      'lib/health/health_export.dart',
      'HealthExporter',
      'confirmNap',
    );
    expect(
      nap,
      'async{awaitHealthNapExporter.shared.synchronized(confirm);'
      'unawaited(HealthNapExporter.exportConfirmedNap('
      'dayId:dayLabelOf(DateTime.fromMillisecondsSinceEpoch(startTs*1000)),'
      'startTs:startTs,endTs:endTs));}',
    );
    // The screen and coach export manual logs themselves. The screen also
    // writes the new window after retiming. Neither command exports again.
    for (final name in ['logManualWorkout', 'setWorkoutWindow']) {
      expect(command(name), isNot(contains('exportWorkoutId(')));
    }
  });
}
