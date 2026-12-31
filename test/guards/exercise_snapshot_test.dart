import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/ui2/activity/catalogue.dart';

// Git blob at 34de2b619:lib/ui2/activity/wger_exercises.g.dart. A blob pin
// survives rebases without checking in a second copy of the 195 definitions.
const _blob = 'e6b7c866c748ee108038edf7b50bba077de7b5e8';
const _old = 'lib/ui2/activity/wger_exercises.g.dart';
const _new = 'lib/days/core/wger_exercises.g.dart';
const _owner = 'lib/days/core/exercises.dart';
const _ui = 'lib/ui2/activity/catalogue.dart';
const _directive = "part 'wger_exercises.g.dart';";
const _originalOwner = "part of 'catalogue.dart';";
const _newOwner = "part of 'exercises.dart';";
const _start = '  ExerciseDef(\n';

String _pinned() {
  final result = Process.runSync('git', ['cat-file', 'blob', _blob],
      stdoutEncoding: utf8);
  expect(result.exitCode, 0, reason: result.stderr as String);
  return result.stdout as String;
}

bool _matches(String original, String moved) =>
    original.split(_originalOwner).length == 2 &&
    original.replaceFirst(_originalOwner, _newOwner) == moved;

void main() {
  test('prefix_ends_at_row_195', () {
    expect(File(_old).existsSync(), isFalse);
    expect(File(_ui).readAsStringSync(), isNot(contains(_directive)));
    expect(File(_owner).readAsStringSync().split(_directive), hasLength(2));
    final source = File(_new).readAsStringSync();
    expect(source, contains(_newOwner));
    expect(_start.allMatches(source), hasLength(195));
    expect('ExerciseCredit('.allMatches(source), hasLength(380));
    final notice = File('NOTICE.md').readAsStringSync();
    expect(notice, contains(_new));
    expect(notice, isNot(contains(_old)));
  });

  test('ordered_rows_equal_pinned_snapshot', () {
    final before = _pinned();
    final expected = before.replaceFirst(_originalOwner, _newOwner);
    final a = expected.indexOf(_start);
    final b = expected.indexOf(_start, a + 1);
    final c = expected.indexOf(_start, b + 1);
    final first = expected.substring(a, b);
    final second = expected.substring(b, c);
    expect(_matches(before, expected), isTrue);
    expect(_matches(before, expected.replaceRange(a, c, second + first)), isFalse);
    expect(_matches(before, expected.replaceRange(b, c, first)), isFalse);
    expect(_matches(before, expected.replaceFirst('Mariano_O', 'changed')), isFalse);
    expect(_matches(before, File(_new).readAsStringSync()), isTrue,
        reason: 'Only the owning library may differ from the pinned blob.');
  });

  test('lookup_crosses_the_cut_once', () {
    final keys = RegExp(r'^    "(wger:[0-9a-f-]+)",$', multiLine: true)
        .allMatches(_pinned())
        .map((m) => m.group(1)!)
        .toList();
    expect(keys, hasLength(195));
    // bd23efb24 and 2eac6db05 add calisthenics and dips before wger.
    // Compare the full ordered prefix against the incoming catalogue.
    final original = Process.runSync('git', [
      'show', '73f3bd67658704424880f4d3fbe0644563ce4547:lib/ui2/activity/catalogue.dart',
    ]);
    expect(original.exitCode, 0);
    final source = original.stdout as String;
    final prefix = source.substring(source.indexOf('const _edgeExerciseLibrary'),
        source.indexOf('const exerciseLibrary'));
    final expected = RegExp(r"  ExerciseDef\(\n    '([^']+)',")
        .allMatches(prefix).map((m) => m[1]!).toList();
    expect(coreExerciseCount, 20);
    expect(calisthenicsExerciseCount, 52);
    final cut = coreExerciseCount + calisthenicsExerciseCount;
    expect(expected, hasLength(cut));
    expect(exerciseLibrary.take(cut).map((e) => e.key), expected);
    expect(wgerExerciseCount, keys.length);
    expect(exerciseLibrary[coreExerciseCount - 1].key, 'dip');
    expect(exerciseLibrary[coreExerciseCount].key, 'handstand_push_up');
    expect(exerciseLibrary[cut - 1].key, 'planche');
    expect(exerciseLibrary[cut].key, keys.first);
    expect(exerciseLibrary.last.key, keys.last);
    expect(exerciseLibrary.skip(cut).map((e) => e.key), keys);
    expect(exerciseLibrary.map((e) => e.key).toSet(), hasLength(267));
    for (final row in exerciseLibrary) {
      expect(exerciseByKey(row.key), same(row), reason: row.key);
    }
    expect(exerciseByKey('wger:absent'), isNull);
    expect(File(_old).existsSync(), isFalse);
  });

  test('offline_writer_reproduces_the_pinned_snapshot', () async {
    final scratch = Directory.systemTemp.createTempSync('wger-writer-');
    addTearDown(() => scratch.deleteSync(recursive: true));
    final source = _pinned();
    File.fromUri(scratch.uri.resolve('wger_exercises.g.dart'))
        .writeAsStringSync(source);
    // Compile the pinned part as data in its own library. Feed the actual
    // writer normalized values in reverse order, without precomputed steps.
    // The output directory has neither a generated file nor a network client.
    final runner = File.fromUri(scratch.uri.resolve('catalogue.dart'));
    runner.writeAsStringSync('''
import 'dart:io';
import '${File(_owner).absolute.uri}' show ExerciseDef, ExerciseCredit;
import '${File('tool/update_wger_exercises.dart').absolute.uri}' as generator;
part 'wger_exercises.g.dart';

Future<void> main(List<String> args) async {
  final rows = [
    for (final e in _wgerExerciseLibrary.reversed)
      generator.WgerExercise(
        uuid: e.sourceId!, label: e.label, localizedLabels: e.localizedLabels,
        aliases: e.aliases, primaryMuscles: e.primaryMuscles,
        secondaryMuscles: e.secondaryMuscles, category: e.category,
        equipment: e.equipment, updatedAt: e.sourceUpdatedAt!,
        credits: [
          for (final c in e.sourceCredits)
            generator.WgerCredit(c.licenseName, c.licenseUrl, c.author),
        ],
      ),
  ];
  if (args.isEmpty) {
    await generator.writeWgerSnapshot(Directory.current, rows);
    return;
  }

  final dropped = rows.removeLast();
  try {
    await generator.writeWgerSnapshot(Directory.current, rows);
  } on StateError catch (error) {
    if (!error.message.contains(dropped.uuid)) rethrow;
    return;
  }
  throw StateError('Writer accepted a missing exercise UUID.');
}
''');
    final output = File.fromUri(scratch.uri.resolve(_new));
    output.parent.createSync(recursive: true);
    final result = await Process.run('dart', [runner.path],
        workingDirectory: scratch.path);
    expect(result.exitCode, 0, reason: result.stderr as String);
    expect(File.fromUri(scratch.uri.resolve(_old)).existsSync(), isFalse);
    expect(_matches(source, output.readAsStringSync()), isTrue,
        reason: 'Regeneration must reproduce all row bytes and credits.');
    final before = output.readAsBytesSync();
    expect(before, File(_new).readAsBytesSync());

    final retry = await Process.run('dart', [runner.path, '--drop-one'],
        workingDirectory: scratch.path);
    expect(retry.exitCode, 0, reason: retry.stderr as String);
    expect(output.readAsBytesSync(), before);
    expect(File.fromUri(scratch.uri.resolve(_old)).existsSync(), isFalse);
    expect(output.parent.listSync().map((entry) => entry.path), [output.path],
        reason: 'A refused write must leave no .wger-* staging directory.');
  });
}
