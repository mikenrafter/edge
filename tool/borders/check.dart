import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' show min;
import 'engine.dart';
import 'progress.dart';
import 'resolved.dart';

const importAnchor = 'a685276fab4f76264a7cd9ba5d6c4f646525baf3';
const importInventoryPath = 'test/guards/import_baseline.json';

class Inventory {
  Inventory(
    this.pairs, {
    this.base,
    this.retired = const {},
    this.directives,
    this.typePairs = const {},
    this.tracksTypes = false,
  });
  final Set<String> pairs, retired;
  final Set<String> typePairs;
  final bool tracksTypes;
  final String? base;
  final Set<String>? directives;
  factory Inventory.parse(Object? value) {
    if (value is List && value.isEmpty) return Inventory({});
    if (value is! Map || value['edges'] is! Map) {
      throw const FormatException(
        'inventory must be [] or an object with edges',
      );
    }
    final edges = value['edges'] as Map;
    final pairs = <String>{};
    for (final entry in edges.entries) {
      if (entry.key is! String || entry.value is! List) {
        throw const FormatException('invalid edge list');
      }
      final from = normalizeSource(entry.key as String);
      if (!from.startsWith('lib/')) {
        throw const FormatException('edge source must start with lib/');
      }
      for (final target in entry.value as List) {
        if (target is! String) {
          throw const FormatException('edge target must be a string');
        }
        final to = target.startsWith('lib/')
            ? normalizeSource(target)
            : resolveTarget(from, target);
        pairs.add('$from -> $to');
      }
    }
    Set<String> records(Object? records, {bool kind = false}) {
      if (records == null) return {};
      if (records is! List) {
        throw const FormatException('records must be a list');
      }
      return {
        for (final record in records)
          if (record is Map &&
              record['from'] is String &&
              record['to'] is String)
            '${kind ? '${record['kind'] ?? 'import'}:' : ''}${normalizeSource(record['from'] as String)} -> '
                '${(record['to'] as String).startsWith('lib/') ? normalizeSource(record['to'] as String) : resolveTarget(record['from'] as String, record['to'] as String)}'
          else
            throw const FormatException('invalid edge record'),
      };
    }

    final uses = records(value['uses']);
    return Inventory(
      {...pairs, ...uses},
      typePairs: uses,
      tracksTypes: value.containsKey('uses'),
      base: value['base'] as String?,
      retired: records(value['retired']),
      directives: value.containsKey('directives')
          ? records(value['directives'], kind: true)
          : null,
    );
  }
}

class CheckReport {
  CheckReport(this.violations);
  final List<BorderViolation> violations;
  Map<String, Object> toJson() => {
    'violations': violations.map((v) => v.toJson()).toList(),
  };
}

String gitText(
  List<String> args, {
  String? cwd,
  bool allowMissingPath = false,
}) {
  final result = Process.runSync('git', args, workingDirectory: cwd);
  if (result.exitCode != 0) {
    if (allowMissingPath) return '';
    throw FileSystemException(
      'Required Git history unavailable: ${result.stderr}',
    );
  }
  return result.stdout as String;
}

typedef _Blob = ({String id, int size});

Map<String, _Blob> _tree(String revision, String path, String? cwd) {
  final listing = gitText([
    'ls-tree',
    '-lz',
    if (path == 'lib') '-r',
    revision,
    '--',
    path,
  ], cwd: cwd);
  final blobs = <String, _Blob>{};
  for (final entry in listing.split('\x00')) {
    if (entry.isEmpty) continue;
    final tab = entry.indexOf('\t');
    final fields = entry.substring(0, tab).split(RegExp(r' +'));
    if (fields[1] != 'blob') {
      if (path == 'lib') continue;
      throw FileSystemException('Invalid inventory at $revision', path);
    }
    blobs[entry.substring(tab + 1)] = (
      id: fields[2],
      size: int.parse(fields[3]),
    );
  }
  return blobs;
}

