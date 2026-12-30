import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:flutter_test/flutter_test.dart';

const _parent = '2ef939623a1f4de0d8d831eea92ee6ff95435c21';
const _reads = [
  'stepCalibrationDays', 'stepCalibrationProfile', 'liveStepCalibrationRuns',
  'liveStepGainProfile', 'listEcgReadings', 'ecgReading', 'ecgReadingPackets',
  'ecgRawPacketCount', 'deviceRow', 'deviceRows',
];
const _writes = [
  'putStepCalibrationDay', 'setDeviceWearing', 'adoptDeviceWearing',
  'putStepCalibrationProfile', 'putLiveStepCalibrationRun', 'putLiveStepGainProfile',
  'insertEcgReading', 'deleteEcgReading', 'markDeviceSynced', 'setDeviceBattery',
  'upsertDevice', 'deleteDevice',
];
const _transactions = {'insertEcgReading', 'deleteEcgReading', 'deleteDevice'};
const _events = {'markDeviceSynced', 'setDeviceBattery'};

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

bool _forwards(MethodInvocation call, List<String> expected) =>
    call.target == null &&
    orderedEquals(expected).matches(
      call.argumentList.arguments.map((a) => a.toSource()), {},
    );

void main() {
  test('device_io_forwards_caller_handles', () {
    final old = Process.runSync('git', ['show', '$_parent:lib/data/db.dart']);
    expect(old.exitCode, 0, reason: '${old.stderr}');
    final before = _methods(old.stdout as String);
    final source = File('lib/data/db.dart').readAsStringSync();
    final after = _methods(source);

    for (final (part, names) in [
      ('db_device_reads.dart', _reads),
      ('db_device_writes.dart', _writes),
    ]) {
      expect(source.contains("part '$part';"), isTrue, reason: part);
      final unit = parseString(content: File('lib/data/$part').readAsStringSync()).unit;
      final functions = {
        for (final f in unit.declarations.whereType<FunctionDeclaration>())
          f.name.lexeme: f.functionExpression,
      };
      for (final name in names) {
        final original = before[name]!;
        final wrapper = after[name]!;
        final helper = '_ldb${name[0].toUpperCase()}${name.substring(1)}';
        final moved = functions[helper]!;
        expect(wrapper.parameters!.toSource(), original.parameters!.toSource(), reason: name);
        expect(wrapper.returnType!.toSource(), original.returnType!.toSource(), reason: name);
        final calls = _Calls(helper);
        wrapper.accept(calls);
        final call = calls.calls.single;
        final params = moved.parameters!.parameters;
        final forwarded = [
          _transactions.contains(name) ? 'txn' : 'db',
          for (final p in original.parameters!.parameters)
            if (!{'exec', 'executor'}.contains(p.name!.lexeme)) p.name!.lexeme,
        ];
        expect(params.map((p) => p.name!.lexeme), forwarded, reason: name);
        final args = [
          for (final p in params)
            if (p.isNamed) '${p.name!.lexeme}: ${p.name!.lexeme}' else p.name!.lexeme,
        ];
        expect(_forwards(call, args), isTrue, reason: name);

        // Inlining at the dispatch site also checks executor selection, no-op
        // guards, transaction boundaries and post-update event delivery.
        final body = (moved.body as BlockFunctionBody).block;
        final statement = call.thisOrAncestorOfType<Statement>()!;
        var sql = body.statements.map((s) => s.toSource()).join(' ');
        if (_events.contains(name)) {
          expect(statement.toSource(), 'final n = await ${call.toSource()};');
          sql = sql.replaceFirst('return ', 'final n = await ');
        } else {
          final prefix = _reads.contains(name) || name.endsWith('Wearing') ? 'return' : 'await';
          expect(statement.toSource(), '$prefix ${call.toSource()};', reason: name);
        }
        final rebuilt = wrapper.body.toSource().replaceFirst(statement.toSource(), sql);
        final expected = original.body.toSource()
            .replaceAll('_adoptWearingSql', 'LocalDb._adoptWearingSql')
            .replaceAll(r'$kPrimaryDeviceId', r'${LocalDb.kPrimaryDeviceId}')
            .replaceAll('== kPrimaryDeviceId', '== LocalDb.kPrimaryDeviceId')
            .replaceAll('!= kPrimaryDeviceId', '!= LocalDb.kPrimaryDeviceId');
        expect(rebuilt, _events.contains(name) ? original.body.toSource() : expected,
            reason: name);
      }
    }
  });

  test('a database handle substituted inside a transaction is rejected', () {
    bool forwards(String handle) {
      final calls = _Calls('_ldbDeleteDevice');
      parseString(content: '''
        void f(dynamic db, String id) {
          db.scopedTransaction((txn) async { await _ldbDeleteDevice($handle, id); });
        }
      ''').unit.accept(calls);
      return _forwards(calls.calls.single, ['txn', 'id']);
    }
    expect(forwards('txn'), isTrue);
    expect(forwards('db'), isFalse);
  });
}
