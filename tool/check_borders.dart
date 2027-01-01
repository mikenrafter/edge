/// Resolved analyzer cross-check for the ast-grep import gate.
/// Known gaps: R41 (accepted for D0) misses inherited Map.forEach when a
/// spread is nested in collection if/for, including a consuming URI part.
/// Astra's fixture (empty inventory):
/// ```dart
/// days/days.dart: import 'dart:collection'; class Values extends MapBase<int,int> {
///   void forEach(void Function(int,int) f){print('owner forEach');f(1,42);}
///   dynamic noSuchMethod(Invocation i)=>super.noSuchMethod(i); }
/// main.dart: import 'days/days.dart'; class Sub extends Values {
///   int get extra=>0; } final values=Sub();
/// other.dart: import 'main.dart'; void main(List<String> args)=>
///   print(<int,int>{if(args.isEmpty) ...values});
/// The collection-for variant is print({for(var i=0;i<1;i++) ...values}).
/// ```
/// Direct map spreads are checked. A later fix must walk through IfElement/
/// ForElement to the first enclosing collection, preserving nested list/set use.
/// Owner use is the union for a whole library (primary and parts):
/// direct owner imports; conditional imports whose filtered export closure
/// reaches an owner; and resolved element/member/type evidence from any unit.
/// Types include inferred receivers, aliases, representations and bounds.
/// Non-conditional unused facades do not count by themselves. Prefixes and
/// declaration names never select which unit owns the dependency.
/// Existing main coupling is shrink-only debt: an active immutable import
/// credit to an owner's public entry covers type uses too. Otherwise record
/// typed credits in "uses":[{"from":"lib/a.dart","to":"lib/gestures/gestures.dart",
/// "kind":"use"}]. The same bucket is supported by --baseline and --pinned.
/// Use targets are canonical owner MODULE entries, not declaration files.
/// Uses are derived at the fixed Git pin with the same type resolver. Removing
/// a type use requires removing its credit; any historical removal is permanent,
/// including a snapshot that deletes the uses bucket. Older pre-use inventories
/// cannot manufacture a retirement before typed credits were first introduced.
/// All conditional imports/exports are forbidden (rule conditional). Main and
/// the immutable pin contain no conditional directives; platform stubs belong
/// in a future plan change with its own rule. Consumers fail too.
/// Rule IDs: conditional, store, permits, band, haptics, journal, days, gestures, alarms,
/// notify, main, state, app_owners, later, baseline-addition, owner-visibility,
/// unsupported-source (file URIs, symlinks, or sources outside canonical lib).
/// main is the module-table row for existing data/BLE/sync/compute and default
/// main folders; state is its app_state row; later is the reserved-module row.
///
/// --baseline accepts [] (no credits), or this JSON object:
/// {"base":"anchor-id","edges":{"lib/a.dart":["lib/b.dart"]},
///  "retired":[{"from":"lib/a.dart","to":"lib/old.dart"}]}
/// edges are active exact legacy directive pairs; uses is the optional typed
/// bucket described above. Every credit must have its live directive or type use.
/// retired is an optional permanent ledger.
/// --pinned accepts the same object, representing immutable original pairs and
/// trusted retirements. It may also contain "directives":[{"from":"lib/a.dart",
/// "to":"lib/b.dart","kind":"import"}]. Kinds: import/export/part/part-of/use.
/// Without directives, pinned pairs grant import credits only, never exports.
/// A previously removed pair is recorded in pinned.retired (or baseline.retired)
/// and cannot be active again, even if it still appears in pinned.edges.
/// Without --pinned, non-empty baselines are compared with the fixed Git tree
/// and EVERY ancestral inventory using --full-history, plus verified BORDER_BASE
/// (or BASE). Missing required revisions are IO errors; commits predating the
/// inventory are valid. A retirement in any such inventory is permanent.
///
/// dart run tool/check_borders.dart --lib DIR --baseline FILE [--pinned FILE] --json
/// DIR is the lib/ of package openstrap_edge. See --help for local timing
/// and exit codes.
/// Unresolvable local directives (including unsupported sources outside DIR) are
/// violations, not ignored endpoints. All conditional alternatives are checked.
/// stdout is {"violations":[{"rule":"id","from":"lib/a.dart","to":"target",
/// "via":["lib/a.dart","target"]}]}; external targets retain normalized URIs.
library;

