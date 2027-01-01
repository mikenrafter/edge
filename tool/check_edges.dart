/// The import and sync gate checks the directive graph. It refuses macros,
/// augmentations and tree-sitter recovery (ERROR or MISSING), except for a
/// known null-aware map key that Dart accepts. Run flutter analyze for Dart
/// syntax and tool/check_borders.dart --cross-check for resolved owner use.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'borders/check.dart';
import 'borders/engine.dart';
import 'borders/fast_edges.dart';
import 'borders/progress.dart';
import 'borders/sync_reach.dart';
import 'borders/timing.dart';

const _usage =
    '''
dart run tool/check_edges.dart [--json | --edges | --sync | --seed]

Run at the project root after flutter pub get. $installHint
Check directive borders and sync routes. --json returns the verdict as JSON.
--edges prints directives as JSON lines. --sync checks only sync routes.
Seed the full local run once per machine with --seed. The limit is 1.5 times
the mean of three fresh runs after warm-up. CI and busy runs skip timing.
Exit 0 clean, 1 violations, 2 incomplete, 3 seed required, 4 timing regression.
At merge and top gates also run dart run tool/check_borders.dart --cross-check.
''';

Inventory _pinned() {
  final pin = Directory.systemTemp.createTempSync('edge-pin-');
  try {
    for (final entry in pinnedSources().entries) {
      final file = File('${pin.path}/${entry.key}');
      file.parent.createSync(recursive: true);
      file.writeAsStringSync(entry.value);
    }
    final original = scanEdges(root: pin.path, pinned: true);
    final edges = original.values.expand((f) => f.edges);
    return Inventory(
      {for (final e in edges) e.pair},
      base: importAnchor,
      directives: {for (final e in edges) e.key},
    );
  } finally {
    pin.deleteSync(recursive: true);
  }
}

CheckReport checkDirectives(
  Map<String, SourceFile> files,
  Inventory baseline,
  Inventory pinned, {
  Iterable<Inventory> history = const [],
}) => checkResolved(
  files,
  // Only the resolved cross-check can verify type-use credits.
  Inventory(
    baseline.pairs.difference(baseline.typePairs),
    base: baseline.base,
    retired: baseline.retired,
  ),
  pinned,
  history: history,
);

/// Resolve the live and immutable graphs concurrently. Never cache a verdict
/// or share a partial graph with another Flutter test process.
Future<({Map<String, SourceFile> files, CheckReport report})>
checkEdges() async {
  final baseline = Inventory.parse(
    jsonDecode(File(importInventoryPath).readAsStringSync()),
  );
  late final Inventory pinned;
  late final Map<String, SourceFile> files;
  await Future.wait<void>([
    Isolate.run(_pinned).then((result) {
      pinned = result;
    }),
    Future.sync(() {
      files = scanEdges();
    }),
  ]);
  final report = checkDirectives(
    files,
    baseline,
    pinned,
    history: historicalInventories(),
  );
  report.violations.addAll(syncViolations(syncGraph(files)));
  return (files: files, report: report);
}

void _counts(Map<String, SourceFile> files) {
  final count = files.values.expand((f) => f.edges).length;
  stderr.writeln('${files.length} files, $count directive edges');
}

Future<void> main(List<String> args) async {
  if (args.length > 1 ||
      args.isNotEmpty &&
          !{
            '--edges',
            '--sync',
            '--json',
            '--seed',
            '--help',
          }.contains(args.single)) {
    stderr.write(_usage);
    exitCode = 2;
    return;
  }
  if (args.contains('--help')) {
    stdout.write(_usage);
    return;
  }
  try {
    if (args.contains('--edges') || args.contains('--sync')) {
      final files = scanEdges();
      _counts(files);
      if (args.contains('--edges')) {
        for (final e in files.values.expand((f) => f.edges)) {
          stdout.writeln(edgeKey(e));
        }
      } else {
        final errors = syncViolations(syncGraph(files));
        for (final e in errors) {
          stdout.writeln(e.text);
        }
        if (errors.isNotEmpty) exitCode = 1;
      }
      return;
    }
    exitCode = await runTimedCheck(
      edges: true,
      seed: args.contains('--seed'),
      environment: Platform.environment,
      machine: localMachine,
      log: stderr.writeln,
      write: stdout.writeln,
      run: () async {
        final progress = BorderProgress();
        try {
          final (:files, :report) = await checkEdges();
          _counts(files);
          return (
            wall: progress.elapsed,
            status: report.violations.isEmpty ? 0 : 1,
            output: args.isEmpty
                ? [
                    ...report.violations.map((v) => '[${v.rule}] ${v.text}'),
                    '${report.violations.length} violations',
                  ].join('\n')
                : jsonEncode(report.toJson()),
          );
        } finally {
          progress.finish();
        }
      },
    );
  } on Object catch (e) {
    stderr.writeln('Edge scan failed: $e');
    exitCode = 2;
  }
}