/// Git shows raw blobs consecutively. Split bytes by ls-tree sizes before
/// decoding UTF-8. Use only object IDs and keep each argument list bounded.
Map<String, String> _contents(Iterable<_Blob> blobs, String? cwd) {
  final unique = blobs.toSet().toList();
  final contents = <String, String>{};
  for (var i = 0; i < unique.length; i += 256) {
    final batch = unique.skip(i).take(256);
    final result = Process.runSync(
      'git',
      ['show', '--no-textconv', for (final blob in batch) blob.id],
      workingDirectory: cwd,
      stdoutEncoding: null,
    );
    if (result.exitCode != 0) {
      throw FileSystemException(
        'Required Git history unavailable: ${result.stderr}',
      );
    }
    final bytes = result.stdout as List<int>;
    if (bytes.length != batch.fold<int>(0, (n, b) => n + b.size)) {
      throw const FileSystemException('Unexpected Git blob length');
    }
    var offset = 0;
    for (final blob in batch) {
      contents[blob.id] = utf8.decode(
        bytes.sublist(offset, offset + blob.size),
      );
      offset += blob.size;
    }
  }
  return contents;
}

Map<String, String> pinnedSources({String? cwd}) {
  gitText(['rev-parse', '--verify', '$importAnchor^{commit}'], cwd: cwd);
  final sources = _tree(importAnchor, 'lib', cwd)
    ..removeWhere((path, _) => !path.endsWith('.dart'));
  final contents = _contents(sources.values, cwd);
  return sources.map((path, blob) => MapEntry(path, contents[blob.id]!));
}

List<Inventory> historicalInventories({String? cwd}) {
  if (gitText(['rev-parse', '--is-shallow-repository'], cwd: cwd).trim() !=
      'false') {
    throw const FileSystemException(
      'border credits require complete Git history; repository is shallow',
    );
  }
  // --full-history retains removals on both sides of a merge, even when the
  // final tree happens to equal one parent. Preserve the original report order.
  final revisions = gitText([
    'rev-list',
    '--full-history',
    'HEAD',
    '--',
    importInventoryPath,
  ], cwd: cwd).split('\n').where((s) => s.isNotEmpty).toSet();
  final base =
      Platform.environment['BORDER_BASE'] ?? Platform.environment['BASE'];
  String? baseId;
  if (base != null && base.isNotEmpty) {
    baseId = gitText([
      'rev-parse',
      '--verify',
      '$base^{commit}',
    ], cwd: cwd).trim();
    revisions.add(base);
  }
  final graph = gitText([
    'rev-list',
    '--parents',
    '--topo-order',
    '--reverse',
    'HEAD',
    ?baseId,
  ], cwd: cwd);
  final snapshots = <String, _Blob>{};
  for (final revision in revisions) {
    final id = revision == base ? baseId! : revision;
    final blob = _tree(id, importInventoryPath, cwd)[importInventoryPath];
    // Older commits can predate the inventory.
    if (blob != null) snapshots[id] = blob;
  }
  final contents = _contents(snapshots.values, cwd);
  final inventories = contents.map(
    (id, text) => MapEntry(id, Inventory.parse(jsonDecode(text))),
  );

  // Propagate all previously seen type credits parent-first, including
  // through untyped snapshots and both parents of a merge. A sibling cannot
  // retire a credit it has never inherited.
  final seen = <String, Set<String>>{};
  final history = <String, Inventory>{};
  for (final line in const LineSplitter().convert(graph)) {
    final parts = line.split(' ');
    final id = parts.first;
    final inherited = <String>{
      for (final parent in parts.skip(1)) ...seen[parent]!,
    };
    seen[id] = inherited;
    final blob = snapshots[id];
    if (blob == null) continue;
    final current = inventories[blob.id]!;
    history[id] = Inventory(
      current.pairs,
      base: current.base,
      typePairs: current.typePairs,
      tracksTypes: current.tracksTypes,
      directives: current.directives,
      retired: {...current.retired, ...inherited.difference(current.typePairs)},
    );
    inherited.addAll(current.typePairs);
  }
  return [
    for (final revision in revisions)
      ?history[revision == base ? baseId : revision],
  ];
}

