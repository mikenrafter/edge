import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../tool/borders/engine.dart' show resolveTarget;

ClassDeclaration _class(String path, String name) =>
    parseString(content: File(path).readAsStringSync()).unit.declarations
        .whereType<ClassDeclaration>()
        .singleWhere((c) => c.namePart.typeName.lexeme == name);

String _compact(AstNode node) =>
    node.toSource().replaceAll(RegExp(r'\s+|,(?=\))'), '');

String _method(ClassDeclaration owner, String name) => _compact(
  (owner.body as BlockClassBody).members
      .whereType<MethodDeclaration>()
      .singleWhere((m) => m.name.lexeme == name)
      .body,
);

void main() {
  const repository = 'lib/data/local_repository_impl.dart';
  const commands = 'lib/state/repository_commands.dart';
  test('all_repository_constructions_require_commands', () {
    // repository_construction_test checks all calls, aliases and tear-offs,
    // including the guide and both headless entry points.
    final repo = _class(repository, 'LocalRepositoryImpl');
    final members = (repo.body as BlockClassBody).members;
    final ctor = members.whereType<ConstructorDeclaration>().single;
    expect(
      _compact(ctor),
      contains(
        'requiredManualActivityCommandsFunction(ManualSessionData)commands',
      ),
    );
    expect(
      _compact(ctor.body),
      '{_commands=commands(ManualSessionData._(this));}',
    );
    expect(
      members.whereType<FieldDeclaration>().map(_compact),
      contains('latefinalManualActivityCommands_commands;'),
    );
    expect(
      _compact(_class(repository, 'ManualActivityCommands')),
      startsWith('abstractinterfaceclassManualActivityCommands{'),
    );
    final owner = _class(commands, '_ManualActivityCommands');
    expect(_compact(owner), contains('implementsManualActivityCommands{'));
    expect(
      _method(repo, 'logManualWorkout'),
      '=>_commands.logManualWorkout(startTs:startTs,endTs:endTs,type:type,source:source);',
    );
    expect(
      _method(repo, 'setWorkoutWindow'),
      '=>_commands.setWorkoutWindow(id,startTs:startTs,endTs:endTs);',
    );
    expect(
      _method(repo, 'confirmActivity'),
      contains('await_commands.confirmWorkout('),
    );
    expect(
      _method(repo, 'confirmActivity'),
      contains(
        'confirm:(row)async=>ActivityStore(awaitLocalDb.instance).confirm(suggestion,startTs:start,endTs:end,session:row,mergeWith:mergeWith)',
      ),
    );
    expect(_compact(repo), isNot(contains('_writeManualSession(')));
    for (final method in [
      'logManualWorkout',
      'confirmWorkout',
      'setWorkoutWindow',
    ]) {
      expect(_method(owner, method), contains('_writeManualSession('));
    }
    final retime = _method(owner, 'setWorkoutWindow');
    expect(
      retime,
      matches(
        RegExp(
          r'validateManualWindow\(.+throwManualWindowException\(invalid\);.+returnHealthExporter\.retimeWorkout\(oldStart,oldEnd,write\);',
        ),
      ),
    );
    final write = _method(owner, '_writeManualSession');
    expect(
      write,
      matches(
        RegExp(
          // b9bce4d57 leaves detections intact for a discarded scored import.
          r'validateManualWindow\(.+throwManualWindowException\(invalid\);.+'
          r'finalkept=source!=kScoredImportSessionSource\|\|'
          r'\(!stats.isUnscored&&_coversWindow\(stats,endTs-startTs\)\);'
          r'varwrote=true;if\(confirm!=null\)\{wrote=awaitconfirm\(row\);\}'
          r'else\{awaitLocalDb\.putSession\(row,retireSuggestions:kept\);\}',
        ),
      ),
    );
    expect(_compact(owner), isNot(contains('DerivationEngine')));
  });

  test('detail_and_sweep_share_one_command_owner', () {
    final repo = _class(repository, 'LocalRepositoryImpl');
    final owner = _class(commands, '_ManualActivityCommands');
    expect(
      _method(repo, 'getWorkout'),
      contains('await_commands.rescoreSessionFromSubstrate(stored)'),
    );
    expect(
      _method(repo, 'rescoreRecentSessions'),
      '=>_commands.rescoreRecentSessions(sinceDays:sinceDays);',
    );
    expect(
      _method(owner, 'rescoreRecentSessions'),
      contains('awaitrescoreSessionFromSubstrate(r)'),
    );
    final rescore = _method(owner, 'rescoreSessionFromSubstrate');
    expect(rescore, contains('reconcileSessionScore('));
    expect(rescore, contains('LocalDb.setSessionScores('));
    expect(rescore, contains('ifWindow:(startTs,endTs),stamp:('));
    expect(rescore, contains('await_stampSessionSensor('));
    expect(
      _method(owner, '_writeManualSession'),
      contains('await_stampSessionSensor('),
    );
    expect(
      _method(owner, '_stampSessionSensor'),
      contains('LocalDb.setSessionSensor('),
    );
    expect(_compact(owner), contains('finalSet<String>_rescoredSessions='));
    for (final name in [
      'reconcileSessionScore',
      '_rescoredSessions',
      '_stampSessionSensor',
      'setSessionScores',
      'personalQuietLevelBefore',
    ]) {
      expect(_compact(repo), isNot(contains(name)));
    }
  });

  test('data_has_zero_direct_compute_imports', () {
    // Follow parts even outside the folder and include inactive branches.
    // Ordinary imports end the walk at the first library boundary.
    final seen = <String>{};
    final bad = <String>{};
    void check(String path) {
      if (!seen.add(path)) return;
      final unit = parseString(content: File(path).readAsStringSync()).unit;
      for (final d in unit.directives) {
        for (final uri in switch (d) {
          NamespaceDirective() => [
            d.uri,
            ...d.configurations.map((c) => c.uri),
          ],
          PartDirective() => [d.uri],
          _ => <StringLiteral>[],
        }) {
          final to = resolveTarget(path, uri.stringValue!);
          if (to.startsWith('lib/compute/')) {
            bad.add('$path -> $to');
          } else if (d is PartDirective) {
            check(to);
          }
        }
      }
    }

    for (final f in Directory('lib/data').listSync(recursive: true)) {
      if (f is File && f.path.endsWith('.dart')) check(f.path);
    }
    expect(bad, isEmpty);
  });
}
