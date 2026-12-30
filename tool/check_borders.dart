/// Import border CLI shared with the normal guard test.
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
/// DIR is the lib/ of package openstrap_edge. Exit: 0 clean, 1 violations, 2 IO/usage.
/// Unresolvable local directives (including unsupported sources outside DIR) are
/// violations, not ignored endpoints. All conditional alternatives are checked.
/// stdout is {"violations":[{"rule":"id","from":"lib/a.dart","to":"target",
/// "via":["lib/a.dart","target"]}]}; external targets retain normalized URIs.
library;

import 'dart:convert';
import 'dart:io';
import 'borders/check.dart';
import 'borders/progress.dart';

Future<void> main(List<String> args) async {
  exitCode = 2;
  final progress = BorderProgress();
  try {
    final options = <String, String>{};
    var json = false;
    for (var i = 0; i < args.length; i++) {
      final arg = args[i];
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
    final report = await checkDirectory(
      options['--lib']!,
      options['--baseline']!,
      pinnedFile: options['--pinned'],
      progress: progress,
    );
    stdout.writeln(jsonEncode(report.toJson()));
    exitCode = report.violations.isEmpty ? 0 : 1;
  } on Object catch (error) {
    stderr.writeln(error);
    stdout.writeln('{"violations":[]}');
    exitCode = 2;
  } finally {
    progress.finish();
  }
}
