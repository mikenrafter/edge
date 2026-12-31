// The reset gate, the band label and the log writer live in cores. These walks
// keep Bluetooth, storage, compute and everything below them off the old
// lib/sync/ paths, and sync itself off app state, however the route is spelled.
import 'dart:collection';
import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../tool/borders/engine.dart' show normalizeSource, resolveTarget;

const _resetGate = 'lib/sync/reset_gate.dart';
const _pairedDevice = 'lib/sync/paired_device.dart';
const _fileLog = 'lib/sync/file_log.dart';
const _syncPolicy = 'lib/sync/sync_policy.dart';

/// The iOS restore wake starts a whole headless sync. Its two edges are
/// removed with the native wake work, not here.
const _restoreWake = {
  ('lib/ble/ios_ble_restore.dart', 'lib/sync/background_sync.dart'),
  ('lib/ble/ios_ble_restore.dart', 'lib/sync/headless_gate.dart'),
};

/// Folders and root files on the app side of sync, which may use its facades.
const _appSide = {
  'ai', 'app.dart', 'app_owners.dart', 'main.dart', 'state', 'support', //
  'sync', 'theme', 'ui2', 'widget',
};

typedef _Graph = Map<String, Set<String>>;

/// The edges that [files] declare. A part shares its library's scope, so it
/// also points at its owner: by its own URI, or, where it only gives the
/// library's name, by the owner's `part`.
_Graph _edges(Map<String, String> files) {
  final graph = <String, Set<String>>{};
  void add(String from, String to) => (graph[from] ??= {}).add(to);
  for (final MapEntry(key: path, value: source) in files.entries) {
    graph[path] ??= {};
    for (final directive in parseString(
      content: source,
      throwIfDiagnostics: false,
    ).unit.directives) {
      final uri = switch (directive) {
        UriBasedDirective(:final uri) => uri,
        PartOfDirective(:final uri) => uri,
        _ => null,
      };
      if (uri == null) continue;
      final to = resolveTarget(path, uri.stringValue!);
      add(path, to);
      if (directive is PartDirective) add(to, path);
      if (directive is NamespaceDirective) {
        for (final arm in directive.configurations) {
          add(path, resolveTarget(path, arm.uri.stringValue!));
        }
      }
    }
  }
  return graph;
}

/// Every file that reaches one of [targets] without an edge in [except], with
/// its route.
Map<String, String> _routes(
  _Graph graph,
  Iterable<String> targets, {
  Set<(String, String)> except = const {},
}) {
  final from = <String, List<String>>{};
  for (final MapEntry(key: file, value: targets) in graph.entries) {
    for (final to in targets) {
      if (!except.contains((file, to))) (from[to] ??= []).add(file);
    }
  }
  final route = {for (final target in targets) target: target};
  final queue = Queue.of(targets);
  while (queue.isNotEmpty) {
    final at = queue.removeFirst();
    for (final file in from[at] ?? const <String>[]) {
      if (route.containsKey(file)) continue;
      route[file] = '$file > ${route[at]}';
      queue.add(file);
    }
  }
  return route;
}

/// The routes to [targets] from outside the app side.
Map<String, String> _reaching(_Graph graph, Iterable<String> targets) =>
    _routes(graph, targets, except: _restoreWake)
      ..removeWhere((file, _) => _appSide.contains(file.split('/')[1]));

/// The routes from a sync file to app state.
Map<String, String> _toState(_Graph graph) => _routes(
  graph,
  {
    for (final targets in graph.values)
      for (final to in targets)
        if (to.startsWith('lib/state/')) to,
  },
)..removeWhere((file, _) => !file.startsWith('lib/sync/'));

