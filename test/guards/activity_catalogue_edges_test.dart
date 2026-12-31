import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../tool/borders/engine.dart' show resolveTarget;

const _athlete = 'lib/compute/athlete_type.dart';
const _workout = 'lib/state/workout_controller.dart';
const _store = 'lib/data/hyrox_store.dart';
const _reconciler = 'lib/state/hyrox_reconciler.dart';
const _plan = 'lib/data/hyrox_plan.dart';
const _core = 'lib/days/core/activity_catalogue.dart';
const _ui = 'lib/ui2/activity/catalogue.dart';
const _protocol = 'package:openstrap_protocol/openstrap_protocol.dart';

// Include what a facade exposes, without treating unrelated private imports
// (for example LiveDraft's UI dependencies) as part of the caller's API.
Set<String> _visible(String root, Map<String, String> overrides,
    {Map<String, List<Directive>>? cache}) {
  final seen = <String>{};
  void visit(String path, {required bool imports}) {
    if (!seen.add(path) || !path.startsWith('lib/')) return;
    List<Directive> read() {
      final content = overrides[path] ?? File(path).readAsStringSync();
      return parseString(content: content).unit.directives.toList();
    }
    for (final d in cache?.putIfAbsent(path, read) ?? read()) {
      if (d is PartOfDirective) {
        final owner = d.uri?.stringValue;
        if (owner != null) visit(resolveTarget(path, owner), imports: false);
      } else if (d is PartDirective) {
        visit(resolveTarget(path, d.uri.stringValue!), imports: imports);
      } else if (d is NamespaceDirective && (imports || d is ExportDirective)) {
        for (final uri in [d.uri, ...d.configurations.map((c) => c.uri)]) {
          visit(resolveTarget(path, uri.stringValue!), imports: false);
        }
      }
    }
  }
  visit(root, imports: true);
  return seen..remove(root);
}

List<String> _problems([Map<String, String> overrides = const {}]) {
  final errors = <String>[];
  for (final (caller, requiredPath, forbidden) in [
    (_athlete, _core, _ui),
    (_workout, _core, _ui),
    (_store, _plan, _reconciler),
    (_reconciler, _plan, _protocol),
  ]) {
    final targets = _visible(caller, overrides);
    if (!targets.contains(requiredPath)) errors.add('$caller lacks $requiredPath');
    if (targets.contains(forbidden)) errors.add('$caller reaches $forbidden');
  }
  if (!File(_core).existsSync()) {
    errors.add('missing $_core');
  } else if (_visible(_core, overrides).isNotEmpty) {
    errors.add('activity facts must be a pure leaf');
  }
  for (final path in [_plan, _store, _reconciler]) {
    final source = overrides[path] ?? File(path).readAsStringSync();
    final unit = parseString(content: source).unit;
    final bindings = [
      for (final decl in unit.declarations.whereType<TopLevelVariableDeclaration>())
        for (final variable in decl.variables.variables)
          if (variable.name.lexeme == 'kHyroxDoubleTapEventId')
            variable.initializer?.toSource(),
    ];
    if (path == _plan) {
      if (bindings.singleOrNull != 'EventId.doubleTap' ||
          !_visible(path, overrides).contains(_protocol)) {
        errors.add('plan must bind the protocol event');
      }
    } else {
      if (bindings.isNotEmpty) errors.add('$path copies the event');
      if (!RegExp(r'whereArgs:\s*\[\s*kHyroxDoubleTapEventId\s*,')
          .hasMatch(unit.toSource())) {
        errors.add('$path must query by the shared event');
      }
    }
  }
  return errors;
}

