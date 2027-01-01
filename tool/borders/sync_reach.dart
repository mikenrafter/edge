// A part shares the scope of the library naming it, even when it has no
// URI of its own. Keep the graph structural, including hidden exports.
import 'dart:collection';

import 'engine.dart';

const resetGate = 'lib/sync/reset_gate.dart';
const pairedDevice = 'lib/sync/paired_device.dart';
const fileLog = 'lib/sync/file_log.dart';
const syncPolicy = 'lib/sync/sync_policy.dart';

/// The iOS restore wake starts a whole headless sync. Its two edges are
/// removed with the native wake work, not here.
const restoreWake = {
  ('lib/ble/ios_ble_restore.dart', 'lib/sync/background_sync.dart'),
  ('lib/ble/ios_ble_restore.dart', 'lib/sync/headless_gate.dart'),
};

/// Folders and root files on the app side of sync, which may use its facades.
const _appSide = {
  'ai', 'app.dart', 'app_owners.dart', 'main.dart', 'state', 'support', //
  'sync', 'theme', 'ui2', 'widget',
};

typedef SyncGraph = Map<String, Set<String>>;

SyncGraph syncGraph(Map<String, SourceFile> files) {
  final graph = {for (final path in files.keys) path: <String>{}};
  for (final file in files.values) {
    for (final edge in file.edges) {
      graph[file.path]!.add(edge.to);
      if (edge.kind == 'part') (graph[edge.to] ??= {}).add(file.path);
    }
  }
  return graph;
}

/// Every file that reaches one of [targets] without an edge in [except], with
/// its route.
Map<String, String> routes(
  SyncGraph graph,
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
Map<String, String> reaching(SyncGraph graph, Iterable<String> targets) =>
    routes(graph, targets, except: restoreWake)
      ..removeWhere((file, _) => _appSide.contains(file.split('/')[1]));

/// The routes from a sync file to app state.
Map<String, String> syncToState(SyncGraph graph) => routes(graph, {
  for (final targets in graph.values)
    for (final to in targets)
      if (to.startsWith('lib/state/')) to,
})..removeWhere((file, _) => !file.startsWith('lib/sync/'));

List<BorderViolation> syncViolations(SyncGraph graph) {
  final errors = <BorderViolation>[];
  void report(List<String> path, String reason) {
    errors.add(BorderViolation('sync', path.first, path.last, path, reason));
  }

  for (final file in [resetGate, pairedDevice, fileLog]) {
    if (!graph.containsKey(file)) report([file], 'missing sync facade');
  }
  if (!graph.keys.any((file) => file.startsWith('lib/state/'))) {
    report(['lib/state/'], 'missing state sources');
  }
  final sync = graph.keys.where((name) => name.startsWith('lib/sync/'));
  for (final path in reaching(graph, sync).values) {
    report(path.split(' > '), 'unexpected route into sync');
  }
  for (final path in syncToState(graph).values) {
    report(path.split(' > '), 'sync reaches state');
  }
  for (final (file, target) in restoreWake) {
    if (graph[file]?.contains(target) != true) {
      report([file, target], 'missing iOS restore edge');
    }
  }
  for (final MapEntry(key: file, value: targets) in graph.entries) {
    for (final to in targets) {
      if (to == resetGate || to == syncPolicy) {
        report([file, to], 'retired sync import');
      }
    }
  }
  return errors;
}
