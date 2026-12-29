import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:flutter_test/flutter_test.dart';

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
      '=>_commands.setWorkoutWindow(id,startTs:startTs,endTs:endTs,retime:HealthExporter.retimeWorkout);',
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
          r'validateManualWindow\(.+throwManualWindowException\(invalid\);.+returnretime\(oldStart,oldEnd,write\);',
        ),
      ),
    );
    final write = _method(owner, '_writeManualSession');
    expect(
      write,
      matches(
        RegExp(
          r'validateManualWindow\(.+throwManualWindowException\(invalid\);.+awaitconfirm\(row\);.+awaitLocalDb.putSession\(row\);',
        ),
      ),
    );
    expect(_compact(owner), isNot(contains('DerivationEngine')));
  });
}
