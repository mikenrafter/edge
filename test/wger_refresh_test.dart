import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../tool/update_wger_exercises.dart' show checkWgerRefresh;
import '../tool/wger_weightlifting_selection.dart';

const _a = 'a8a4ea81-9531-48e1-b6dc-f7621c7b9283';
const _b = '1b020b3a-3732-4c7e-92fd-a0cec90ed69b';

String _snapshot(List<String> ids) => [
  'const _wgerExerciseLibrary = <ExerciseDef>[',
  for (final id in ids) ...[
    '  ExerciseDef(',
    '    "wger:$id",',
    '    "Lift",',
    '    ["Back"],',
    '    sourceId: "$id",',
    '  ),',
  ],
  '];',
].join('\n');

Matcher _refusal(String reason) =>
    throwsA(isA<StateError>().having((e) => e.message, 'message', contains(reason)));

void main() {
  const cleanup = 'Delete lib/ui2/activity/wger_exercises.g.dart';
  late Directory root;
  late File core;
  late File ui;

  setUp(() {
    root = Directory.systemTemp.createTempSync('wger-refresh-');
    core = File('${root.path}/lib/days/core/wger_exercises.g.dart');
    ui = File('${root.path}/lib/ui2/activity/wger_exercises.g.dart');
    core.parent.createSync(recursive: true);
    ui.parent.createSync(recursive: true);
  });
  tearDown(() => root.deleteSync(recursive: true));

  test('refresh_targets_only_the_core_snapshot', () {
    // Exercise the writer's path resolution against the checked-in file.
    // No fetch or write is needed to test the loss of either boundary key.
    final root = Directory.current;
    final actual = File('lib/days/core/wger_exercises.g.dart').readAsStringSync();
    expect(actual, contains("part of 'exercises.dart';"));
    expect(actual, contains('See NOTICE.md and docs/notice.html.'));
    expect(File('lib/ui2/activity/wger_exercises.g.dart').existsSync(), isFalse);
    final reviewed = wgerWeightliftingSelection.keys.toSet();
    checkWgerRefresh(root, reviewed);
    for (final missing in [_a, '9564ab2d-2534-4b47-bdf7-f2f653aae3de']) {
      expect(reviewed, contains(missing));
      expect(() => checkWgerRefresh(root, reviewed.difference({missing})),
          _refusal(missing));
    }
  });

  test('refresh_cannot_orphan_a_moved_uuid', () {
    ui.writeAsStringSync(_snapshot([_b]));
    expect(() => checkWgerRefresh(root, {_a}), _refusal(_b));
    expect(() => checkWgerRefresh(root, {_a, _b}), _refusal(cleanup));
    core.writeAsStringSync(_snapshot([_a]));
    expect(() => checkWgerRefresh(root, {_b}), _refusal(_a));
    expect(() => checkWgerRefresh(root, {_a}), _refusal(_b));
    expect(() => checkWgerRefresh(root, {_a, _b}), _refusal(cleanup));
    expect(core.readAsStringSync(), _snapshot([_a]));
    expect(ui.readAsStringSync(), _snapshot([_b]));
    ui.deleteSync();
    expect(() => checkWgerRefresh(root, {_b}), _refusal(_a));
    checkWgerRefresh(root, {_a, _b});
    expect(ui.existsSync(), isFalse);
  });

  test('a malformed row cannot hide behind a readable source ID', () {
    final pair = _snapshot([_a, _b]);
    core.writeAsStringSync(pair);
    checkWgerRefresh(root, {_a, _b});
    for (final broken in [
      pair.replaceFirst('sourceId: "$_a",', ''),
      pair.replaceFirst('sourceId: "$_a",', 'sourceId: "$_b",'),
      pair.replaceFirst('wger:$_a', 'wger:broken'),
      _snapshot([_a, _a]),
      _snapshot([]),
    ]) {
      core.writeAsStringSync(broken);
      expect(() => checkWgerRefresh(root, {_a, _b}), throwsStateError);
    }
    ui.writeAsStringSync(_snapshot([_a]));
    core.writeAsStringSync(_snapshot([_a]));
    expect(() => checkWgerRefresh(root, {_a, _b}),
        _refusal('Duplicate existing wger UUID: $_a'));
    expect(() => checkWgerRefresh(root, {_a, _b}), _refusal(cleanup));
  });
}
