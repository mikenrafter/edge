// The band alarm's values have one home, a core that cannot reach the band, the
// database or a screen. Callers import it by name; nothing forwards it.
import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../tool/borders/engine.dart' show normalizeSource, resolveTarget;
import '../support/resolved_fixture.dart';

const _core = 'lib/alarms/core/legacy_schedule.dart';
const _old = 'lib/state/alarm_schedule.dart';

const _values = {
  'alarmArmsTonight',
  'alarmDaysFromMask',
  'alarmExpiryRetryDelay',
  'AlarmItem',
  'alarmMaskFromDays',
  'AlarmScheduleEntry',
  'alarmsExpectTonight',
  'armedEpochWithinSkewGrace',
  'armedSmartWakeWindow',
  'armedSmartWakeWindowForAlarms',
  'defaultAlarmHour',
  'defaultAlarmMinute',
  'hasMultipleAlarmsSameDay',
  'inSmartWakeWindow',
  'kAlarmEveryDayMask',
  'kAlarmOneTime',
  'kAlarmSkewGrace',
  'kAlarmWeekdaysMask',
  'kAlarmWeekendsMask',
  'labelForArmedAlarm',
  'migrateLegacyAlarms',
  'NextAlarmHit',
  'nextAlarmHit',
  'nextOnceDateForTime',
  'parseLocalDateLabel',
  'siriAlarmPlanForRequest',
  'siriTomorrowDateForAlarms',
  'spentOneTimeAlarmIds',
};

final _typeName = RegExp(
  r'\b(?:class|enum|mixin|typedef|extension type)\s+(?:const\s+)?(\w+)',
);

/// The names [source] declares at the top level, of any kind.
Iterable<String> _declared(String source) sync* {
  final unit = parseString(content: source, throwIfDiagnostics: false).unit;
  for (final declaration in unit.declarations) {
    switch (declaration) {
      case FunctionDeclaration(:final name):
        yield name.lexeme;
      case TopLevelVariableDeclaration(:final variables):
        yield* variables.variables.map((v) => v.name.lexeme);
      default:
        final name = _typeName.firstMatch(declaration.toSource())?.group(1);
        if (name != null) yield name;
    }
  }
}

/// Each pinned value, with every file in [sources] that declares it.
Map<String, List<String>> _homes(Map<String, String> sources) {
  final homes = <String, List<String>>{for (final name in _values) name: []};
  for (final MapEntry(key: path, value: source) in sources.entries) {
    for (final name in _declared(source)) {
      homes[name]?.add(path);
    }
  }
  return homes;
}

void main() {
  late final Map<String, String> tree;
  setUpAll(() {
    tree = {
      for (final file in Directory('lib').listSync(recursive: true))
        if (file is File && file.path.endsWith('.dart'))
          normalizeSource(file.path): file.readAsStringSync(),
    };
  });

  group('legacy_values_have_one_pure_owner', () {
    test('every value is declared once, in the core', () {
      expect(_homes(tree), {for (final name in _values) name: [_core]});
      expect(_declared(tree[_core]!).toSet(), _values);
    });

    test('a second declaration of any kind is caught', () {
      for (final copy in [
        'class AlarmItem {}',
        'typedef AlarmItem = int;',
        'mixin AlarmItem {}',
        'extension type const AlarmItem(int id) {}',
        'const AlarmItem = 1;',
        'int AlarmItem() => 1;',
      ]) {
        expect(
          _homes({...tree, _old: '${tree[_old]}\n$copy\n'})['AlarmItem'],
          unorderedEquals([_core, _old]),
          reason: copy,
        );
      }
    });

    test('the core needs only the day label', () {
      final directives = parseString(
        content: tree[_core]!,
      ).unit.directives.whereType<UriBasedDirective>();
      final only = directives.single as ImportDirective;
      expect(
        resolveTarget(_core, only.uri.stringValue!),
        'lib/data/day_label.dart',
      );
      final show = only.combinators.single as ShowCombinator;
      expect([for (final name in show.shownNames) name.name], ['dayLabelOf']);
    });

    test('no file forwards the core', () {
      expect([
        for (final MapEntry(key: path, value: source) in tree.entries)
          if (source.contains('legacy_schedule.dart'))
            for (final export in parseString(
              content: source,
              throwIfDiagnostics: false,
            ).unit.directives.whereType<ExportDirective>())
              if (resolveTarget(path, export.uri.stringValue!) == _core) path,
      ], isEmpty);
    });

    for (final (what, path, source) in const [
      ('the band', 'ble/ble_engine.dart', 'class BleEngine {}'),
      ('storage', 'data/db.dart', 'class LocalDb {}'),
      ('app state', 'state/app_state.dart', 'class AppState {}'),
    ]) {
      test('the border refuses a core that reaches $what', () async {
        await checkResolvedFixture(
          {_core.substring(4): "import '../../$path';", path: source},
          true,
          from: _core,
          to: 'lib/$path',
          reason: 'core reaches non-core',
        );
      });
    }
  });
}