List<BorderViolation> compareInventory(
  Inventory baseline,
  Inventory pinned, {
  Iterable<Inventory> history = const [],
}) {
  final errors = <BorderViolation>[];
  void fail(String pair, String why) {
    final parts = pair.split(' -> ');
    errors.add(
      BorderViolation('baseline-addition', parts.first, parts.last, parts, why),
    );
  }

  if (pinned.base != null && baseline.base != pinned.base) {
    fail('lib/.baseline -> lib/.baseline', 'changed pinned import anchor');
  }
  for (final pair in baseline.pairs.difference(pinned.pairs)) {
    fail(pair, 'edge absent from pinned Git tree');
  }
  final retired = {...pinned.retired, ...baseline.retired};
  for (final previous in history) {
    if (previous.base != baseline.base) {
      fail('lib/.baseline -> lib/.baseline', 'changed previous import anchor');
    }
    retired.addAll(
      pinned.pairs.difference(pinned.typePairs).difference(previous.pairs),
    );
    if (previous.tracksTypes) {
      retired.addAll(pinned.typePairs.difference(previous.typePairs));
    }
    retired.addAll(previous.retired);
  }
  for (final pair in baseline.pairs.intersection(retired)) {
    fail(pair, 'baseline addition or reintroduced edge');
  }
  return errors;
}

// Isolate closures can capture the surrounding scope. Keep the worker outside
// checkDirectory so no live analyzer objects can reach the pin or vice versa.
Future<(List<Inventory>, BorderPin, List<String>)> _original(
  String? root,
  Inventory baseline,
  bool verbose,
  ResolutionCache? seed,
) => Isolate.run(() async {
  final progress = verbose ? BorderProgress() : null;
  progress?.start('history');
  final history = historicalInventories(cwd: root);
  progress?.complete('inventories=${history.length}');
  progress?.start('pin');
  final original = await resolvedPin(
    gitRoot: root,
    requiredPairs: baseline.pairs,
    resolveTypes: baseline.typePairs.isNotEmpty,
    cache: seed ?? ResolutionCache.forCheck('pin'),
    progress: progress,
  );
  progress?.complete('pairs=${original.pairs.length}');
  return (history, original, progress?.timings ?? const <String>[]);
});

Future<CheckReport> checkDirectory(
  String lib,
  String baselineFile, {
  String? pinnedFile,
  String? gitRoot,
  BorderProgress? progress,
}) async {
  final directory = Directory(lib);
  if (!directory.existsSync()) {
    throw FileSystemException('lib directory does not exist', lib);
  }
  final baseline = Inventory.parse(
    jsonDecode(File(baselineFile).readAsStringSync()),
  );
  late final Map<String, SourceFile> files;
  late final List<Inventory> history;
  late final BorderPin original;

  final cache = ResolutionCache.forCheck('live');
  final linked = Completer<void>();
  void ready() {
    if (!linked.isCompleted) linked.complete();
  }

  Future<void> live() async {
    progress?.start('live');
    files = await resolveDirectory(
      lib,
      cache: cache,
      progress: progress?.unit,
      onFirstBody: ready,
      shards: min(4, Platform.numberOfProcessors),
      report: progress?.report,
    ).whenComplete(ready);
    progress?.complete('files=${files.length}');
  }

  Future<void> pin() async {
    // Two empty stores duplicate the expensive SDK/package linking. Fork
    // after the first relevant library is linked so body work can overlap.
    // A persistent store already shares summaries between workers.
    if (cache.seed != null) await linked.future;
    final (snapshots, anchor, timings) = await _original(
      gitRoot,
      baseline,
      progress != null,
      cache.seed,
    );
    history = snapshots;
    original = anchor;
    progress?.include(timings);
  }

  // Wait for both tasks even on failure so the pin's finally block can run.
  final needsGit =
      pinnedFile == null &&
      (baseline.pairs.isNotEmpty || baseline.base != null);
  await Future.wait([if (needsGit) pin(), live()]);

  CheckReport evaluate(
    Inventory pinned, {
    Set<String>? directives,
    Iterable<Inventory> history = const [],
  }) {
    progress?.start('engine');
    final report = checkResolved(
      files,
      baseline,
      pinned,
      directives: directives,
      history: history,
    );
    progress?.complete('violations=${report.violations.length}');
    return report;
  }

  if (pinnedFile != null) {
    final pinned = Inventory.parse(
      jsonDecode(File(pinnedFile).readAsStringSync()),
    );
    return evaluate(pinned);
  }
  if (!needsGit) return evaluate(Inventory({}));
  final pinned = Inventory(
    original.pairs,
    base: importAnchor,
    typePairs: original.directives
        .where((d) => d.startsWith('use:'))
        .map((d) => d.substring(4))
        .toSet(),
  );
  return evaluate(pinned, directives: original.directives, history: history);
}

