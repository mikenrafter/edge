import 'dart:convert';
import 'dart:io';
import 'engine.dart';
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

Map<String, String> pinnedSources({String? cwd}) {
  gitText(['rev-parse', '--verify', '$importAnchor^{commit}'], cwd: cwd);
  final paths = gitText([
    'ls-tree',
    '-r',
    '--name-only',
    importAnchor,
    'lib',
  ], cwd: cwd).split('\n').where((s) => s.endsWith('.dart'));
  return {
    for (final path in paths)
      path: gitText(['show', '$importAnchor:$path'], cwd: cwd),
  };
}

List<Inventory> historicalInventories({String? cwd}) {
  if (gitText(['rev-parse', '--is-shallow-repository'], cwd: cwd).trim() !=
      'false') {
    throw const FileSystemException(
      'border credits require complete Git history; repository is shallow',
    );
  }
  gitText(['rev-list', '--parents', 'HEAD'], cwd: cwd);
  // --full-history retains removals on both sides of a merge, even when the
  // final tree happens to equal one parent. Verify BASE before testing its path.
  final revisions = gitText([
    'rev-list',
    '--full-history',
    'HEAD',
    '--',
    importInventoryPath,
  ], cwd: cwd).split('\n').where((s) => s.isNotEmpty).toSet();
  final base =
      Platform.environment['BORDER_BASE'] ?? Platform.environment['BASE'];
  if (base != null && base.isNotEmpty) {
    gitText(['rev-parse', '--verify', '$base^{commit}'], cwd: cwd);
    gitText(['rev-list', '--parents', 'HEAD', base], cwd: cwd);
    revisions.add(base);
  }
  final snapshots = <String, Inventory>{};
  for (final revision in revisions) {
    // The commit was verified above. A valid older commit may predate this file.
    gitText(['rev-parse', '--verify', '$revision^{commit}'], cwd: cwd);
    final present = gitText([
      'ls-tree',
      '-r',
      '--name-only',
      revision,
      '--',
      importInventoryPath,
    ], cwd: cwd);
    if (present.trim().isNotEmpty) {
      final content = gitText([
        'show',
        '$revision:$importInventoryPath',
      ], cwd: cwd);
      final inventory = Inventory.parse(jsonDecode(content));
      snapshots[revision] = inventory;
    }
  }
  return [
    for (final current in snapshots.entries)
      Inventory(
        current.value.pairs,
        base: current.value.base,
        typePairs: current.value.typePairs,
        tracksTypes: current.value.tracksTypes,
        directives: current.value.directives,
        retired: {
          ...current.value.retired,
          for (final earlier in snapshots.entries)
            if (earlier.key != current.key &&
                earlier.value.typePairs.isNotEmpty &&
                Process.runSync('git', [
                      'merge-base',
                      '--is-ancestor',
                      earlier.key,
                      current.key,
                    ], workingDirectory: cwd).exitCode ==
                    0)
              ...earlier.value.typePairs.difference(current.value.typePairs),
        },
      ),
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

Future<CheckReport> checkDirectory(
  String lib,
  String baselineFile, {
  String? pinnedFile,
  String? gitRoot,
}) async {
  final directory = Directory(lib);
  if (!directory.existsSync()) {
    throw FileSystemException('lib directory does not exist', lib);
  }
  final files = await resolveDirectory(lib);
  final baseline = Inventory.parse(
    jsonDecode(File(baselineFile).readAsStringSync()),
  );
  if (pinnedFile != null) {
    final pinned = Inventory.parse(
      jsonDecode(File(pinnedFile).readAsStringSync()),
    );
    return checkResolved(files, baseline, pinned);
  }
  // An empty fixture has no legacy credits to verify. Non-empty inventories
  // always require the immutable Git tree and merge-aware history.
  if (baseline.pairs.isEmpty && baseline.base == null) {
    return checkResolved(files, baseline, Inventory({}));
  }
  final history = historicalInventories(cwd: gitRoot);
  final original = await resolvedPin(
    gitRoot: gitRoot,
    requiredPairs: baseline.pairs,
    resolveTypes: baseline.typePairs.isNotEmpty,
  );
  final pinned = Inventory(
    original.pairs,
    base: importAnchor,
    typePairs: original.directives
        .where((d) => d.startsWith('use:'))
        .map((d) => d.substring(4))
        .toSet(),
  );
  return checkResolved(
    files,
    baseline,
    pinned,
    directives: original.directives,
    history: history,
  );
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
}) async {
  final tree = Directory.systemTemp.createTempSync('border-pinned-');
  Directory('${tree.path}/lib').createSync();
  try {
    final sources = pinnedSources(cwd: gitRoot);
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