void main() {
  late final _Graph tree;
  setUpAll(() {
    tree = _edges({
      for (final file in Directory('lib').listSync(recursive: true))
        if (file is File && file.path.endsWith('.dart'))
          normalizeSource(file.path): file.readAsStringSync(),
    });
  });

  _Graph planted(Map<String, String> files) => {
    ...tree,
    for (final MapEntry(key: path, value: targets) in _edges(files).entries)
      path: {...?tree[path], ...targets},
  };

  group('leaf_backedges_do_not_hide_behind_exports', () {
    test('nothing in the app uses the old reset gate path', () {
      expect([
        for (final MapEntry(key: file, value: targets) in tree.entries)
          if (targets.contains(_resetGate)) file,
      ], isEmpty);
    });

    for (final target in [_resetGate, _pairedDevice, _fileLog]) {
      test('no route below sync reaches $target', () {
        expect(tree, contains(target));
        expect(_reaching(tree, [target]), isEmpty);
      });
    }

    test('nothing in the app uses the old policy path', () {
      expect([
        for (final MapEntry(key: file, value: targets) in tree.entries)
          if (targets.contains(_syncPolicy)) file,
      ], isEmpty);
    });

    test('a wrapper is caught in every spelling', () {
      for (final directive in [
        "import '../sync/file_log.dart';",
        "export '../sync/file_log.dart';",
        "export 'package:openstrap_edge/sync/file_log.dart' show FileLog;",
        "import 'none.dart' if (dart.library.io) '../sync/file_log.dart' as l;",
        "part '../sync/file_log.dart';",
      ]) {
        final found = _reaching(
          planted({
            'lib/data/log_port.dart': directive,
            'lib/data/recent_slice.dart': "import 'log_port.dart';",
          }),
          [_fileLog],
        );
        expect(
          found['lib/data/recent_slice.dart'],
          'lib/data/recent_slice.dart > lib/data/log_port.dart > $_fileLog',
          reason: directive,
        );
      }
    });

    test('the coach detour from compute is caught', () {
      final found = _reaching(
        planted({
          'lib/coach/coach_chatgpt.dart': "import '../sync/reset_gate.dart';",
        }),
        [_resetGate],
      );
      expect(
        found['lib/compute/derivation_engine.dart'],
        endsWith('> lib/coach/coach_chatgpt.dart > $_resetGate'),
      );
    });

    test('only the iOS restore file may start a headless sync from ble', () {
      final found = _reaching(
        planted({
          'lib/ble/hrs_link.dart': "import '../sync/background_sync.dart';",
        }),
        [_pairedDevice],
      );
      expect(found, contains('lib/ble/hrs_link.dart'));
      expect(found, isNot(contains('lib/ble/ios_ble_restore.dart')));
    });
  });

  group('only_two_ios_restore_edges_remain', () {
    Set<(String, String)> fromBle(_Graph graph) => {
      for (final MapEntry(key: file, value: targets) in graph.entries)
        if (file.startsWith('lib/ble/'))
          for (final to in targets)
            if (to.startsWith('lib/sync/')) (file, to),
    };
    Iterable<String> sync(_Graph graph) =>
        graph.keys.where((file) => file.startsWith('lib/sync/'));

    test('Bluetooth names sync only in the iOS restore file', () {
      expect(fromBle(tree), _restoreWake);
    });

    test('nothing below sync reaches any sync file another way', () {
      expect(_reaching(tree, sync(tree)), isEmpty);
    });

    test('a new edge is caught in every spelling', () {
      for (final directive in [
        "import '../sync/headless_gate.dart';",
        "import '../sync/headless_gate.dart' as gate show HeadlessSyncGate;",
        "export 'package:openstrap_edge/sync/headless_gate.dart';",
        "import 'dart:io' if (dart.library.js) '../sync/headless_gate.dart';",
        "part '../sync/headless_gate.dart';",
      ]) {
        final graph = planted({'lib/ble/hrs_link.dart': directive});
        expect(
          fromBle(graph).difference(_restoreWake),
          {('lib/ble/hrs_link.dart', 'lib/sync/headless_gate.dart')},
          reason: directive,
        );
        expect(_reaching(graph, sync(graph)), contains('lib/ble/hrs_link.dart'));
      }
    });

    test('swapping a restore edge for another one is caught', () {
      final graph = {
        ...tree,
        'lib/ble/ios_ble_restore.dart': {
          for (final to in tree['lib/ble/ios_ble_restore.dart']!)
            to == 'lib/sync/headless_gate.dart'
                ? 'lib/sync/ios_bg_task.dart'
                : to,
        },
      };
      expect(fromBle(graph), hasLength(_restoreWake.length));
      expect(fromBle(graph), isNot(_restoreWake));
      expect(
        _reaching(graph, sync(graph)),
        contains('lib/ble/ios_ble_restore.dart'),
      );
    });

    test('a route from storage, compute or notifications is caught', () {
      for (final file in [
        'lib/data/db.dart',
        'lib/compute/derivation_engine.dart',
        'lib/notify/notification_center.dart',
      ]) {
        final graph = planted({
          'lib/platform/bridge.dart': "export '../sync/sync_progress.dart';",
          file: "import 'package:openstrap_edge/platform/bridge.dart' as b;",
        });
        expect(_reaching(graph, sync(graph)), contains(file));
      }
    });
  });

  group('sync_has_no_state_path', () {
    const wakes = ['lib/sync/ios_bg_task.dart', 'lib/sync/ios_shortcut_sync.dart'];

    test('no sync file reaches app state by any route', () {
      expect(tree.keys.where((file) => file.startsWith('lib/state/')), isNotEmpty);
      expect(_toState(tree), isEmpty);
    });

    test('a direct edge is caught in every spelling', () {
      for (final directive in [
        "import '../state/units_controller.dart';",
        "export 'package:openstrap_edge/state/units_controller.dart';",
        "import 'dart:io' if (dart.library.js) '../state/units_controller.dart';",
        "part '../state/units_controller.dart';",
      ]) {
        for (final wake in wakes) {
          expect(
            _toState(planted({wake: directive}))[wake],
            '$wake > lib/state/units_controller.dart',
            reason: directive,
          );
        }
      }
    });

    test('the widget service brings app state back', () {
      for (final wake in wakes) {
        final route = _toState(
          planted({wake: "import '../widget/widget_service.dart';"}),
        )[wake];
        expect(route, startsWith('$wake > lib/widget/widget_service.dart > '));
        expect(route, contains(' > lib/state/'));
      }
    });

    test('a part is on its library\'s side, however it names it', () {
      const part = 'lib/sync/unit_helper.dart';
      const units = 'lib/state/units_controller.dart';
      const widget = 'lib/widget/widget_service.dart';
      for (final (owner, ownerSource, partSource) in const [
        (
          units,
          "part '../sync/unit_helper.dart';",
          "part of '../state/units_controller.dart';",
        ),
        (
          units,
          "library openstrap.units; part '../sync/unit_helper.dart';",
          'part of openstrap.units;',
        ),
        // The part alone, before its library lists it.
        (
          units,
          '',
          "part of 'package:openstrap_edge/state/units_controller.dart';",
        ),
        (
          widget,
          "library openstrap.widget; part '../sync/unit_helper.dart';",
          'part of openstrap.widget;',
        ),
      ]) {
        final found = _toState(planted({owner: ownerSource, part: partSource}));
        expect(found.keys, [part], reason: partSource);
        expect(
          found[part],
          owner == units
              ? '$part > $units'
              : allOf(startsWith('$part > $widget > '), contains(' > lib/state/')),
        );
      }
    });

    test('a detour through a file sync already uses is caught', () {
      final found = _toState(
        planted({'lib/data/db.dart': "import '../widget/widget_service.dart';"}),
      );
      expect(found.keys, containsAll(wakes));
      expect(found, contains('lib/sync/background_sync.dart'));
    });
  });
}
