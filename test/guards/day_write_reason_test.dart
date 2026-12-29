import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:flutter_test/flutter_test.dart';

class _Writes extends RecursiveAstVisitor<void> {
  final routes = <String>[];
  final outcomes = <String>[];

  String _owner(AstNode node) =>
      node.thisOrAncestorOfType<MethodDeclaration>()?.name.lexeme ??
      node.thisOrAncestorOfType<FunctionDeclaration>()!.name.lexeme;

  @override
  void visitVariableDeclaration(VariableDeclaration node) {
    // The routine and forced paths share the same downstream arguments.
    if (node.name.lexeme == 'writeReason') {
      routes.add('${_owner(node)} selects ${node.initializer?.toSource()}');
    }
    super.visitVariableDeclaration(node);
  }

  @override
  void visitMethodInvocation(MethodInvocation node) {
    final name = node.methodName.name;
    final writer = name == 'putDayResult';
    final key = writer ? 'reason' : 'writeReason';
    final argument = node.argumentList.arguments.whereType<NamedExpression>()
        .where((arg) => arg.name.label.name == key).firstOrNull;
    if (writer || argument != null) {
      final owner = _owner(node);
      final reason = argument?.expression.unParenthesized.toSource();
      routes.add('$owner -> $name: $reason');
      if (writer) {
        // An importer must report a kept day, and a refused backfill must
        // skip the success counters. Inspect the branch next to this write.
        final statement = node.thisOrAncestorOfType<VariableDeclarationStatement>();
        final block = statement?.parent;
        if (statement != null && block is Block) {
          final next = block.statements.indexOf(statement) + 1;
          if (next < block.statements.length) {
            final check = block.statements[next];
            if (check is ReturnStatement || owner.startsWith('backfill')) {
              outcomes.add('$owner: ${check.toSource()}');
            }
          }
        }
      }
    }
    super.visitMethodInvocation(node);
  }
}

void main() {
  test('a reason in a comment, string or nested call cannot authorize a write', () {
    final visitor = _Writes();
    parseString(content: '''
      void example() {
        LocalDb.putDayResult(payloadJson: "reason: x"); // reason: x
        putDayResult(dayId: make(reason: x));
        db.putDayResult(reason: null);
        db.putDayResult(reason: DayResultWrite.ordinary);
      }
    ''').unit.accept(visitor);
    expect(visitor.routes, [
      ...List.filled(3, 'example -> putDayResult: null'),
      'example -> putDayResult: DayResultWrite.ordinary',
    ]);
  });

  test('every production day writer states its authority explicitly', () {
    final routes = <String, List<String>>{};
    final outcomes = <String>[];
    for (final file in Directory('lib').listSync(recursive: true).whereType<File>()) {
      if (!file.path.endsWith('.dart')) continue;
      final source = file.readAsStringSync();
      if (!source.contains('putDayResult') && !source.contains('writeReason')) continue;
      final visitor = _Writes();
      parseString(content: source).unit.accept(visitor);
      if (visitor.routes.isNotEmpty) routes[file.path] = visitor.routes;
      outcomes.addAll(visitor.outcomes);
    }
    const user = 'DayResultWrite.userRederive';
    const snapshot = 'DayResultWrite.importSnapshotReplace';
    const rescan = 'DayResultWrite.baselineRescan';
    expect(routes, {
      'lib/compute/derivation_engine.dart': [
        'run selects force || overrideDays.contains(dayId) ? $user : $snapshot',
        'run -> _derivePreparedDay: writeReason',
        'run -> _markDaySkipped: writeReason',
        'run -> _markDaySkipped: writeReason',
        'runDays -> _derivePreparedDay: force ? $user : $snapshot',
        '_quietLevelRepass -> _derivePreparedDay: $rescan',
        'rescanRecent -> _derivePreparedDay: $rescan',
        '_deriveDay -> _derivePreparedDay: $snapshot',
        '_derivePreparedDay -> _derivePreparedDayPayload: writeReason',
        '_derivePreparedDayPayload -> putDayResult: writeReason',
        'debugMarkDaySkipped -> _markDaySkipped: DayResultWrite.ordinary',
        '_markDaySkipped -> putDayResult: writeReason',
      ],
      'lib/compute/strain_backfill.dart': [
        'backfillStrainScale -> putDayResult: DayResultWrite.ordinary',
      ],
      'lib/compute/readiness_calibration_backfill.dart': [
        'backfillReadinessCalibration -> putDayResult: DayResultWrite.readinessBackfill',
      ],
      'lib/import/whoop_import.dart': ['_buildAndWriteDay -> putDayResult: $snapshot'],
      'lib/cloud/cloud_import.dart': ['_writeDay -> putDayResult: $snapshot'],
    });
    expect(outcomes, unorderedEquals([
      '_buildAndWriteDay: return write is Refused ? _DayWrite.keptExisting : _DayWrite.written;',
      '_writeDay: return write is DayResultStored;',
      'backfillReadinessCalibration: if (write is Refused) continue;',
      'backfillStrainScale: if (write is Refused) {skipped++; continue;}',
    ]));
  });
}