import 'dart:convert';
import 'dart:io';
import 'package:path/path.dart' as p;
import 'borders/check.dart';
import 'borders/engine.dart';
import 'borders/fast_edges.dart';
import 'borders/progress.dart';
import 'borders/timing.dart';

const _help =
    '''
dart run tool/check_borders.dart --lib DIR --baseline FILE [--pinned FILE] --json
dart run tool/check_borders.dart --cross-check
$seedCommand

At merge and top gates, --cross-check runs the full analyzer verdict and
compares every directive with ast-grep, including repeated edges.

Seed once per hostname and logical core count. After an uncounted warm-up,
three fresh processes check lib with $importInventoryPath.
Linked worktrees share the seed at \$(git rev-parse --git-common-dir)/$seedName.
A warm local check fails above 1.5x its saved mean. If the one-minute
load exceeds the logical CPU count at the start or end, only the verdict
counts. Wait for the machine to be idle before seeding.

Each worktree reuses summaries in .dart_tool/border_analyzer_cache. Set
BORDER_ANALYZER_CACHE to override the directory. To disable persistence, set
BORDER_ANALYZER_MEMORY_ONLY=1. Timing starts after a full check finishes
with the current Flutter and Dart versions and pubspec.lock.
Seed with the settings used for normal checks.

Run with CI=true on remote sandboxes. CI or GITHUB_ACTIONS
skips timing enforcement and uses only an explicit cache. Custom fixtures
also skip timing enforcement.

Exit codes: 0 clean, 1 violations, 2 IO/usage, 3 missing, invalid or
refused timing seed, 4 timing regression.''';

Future<void> main(List<String> args) async {
  exitCode = 2;
  if (args.length == 1 && args.single == '--help') {
    stdout.writeln(_help);
    exitCode = 0;
    return;
  }
  try {
    final compare = args.length == 1 && args.single == '--cross-check';
    if (compare) args = fullCheckArgs;
    final seed = args.contains('--seed');
    if (seed && args.length == 1) {
      args = fullCheckArgs;
    }
    final options = <String, String>{};
    var json = false;
    for (var i = 0; i < args.length; i++) {
      final arg = args[i];
      if (arg == '--seed') continue;
      if (arg == '--json') {
        json = true;
        continue;
      }
      if (!{'--lib', '--baseline', '--pinned'}.contains(arg) ||
          i + 1 >= args.length ||
          options.containsKey(arg)) {
        throw const FormatException(
          'expected --lib DIR --baseline FILE [--pinned FILE] --json',
        );
      }
      options[arg] = args[++i];
    }
    if (!json ||
        !options.containsKey('--lib') ||
        !options.containsKey('--baseline')) {
      throw const FormatException(
        'expected --lib DIR --baseline FILE [--pinned FILE] --json',
      );
    }
    final lib = options['--lib']!;
    final baseline = options['--baseline']!;
    final full =
        p.equals(p.absolute(lib), p.absolute('lib')) &&
        p.equals(p.absolute(baseline), p.absolute(importInventoryPath)) &&
        !options.containsKey('--pinned');
    if (seed && !full) {
      throw const FormatException('only a full project check can seed timing');
    }

    Future<Measurement> run() async {
      final progress = BorderProgress();
      late CheckReport report;
      late Map<String, SourceFile> resolved;
      try {
        report = await checkDirectory(
          lib,
          baseline,
          pinnedFile: options['--pinned'],
          progress: progress,
          onResolved: compare ? (files) => resolved = files : null,
        );
      } finally {
        progress.finish();
      }
      // The analyzer budget excludes the independent syntax scan.
      if (compare) {
        final count = verifyEdges(scanEdges(), resolved);
        stderr.writeln(
          'Matched ${resolved.length} files and $count directive edges.',
        );
      }
      return (
        wall: progress.elapsed,
        status: report.violations.isEmpty ? 0 : 1,
        output: jsonEncode(report.toJson()),
      );
    }

    if (!full) {
      final result = await run();
      stdout.writeln(result.output);
      exitCode = result.status;
      return;
    }
    exitCode = await runTimedCheck(
      seed: seed,
      environment: Platform.environment,
      machine: localMachine,
      log: stderr.writeln,
      write: stdout.writeln,
      run: run,
    );
  } on Object catch (error) {
    stderr.writeln(error);
    stdout.writeln('{"violations":[]}');
    exitCode = 2;
  }
}