void main() {
  test('data_never_reaches_ui_directly_and_hyrox_never_imports_state', () {
    const csv = 'lib/data/csv_export.dart';
    const exercises = 'lib/days/core/exercises.dart';
    const favorites = 'lib/ui2/activity/favorites.dart';
    const app = 'lib/state/app_state.dart';
    final cache = <String, List<Directive>>{};
    final paths = Directory('lib/data')
        .listSync(recursive: true, followLinks: false)
        .whereType<File>()
        .map((file) => file.path.replaceAll(r'\', '/'))
        .where((path) => path.endsWith('.dart'))
        .toSet();
    expect(paths, containsAll([_store, _plan, csv]));

    Set<String> forbidden(String path, [Map<String, String> overrides = const {}]) {
      final targets = _visible(path, overrides,
          cache: overrides.isEmpty ? cache : null);
      return targets.where((target) {
        if (target.startsWith('lib/ui2/') || target.startsWith('lib/ui/')) {
          return true;
        }
        return path.startsWith('lib/data/hyrox_') &&
            target.startsWith('lib/state/');
      }).toSet();
    }

    // Conditional exports, package spellings and both part directions can
    // hide a dependency from a scan of literal import lines.
    expect(forbidden(csv, {
      csv: "import 'bridge.dart';",
      'lib/data/bridge.dart': "export 'day_label.dart' "
          "if (dart.library.html) 'package:openstrap_edge/ui2/activity/catalogue.dart';",
    }), contains(_ui));
    expect(forbidden(csv, {
      csv: "part '../ui2/activity/wger_exercises.g.dart';",
      'lib/ui2/activity/wger_exercises.g.dart': "part of '../activity/catalogue.dart';",
    }), contains('lib/ui2/activity/wger_exercises.g.dart'));
    expect(forbidden(csv, {
      csv: "part of '../ui2/activity/catalogue.dart';",
    }), contains(_ui));
    expect(forbidden(_store, {
      _store: "import 'hyrox_plan.dart' if (dart.library.io) "
          "'../state/hyrox_reconciler.dart';",
    }), contains(_reconciler));

    for (final path in paths) {
      expect(forbidden(path), isEmpty, reason: path);
    }
    expect(_visible(csv, {}, cache: cache), contains(exercises));
    expect(_visible(_workout, {}, cache: cache), isNot(contains(_ui)));
    expect(_visible(app, {}, cache: cache), isNot(contains(favorites)));
  });

  test('load_and_hyrox_edges_are_gone', () {
    expect(_problems(), isEmpty);
    final athlete = File(_athlete).readAsStringSync();
    final store = File(_store).readAsStringSync();
    final plan = File(_plan).readAsStringSync();
    expect(_problems({
      _athlete: "import 'shim.dart';\n$athlete",
      'lib/compute/shim.dart': "export 'package:openstrap_edge/ui2/activity/catalogue.dart';",
    }), contains('$_athlete reaches $_ui'));
    expect(_problems({
      _store: "import 'hyrox_plan.dart' if (dart.library.io) '../state/hyrox_reconciler.dart';\n$store",
    }), contains('$_store reaches $_reconciler'));
    expect(_problems({_plan: plan.replaceFirst('EventId.doubleTap', '14')}),
        contains('plan must bind the protocol event'));
    expect(_problems({_store: store.replaceFirst('kHyroxDoubleTapEventId', '14')}),
        contains('$_store must query by the shared event'));
  });

  test('favorite_owner_is_not_ui', () {
    const app = 'lib/state/app_state.dart';
    const ui = 'lib/ui2/activity/favorites.dart';
    const owner = 'lib/state/favorite_activities.dart';
    const codec = 'lib/days/core/favorite_activities.dart';
    const prefs = 'lib/platform/prefs.dart';
    final fromApp = _visible(app, {});
    expect(fromApp, isNot(contains(ui)));
    expect(fromApp, contains(owner));
    expect(_visible(owner, {}), containsAll([prefs, codec]));
    expect(_visible(codec, {}), unorderedEquals([_core, 'dart:convert']));
    expect(_visible(ui, {}), isNot(contains(prefs)));
    for (final path in [
      ui,
      'lib/ui2/activity/picker.dart',
      'lib/ui2/activity/setup.dart',
      'lib/ui2/activity/summary.dart',
      'lib/ui2/screens/workout_screen.dart',
    ]) {
      expect(_visible(path, {}), isNot(contains(owner)), reason: path);
      expect(File(path).readAsStringSync(), isNot(contains('Prefs.favoriteActivities')));
    }
    final source = File(ui).readAsStringSync();
    expect(_visible(ui, {
      ui: "export '../../state/favorite_activities.dart';\n$source",
    }), contains(owner));
  });

  test('exercise values have no presentation dependency', () {
    const values = 'lib/days/core/exercises.dart';
    const generated = 'lib/days/core/wger_exercises.g.dart';
    expect(_visible(_ui, {}), contains(values));
    expect(_visible(values, {})..remove(generated), isEmpty);
    final source = File(values).readAsStringSync();
    expect(_visible(values, {
      values: "import 'package:flutter/widgets.dart';\n$source",
    }), contains('package:flutter/widgets.dart'));
  });
}