CheckReport checkResolved(
  Map<String, SourceFile> files,
  Inventory baseline,
  Inventory pinned, {
  Set<String>? directives,
  Iterable<Inventory> history = const [],
}) {
  final historyList = history.toList();
  final retired = {
    ...pinned.retired,
    ...baseline.retired,
    for (final prior in historyList)
      ...pinned.pairs.difference(pinned.typePairs).difference(prior.pairs),
    for (final prior in historyList)
      if (prior.tracksTypes) ...pinned.typePairs.difference(prior.typePairs),
    for (final prior in historyList) ...prior.retired,
  };
  return CheckReport([
    ...compareInventory(baseline, pinned, history: historyList),
    ...BorderEngine.resolved(
      files,
      baseline: baseline.pairs,
      typeBaseline: baseline.typePairs,
      pin: BorderPin(
        pinned.pairs,
        directives: {
          ...?directives,
          ...?pinned.directives,
          if (directives == null && pinned.directives == null)
            for (final p in pinned.pairs.difference(pinned.typePairs))
              'import:$p',
          for (final p in pinned.typePairs) 'use:$p',
        },
        retired: retired,
      ),
    ).check(),
  ]);
}

/// The pin resolves directives and owner types using the same live-tree engine.
Future<BorderPin> resolvedPin({
  String? gitRoot,
  Set<String>? requiredPairs,
  bool? resolveTypes,
  ResolutionCache? cache,
  BorderProgress? progress,
}) async {
  final tree = Directory.systemTemp.createTempSync('border-pinned-');
  Directory('${tree.path}/lib').createSync();
  try {
    final sources = pinnedSources(cwd: gitRoot);
    progress?.report('sources=${sources.length}');
    final types = resolveTypes ?? requiredPairs == null;
    final froms = types
        ? null
        : requiredPairs?.map((p) => p.split(' -> ').first).toSet();
    for (final entry in sources.entries.where(
      (e) => froms == null || froms.contains(e.key),
    )) {
      final file = File('${tree.path}/${entry.key}');
      file.parent.createSync(recursive: true);
      file.writeAsStringSync(entry.value);
    }
    final files = await resolveDirectory(
      '${tree.path}/lib',
      resolveReferences: types,
      cache: cache,
      progress: progress?.unit,
    );
    final edges = [
      for (final file in files.values)
        ...file.edges.where((e) => e.kind != 'use'),
      if (types)
        for (final file in files.values)
          for (final module in file.typeModules)
            BorderEdge(
              file.libraryPath ?? file.path,
              'lib/$module/$module.dart',
              'use',
            ),
    ];
    return BorderPin(
      edges.map((e) => e.pair).toSet(),
      directives: edges.map((e) => e.key).toSet(),
    );
  } finally {
    tree.deleteSync(recursive: true);
  }
}
