// The band alarm's values have one home, a core that cannot reach the band, the
// database or a screen. Arming the band has another, a part of the headless
// sync library. Callers import them by name; nothing forwards them, and sync
// never goes back through app state for an alarm.
import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../tool/borders/engine.dart' show normalizeSource, resolveTarget;
import '../support/resolved_fixture.dart';

const _core = 'lib/alarms/core/legacy_schedule.dart';
const _sync = 'lib/sync/background_sync.dart';
const _service = 'lib/sync/legacy_alarm_service.dart';
const _mirror = 'lib/sync/legacy_alarm_sync.dart';

const _values = {
  'alarmArmsTonight',
  'alarmDaysFromMask',
  'alarmExpiryRetryDelay',
  'alarmGraceTimerDelay',
  'AlarmItem',
  'alarmLatchAlertAtMs',
  'alarmLatchAlertDelay',
  'alarmLatchAlertResumeDelay',
  'alarmMaskFromDays',
  'alarmRearmFrom',
  'AlarmScheduleEntry',
  'alarmsExpectTonight',
  'applyWakeTimeToAllDays',
  'armedEpochWithinSkewGrace',
  'armedSmartWakeWindowForAlarms',
  'defaultAlarmHour',
  'defaultAlarmMinute',
  'fillDefaultAlarmSchedule',
  'hasMultipleAlarmsSameDay',
  'inSmartWakeWindow',
  'kAlarmEveryDayMask',
  'kAlarmOneTime',
  'kAlarmSkewGrace',
  'kAlarmWeekdaysMask',
  'kAlarmWeekendsMask',
  'kOnceAlarmsKey',
  'labelForArmedAlarm',
  'migrateLegacyAlarms',
  'NextAlarmHit',
  'nextAlarmHit',
  'nextAlarmOccurrence',
  'nextOnceDateForTime',
  'parseLocalDateLabel',
  'parseOnceAlarms',
  'scheduleExpectsAlarmTonight',
  'seedEntryFromLegacyEpoch',
  'siriAlarmPlanForRequest',
  'siriTomorrowAlarmWeekday',
  'siriTomorrowDateForAlarms',
  'smartWakeWindowRange',
  'withOnceAlarm',
};

/// What needs the band's connection or the saved arm.
const _operations = {
  'AlarmArmResult',
  'alarmLatchFailed',
  'alarmNeedsResend',
  'armNextAlarm',
  'armNextScheduledOccurrence',
  'awaitAlarmLatch',
  'bindAlarmEpochToBand',
  'kAlarmRemoteId',
  'persistedAlarmEpoch',
  'saveArmedAlarmEpoch',
  'saveOnceAlarms',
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

/// Each of [names], with every file in [sources] that declares it.
Map<String, List<String>> _homes(
  Map<String, String> sources, [
  Set<String> names = _values,
]) {
  final homes = <String, List<String>>{for (final name in names) name: []};
  for (final MapEntry(key: path, value: source) in sources.entries) {
    for (final name in _declared(source)) {
      homes[name]?.add(path);
    }
  }
  return homes;
}

/// The routes by which a file of [sources] under lib/sync reaches app state:
/// directly, or through whatever the files it imports hand on.
List<String> _stateRoutes(Map<String, String> sources) {
  Iterable<String> targets(String path, bool Function(Directive) keep) sync* {
    final source = sources[path];
    if (source == null) return;
    final unit = parseString(content: source, throwIfDiagnostics: false).unit;
    for (final directive in unit.directives.whereType<UriBasedDirective>()) {
      if (!keep(directive)) continue;
      for (final uri in [
        directive.uri.stringValue!,
        if (directive is NamespaceDirective)
          for (final other in directive.configurations) other.uri.stringValue!,
      ]) {
        yield resolveTarget(path, uri);
      }
    }
  }

  final routes = <String>[];
  for (final origin in sources.keys.where((p) => p.startsWith('lib/sync/'))) {
    final seen = {origin};
    final queue = [
      for (final to in targets(origin, (_) => true)) [origin, to],
    ];
    while (queue.isNotEmpty) {
      final route = queue.removeLast();
      if (!seen.add(route.last)) continue;
      if (route.last.startsWith('lib/state/')) routes.add(route.join(' > '));
      for (final to in targets(route.last, (d) => d is ExportDirective)) {
        queue.add([...route, to]);
      }
    }
  }
  return routes;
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
      // 0ac6cd0b7 retired these helpers. 3f3ac8d9b added the range
      // shared by smart-wake detection and the editor.
      const removed = {'spentOneTimeAlarmIds', 'armedSmartWakeWindow'};
      final homes = _homes(tree, {..._values, ...removed});
      expect(homes, {
        for (final name in _values) name: [_core],
        for (final name in removed) name: isEmpty,
      });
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
          _homes({...tree, _mirror: '${tree[_mirror]}\n$copy\n'})['AlarmItem'],
          unorderedEquals([_core, _mirror]),
          reason: copy,
        );
      }
    });

    test('the core needs only JSON and the day label', () {
      final [json as ImportDirective, label as ImportDirective] = parseString(
        content: tree[_core]!,
      ).unit.directives.toList();
      expect(json.uri.stringValue, 'dart:convert');
      expect(
        resolveTarget(_core, label.uri.stringValue!),
        'lib/data/day_label.dart',
      );
      final show = label.combinators.single as ShowCombinator;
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

  group('no_sync_imports_state_for_alarm', () {
    test('no sync file reaches app state, directly or handed on', () {
      expect(_stateRoutes(tree), isEmpty);
    });

    test('both old imports and a detour are caught', () {
      const state = 'lib/state/alarm_schedule.dart';
      for (final from in [_sync, _mirror]) {
        expect(
          _stateRoutes({
            ...tree,
            from: "import '../state/alarm_schedule.dart';\n${tree[from]}",
          }),
          ['$from > $state'],
        );
        for (final forward in [
          "export '../state/alarm_schedule.dart';",
          "export 'day_label.dart' if (dart.library.io) "
              "'../state/alarm_schedule.dart';",
        ]) {
          expect(
            _stateRoutes({
              for (final path in [_sync, _mirror])
                path: path == from ? tree[path]! : '',
              'lib/data/db.dart': forward,
            }),
            ['$from > lib/data/db.dart > $state'],
            reason: forward,
          );
        }
      }
    });

    test('arming has one home, inside the headless sync library', () {
      expect(_homes(tree, _operations), {
        for (final name in _operations) name: [_service],
      });
      expect(
        _declared(tree[_service]!).where((name) => !name.startsWith('_')).toSet(),
        _operations,
      );
      final part = parseString(content: tree[_service]!).unit.directives.single;
      expect((part as PartOfDirective).uri?.stringValue, 'background_sync.dart');
      expect(File('lib/state/alarm_schedule.dart').existsSync(), isFalse);
    });
  });
}
