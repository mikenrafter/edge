import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:flutter_test/flutter_test.dart';

// Only methods changed in this fold use the incoming implementation.
final _upstream = _methods(Process.runSync('git', [
  'show', '73f3bd67658704424880f4d3fbe0644563ce4547:lib/data/db.dart',
]).stdout as String);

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

  test('vendor_io_keeps_generation_and_transaction', () {
    const parent = 'f4dd155c54d57bac092e171db4d3eacc14668499';
    final old = Process.runSync('git', ['show', '$parent:lib/data/db.dart']);
    expect(old.exitCode, 0, reason: '${old.stderr}');
    final before = _methods(old.stdout as String);
    final source = File('lib/data/db.dart').readAsStringSync();
    final after = _methods(source);
    for (final name in [
      'putObservations', 'putObservation', 'putVendorSleepEpochs', '_refuseAfterReset',
    ]) {
      expect(after[name]!.toSource(), before[name]!.toSource(), reason: name);
    }

    const reads = [
      'lastVendorSleepEndTsByDevice', 'vendorSleepNights', 'importedMeasurements',
      'importedMeasurementsOfKinds', 'importedWorkouts', 'externalHrForSession',
    ];
    const writes = [
      '_putVendorSleepEpochs', 'putImportedMeasurements', 'deleteImportedMeasurementsMissing',
      'putImportedWorkouts', 'deleteImportedWorkout', 'supersedeImportedWorkout',
      'deleteImportedWorkoutsFrom', 'deleteImportedWorkoutsMissing', 'appendExternalHr',
    ];
    const observations = [
      '_putObservations', 'deviceDaySteps', 'observationsForDay',
      'deviceObservationValues', 'deleteOutOfRangeGarminObservations',
    ];
    for (final (file, names) in [
      ('db_vendor_reads.dart', reads),
      ('db_vendor_writes.dart', writes),
      ('db.dart', observations),
    ]) {
      if (file != 'db.dart') {
        expect(source.contains("part '$file';"), isTrue, reason: file);
      }
      final unit = parseString(content: File('lib/data/$file').readAsStringSync()).unit;
      final functions = {
        for (final f in unit.declarations.whereType<FunctionDeclaration>())
          f.name.lexeme: f.functionExpression,
      };
      for (final name in names) {
        final original = (const {'importedWorkouts', 'putImportedWorkouts',
            'supersedeImportedWorkout', 'deviceDaySteps'}.contains(name)
            ? _upstream : before)[name]!;
        final wrapper = after[name]!;
        expect(wrapper.parameters!.toSource(), original.parameters!.toSource(), reason: name);
        expect(wrapper.returnType!.toSource(), original.returnType!.toSource(), reason: name);
        final stem = name.startsWith('_') ? name.substring(1) : name;
        final helper = '_ldb${stem[0].toUpperCase()}${stem.substring(1)}';
        final moved = functions[helper]!;
        final calls = _Calls(helper);
        wrapper.accept(calls);
        final call = calls.calls.single;
        final transaction = writes.contains(name) || name == '_putObservations';
        final params = moved.parameters!.parameters;
        final expected = [
          transaction ? 'txn' : 'db',
          if (name == '_putVendorSleepEpochs')
            ...['sorted', 'spans', 'now', 'deviceId', 'source', 'wholeNights']
          else
            for (final p in original.parameters!.parameters) p.name!.lexeme,
          if (name == 'deleteImportedWorkoutsFrom') 'marks',
        ];
        expect(params.map((p) => p.name!.lexeme), expected, reason: name);
        final args = [
          for (final p in params)
            if (p.isNamed) '${p.name!.lexeme}: ${p.name!.lexeme}' else p.name!.lexeme,
        ];
        expect(_forwards(call, args), isTrue, reason: name);

        // Check the whole method after inlining, including the cursor loop,
        // flush before prior-night lookup and all no-op paths before open.
        final body = (moved.body as BlockFunctionBody).block;
        final statement = call.thisOrAncestorOfType<Statement>()!;
        final returnsValue = transaction
            ? name.endsWith('Missing')
            : name != 'deleteOutOfRangeGarminObservations';
        final prefix = returnsValue ? 'return' : 'await';
        expect(statement.toSource(), '$prefix ${call.toSource()};', reason: name);
        final sql = body.statements.map((s) => s.toSource()).join(' ');
        final rebuilt = wrapper.body.toSource().replaceFirst(statement.toSource(), sql);
        var prior = original.body.toSource()
            .replaceAll('db.transaction(', 'db.scopedTransaction(')
            .replaceAll('_kVendorNightChainSec', 'LocalDb._kVendorNightChainSec')
            .replaceAll('await setCursor(', 'await LocalDb.setCursor(');
        if (name == 'deviceDaySteps') {
          prior = prior.replaceFirst('final rows = await (await instance).query(',
              'final db = await instance; final rows = await db.query(');
        }
        expect(rebuilt, prior, reason: name);
      }
    }
  });

  test('vendor writes reject a batch dispatched on the outer database', () {
    bool forwards(String handle) {
      const method = '_ldbPutObservations';
      final calls = _Calls(method);
      parseString(content: '''
        void f(dynamic db, dynamic rows, dynamic deviceId, dynamic cursors) {
          db.scopedTransaction((txn) async {
            await $method($handle, rows, deviceId, cursors);
          });
        }
      ''').unit.accept(calls);
      return _forwards(calls.calls.single, ['txn', 'rows', 'deviceId', 'cursors']);
    }
    expect(forwards('txn'), isTrue);
    expect(forwards('db'), isFalse);
  });

  test('coverage_io_preserves_commit_gate_and_handle_dispatch', () {
    const parent = '2ddd325ea44d2239499df009eb23114c456f4633';
    final old = Process.runSync('git', ['show', '$parent:lib/data/db.dart']);
    expect(old.exitCode, 0, reason: '${old.stderr}');
    final before = _methods(old.stdout as String);
    final source = File('lib/data/db.dart').readAsStringSync();
    final after = _methods(source);
    for (final name in ['commitSyncBatch', '_commitSyncBatchLocked', 'liveStepsForDay']) {
      expect(after[name]!.toSource(), before[name]!.toSource(), reason: name);
    }

    const reads = {
      'hasLiveCoverageWindow': ['db', 'startTs', 'endTs', 'source'],
      'phoneStepsForDay': ['db', 'day'],
      'phoneCoverageForDay': ['db', 'day'],
      'resolvedStepsForDay': ['db', 'day'],
      'coverageWindowsOverlapping': ['db', 'loSec', 'hiSec', 'source'],
      'signalPriority': ['db', 'signal'],
      'userSetSignals': ['db'],
      'signalPriorities': ['db'],
      'coverageIntervals': ['db', 'signal', 'from', 'to'],
      'coverageDevicesByDay': ['db', 'signals', 'fromSec', 'toSec'],
    };
    const writes = {
      '_extendCoverageVia': [
        'txn', 'deviceId', 'samples', 'sampleSecs', 'rrOnly', 'neutrals',
        'toleranceSec', 'deviceFamily',
      ],
      'addLiveCoverage': ['db', 'w', 'steps', 'day', 'source', 'deviceId'],
      'replacePhoneCoverageForDay': ['txn', 'day', 'windows'],
      'clearPhoneCoverage': ['db'],
      'setSignalPriority': ['txn', 'name', 'order'],
      'clearSignalPriority': ['db', 'signal'],
    };
    for (final (part, methods) in [
      ('db_coverage_reads.dart', reads),
      ('db_coverage_writes.dart', writes),
    ]) {
      expect(source.contains("part '$part';"), isTrue, reason: part);
      final unit = parseString(content: File('lib/data/$part').readAsStringSync()).unit;
      final functions = {
        for (final f in unit.declarations.whereType<FunctionDeclaration>())
          f.name.lexeme: f.functionExpression,
      };
      for (final entry in methods.entries) {
        final name = entry.key;
        final original = (name == 'hasLiveCoverageWindow' ? _upstream : before)[name]!;
        final wrapper = after[name]!;
        expect(wrapper.parameters!.toSource(), original.parameters!.toSource(), reason: name);
        expect(wrapper.returnType!.toSource(), original.returnType!.toSource(), reason: name);
        final stem = name.startsWith('_') ? name.substring(1) : name;
        final helper = '_ldb${stem[0].toUpperCase()}${stem.substring(1)}';
        final moved = functions[helper]!;
        final calls = _Calls(helper);
        wrapper.accept(calls);
        final call = calls.calls.single;
        final params = moved.parameters!.parameters;
        expect(params.map((p) => p.name!.lexeme), entry.value, reason: name);
        final args = [
          for (final p in params)
            if (p.isNamed) '${p.name!.lexeme}: ${p.name!.lexeme}' else p.name!.lexeme,
        ];
        expect(_forwards(call, args), isTrue, reason: name);

        // Rebuild the parent around the SQL. This pins both stillValid calls,
        // post-commit events and the read hook before the window projection.
        final body = (moved.body as BlockFunctionBody).block;
        final statement = call.thisOrAncestorOfType<Statement>()!;
        var sql = body.statements.map((s) => s.toSource()).join(' ');
        final String prefix;
        if (name == 'coverageWindowsOverlapping') {
          prefix = 'final rows = await';
          sql = sql.replaceFirst('return ', 'final rows = await ');
        } else {
          prefix = reads.containsKey(name) || name == 'clearPhoneCoverage' ? 'return' : 'await';
        }
        expect(statement.toSource(), '$prefix ${call.toSource()};', reason: name);
        final rebuilt = wrapper.body.toSource().replaceFirst(statement.toSource(), sql);
        final prior = original.body.toSource()
            .replaceAll('kPrimaryDeviceId', 'LocalDb.kPrimaryDeviceId')
            .replaceAll('kStepSourcePhone', 'LocalDb.kStepSourcePhone');
        expect(rebuilt, prior, reason: name);
      }
    }
  });

  test('priority writes reject a database substituted for the transaction', () {
    bool forwards(String handle) {
      final calls = _Calls('_ldbSetSignalPriority');
      parseString(content: '''
        void f(dynamic db, dynamic name, dynamic order) {
          db.scopedTransaction((txn) async {
            await _ldbSetSignalPriority($handle, name, order);
          });
        }
      ''').unit.accept(calls);
      return _forwards(calls.calls.single, ['txn', 'name', 'order']);
    }
    expect(forwards('txn'), isTrue);
    expect(forwards('db'), isFalse);
  });
}
