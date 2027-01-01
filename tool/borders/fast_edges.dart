import 'dart:convert';
import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/token.dart';
import 'package:path/path.dart' as p;

import 'engine.dart';

const astGrepVersion = '0.42.1';

const installHint =
    'Install ast-grep $astGrepVersion from '
    'https://github.com/ast-grep/ast-grep/releases/tag/$astGrepVersion '
    'and put ast-grep on PATH or set AST_GREP to the executable.';

String astGrepExecutable() {
  final override = Platform.environment['AST_GREP'];
  if (override != null && override.isNotEmpty) {
    return File(override).absolute.path;
  }
  final binary = Platform.isWindows ? 'ast-grep.exe' : 'ast-grep';
  for (final dir in (Platform.environment['PATH'] ?? '').split(
    Platform.isWindows ? ';' : ':',
  )) {
    final file = File(p.join(dir, binary));
    if (file.existsSync()) return file.absolute.path;
  }
  throw const FormatException(installHint);
}

void checkVersion(String text) {
  if (text.trim() != 'ast-grep $astGrepVersion') {
    throw FormatException(
      "Expected ast-grep $astGrepVersion, got '${text.trim()}'. $installHint",
    );
  }
}

// Match whole directives so Dart can decode URI escapes and combinators
// without parsing every declaration in the file.
const _rules = r'''
id: directive
language: Dart
rule:
  any:
    - kind: library_import
    - kind: library_export
    - kind: part_directive
    - kind: part_of_directive
    - kind: library_name
---
# Missing tokens have no text and keep their expected token kind.
# Looking below the root also finds unnamed punctuation such as } or ;.
id: missing-token
language: Dart
rule:
  kind: source_file
  has:
    regex: '^$'
    stopBy: end
---
id: parse-error
language: Dart
rule:
  kind: ERROR
  not:
    inside: {kind: null_aware_element}
---
id: null-aware
language: Dart
rule:
  kind: ERROR
  inside: {kind: null_aware_element}
''';

// Tree-sitter accepts "augment class" with an anonymous keyword and can
// swallow a following import. A named-node query misses that keyword. Only
// tokenize candidate files, ignoring comments, quoted text and longer words.
final _unsupported = RegExp(r'\b(?:macro|augment)\b');

void _refuseUnsupported(String path, String text) {
  if (!_unsupported.hasMatch(text)) return;
  final parsed = parseString(content: text, throwIfDiagnostics: false);
  if (parsed.errors.isNotEmpty) {
    throw FormatException(
      '$path: cannot check for macros or augmentations: ${parsed.errors.first}',
    );
  }
  for (var t = parsed.unit.beginToken; !t.isEof; t = t.next!) {
    if (t.lexeme == 'macro' || t.lexeme == 'augment') {
      throw FormatException(
        '$path: unsupported macro/augmentation syntax (${t.lexeme})',
      );
    }
  }
}

// Dart ends script tags and comments at a lone CR. ast-grep 0.42.1 can
// suppress even a whole file if a comment contains its control marker.
// Blank only comments, preserving import strings and source positions.
String _snapshot(String path, String source) {
  final text = source.replaceAll(RegExp(r'\r(?!\n)'), '\n');
  // A raw NUL can make ast-grep treat a string as a suppression comment
  // and hide both the import and its own parse error.
  final nul = text.indexOf('\x00');
  if (nul >= 0) {
    final line = '\n'.allMatches(text.substring(0, nul)).length + 1;
    throw FormatException('$path:$line: raw NUL');
  }
  const marker = 'ast-grep-ignore';
  if (!text.contains(marker)) return text;
  final parsed = parseString(content: text, throwIfDiagnostics: false);
  final copy = StringBuffer();
  var start = 0;
  for (var token = parsed.unit.beginToken; ; token = token.next!) {
    for (
      Token? comment = token.precedingComments;
      comment != null;
      comment = comment.next
    ) {
      if (!comment.lexeme.contains(marker)) continue;
      copy
        ..write(text.substring(start, comment.offset))
        ..write(comment.lexeme.replaceAll(marker, ' ' * marker.length));
      start = comment.end;
    }
    if (token.isEof) break;
  }
  return (copy..write(text.substring(start))).toString();
}

typedef _Hit = ({int offset, String text});

Map<String, List<_Hit>> _scan(String root, String executable, String label) {
  final lib = Directory(p.join(root, 'lib'));
  if (FileSystemEntity.isLinkSync(lib.path)) {
    throw FormatException('Symlink: ${lib.path}');
  }
  final paths = <String>[];
  for (final entity in lib.listSync(recursive: true, followLinks: false)) {
    if (entity is Link) throw FormatException('Symlink: ${entity.path}');
    if (entity is File && entity.path.endsWith('.dart')) {
      paths.add(normalizeSource(p.relative(entity.path, from: root)));
    }
  }
  if (paths.isEmpty) throw const FormatException('No Dart files under lib/');
  paths.sort();
  final files = {for (final path in paths) path: <_Hit>[]};
  // Scan private copies for both the working tree and Git pin. Numeric
  // names keep repository ignore files and path quoting out of the scan.
  final temp = Directory.systemTemp.createTempSync('border-edges-');
  final units = <String, String>{};
  late final ProcessResult result;
  try {
    for (final path in paths) {
      final text = File(p.join(root, path)).readAsStringSync();
      // 0.42.1 skips empty files. Keep their graph nodes above.
      if (text.isEmpty) continue;
      final snapshot = _snapshot('$label$path', text);
      _refuseUnsupported(path, text);
      final name = '${units.length}.dart';
      units[name] = path;
      File(p.join(temp.path, name)).writeAsStringSync(snapshot);
    }
    if (units.isEmpty) return files;
    result = Process.runSync(
      executable,
      [
        'scan',
        '-j',
        '3',
        '--inline-rules',
        _rules,
        '--json=stream',
        '--inspect=summary',
        ...units.keys,
      ],
      workingDirectory: temp.path,
      stdoutEncoding: utf8,
      stderrEncoding: utf8,
    );
  } finally {
    temp.deleteSync(recursive: true);
  }
  if (result.exitCode != 0 ||
      !result.stderr.toString().contains(
        'scannedFileCount=${units.length},skippedFileCount=0',
      ) ||
      !result.stderr.toString().contains(
        'effectiveRuleCount=4,skippedRuleCount=0',
      )) {
    throw FormatException('Incomplete ast-grep scan: ${result.stderr}');
  }
  for (final line in const LineSplitter().convert(result.stdout as String)) {
    final row = jsonDecode(line) as Map;
    final file = units[row['file']];
    if (file == null) {
      throw FormatException('Unexpected ast-grep file: ${row['file']}');
    }
    final text = row['text'] as String;
    final where = '$label$file:${row['range']['start']['line'] + 1}';
    switch (row['ruleId']) {
      case 'directive':
        files[file]!.add((
          offset: row['range']['byteOffset']['start'] as int,
          text: text,
        ));
      case 'missing-token':
        final token = (row['labels'] as List).firstWhere(
          (label) => label['style'] == 'secondary',
        );
        final start = token['range']['start'];
        throw FormatException(
          '$label$file:${start['line'] + 1}:${start['column'] + 1}: '
          'tree-sitter recovery (MISSING token)',
        );
      case 'null-aware':
        // 0.42.1 parses the key of a null-aware map entry as ERROR.
        // Only tolerate this shape when the Dart parser accepts the file.
        if (!text.endsWith(':') ||
            parseString(
              content: File(p.join(root, file)).readAsStringSync(),
              throwIfDiagnostics: false,
            ).errors.isNotEmpty) {
          throw FormatException(
            '$where: tree-sitter recovery (ERROR) near $text',
          );
        }
        stderr.writeln(
          '$where: ast-grep $astGrepVersion misparsed a null-aware map key: $text',
        );
      default:
        throw FormatException(
          '$where: tree-sitter recovery (ERROR) near $text',
        );
    }
  }
  return files;
}

Map<String, SourceFile> scanEdges({
  String root = '.',
  String? executable,
  bool pinned = false,
  bool fixture = false,
}) {
  executable ??= astGrepExecutable();
  late final ProcessResult version;
  try {
    version = Process.runSync(executable, ['--version']);
  } on ProcessException catch (error) {
    throw FormatException('$error. $installHint');
  }
  if (version.exitCode != 0) {
    throw FormatException(
      'ast-grep --version failed: ${version.stderr}. $installHint',
    );
  }
  checkVersion(version.stdout as String);
  final files = <String, SourceFile>{};
  final names = <String, String>{};
  final owners = <String, Set<String>>{};
  final named = <String, String>{};
  final only = <BorderEdge, Set<String>>{};
  final matches = _scan(root, executable, pinned ? 'Git pin: ' : '');
  for (final MapEntry(key: path, value: hits) in matches.entries) {
    final edges = <BorderEdge>[];
    final file = files[path] = SourceFile.resolved(path, edges);
    if (hits.isEmpty) continue;
    hits.sort((a, b) => a.offset.compareTo(b.offset));
    final parsed = parseString(
      content: hits.map((h) => h.text).join('\n'),
      throwIfDiagnostics: false,
    );
    if (parsed.errors.isNotEmpty ||
        parsed.unit.directives.length != hits.length) {
      throw FormatException('$path: invalid directives: ${parsed.errors}');
    }
    for (final d in parsed.unit.directives) {
      if (d is LibraryDirective) {
        if (d.name != null) names[path] = d.name!.toSource();
        continue;
      }
      if (d is PartOfDirective && d.libraryName != null) {
        named[path] = d.libraryName!.toSource();
        continue;
      }
      final kind = switch (d) {
        ImportDirective() => 'import',
        ExportDirective() => 'export',
        PartDirective() => 'part',
        PartOfDirective() => 'part-of',
        _ => throw FormatException('$path: unrecognized directive'),
      };
      final uris = [
        if (d is UriBasedDirective) d.uri,
        if (d is PartOfDirective) d.uri!,
        if (d is NamespaceDirective)
          for (final arm in d.configurations) arm.uri,
      ];
      Set<String>? selected;
      final shown = <String>{}, hidden = <String>{};
      if (d is NamespaceDirective) {
        for (final filter in d.combinators) {
          if (filter is ShowCombinator) {
            final group = filter.shownNames.map((n) => n.name).toSet();
            shown.addAll(group);
            selected = selected?.intersection(group) ?? group;
          }
          if (filter is HideCombinator) {
            hidden.addAll(filter.hiddenNames.map((n) => n.name));
          }
        }
      }
      for (final literal in uris) {
        final spelling = literal.stringValue;
        if (spelling == null || spelling.isEmpty) {
          throw FormatException('$path: invalid URI $literal');
        }
        final uri = Uri.parse(spelling);
        final target = resolveTarget(path, spelling);
        if (!{'', 'dart', 'package'}.contains(uri.scheme) ||
            uri.hasAuthority ||
            (uri.scheme.isEmpty && !target.startsWith('lib/'))) {
          throw FormatException('$path: unsupported URI $literal');
        }
        // The immutable Git pin predates generated translations on disk.
        if (!fixture &&
            !(pinned && target == 'lib/l10n/app_localizations.dart') &&
            target.startsWith('lib/') &&
            !matches.containsKey(target)) {
          throw FormatException('$path: unscanned local target $target');
        }
        if (kind == 'part') (owners[target] ??= {}).add(path);
        if (kind == 'part-of') file.libraryPath = target;
        if (kind == 'import' && Area(target).owner) {
          final module = Area(target).folder;
          file.ownerModules.add(module);
          (file.importModules[module] ??= {}).add('$path -> $target');
        }
        final edge = BorderEdge(
          path,
          target,
          kind,
          shown: shown,
          hidden: hidden,
          hasShow: shown.isNotEmpty,
          conditional: uris.length > 1,
          symbols:
              !pinned &&
                  matches.containsKey(target) &&
                  (kind == 'export' || selected != null || hidden.isNotEmpty)
              ? <String, Object>{}
              : null,
        );
        edges.add(edge);
        if (selected != null) only[edge] = selected;
      }
    }
  }
  for (final MapEntry(key: path, value: name) in named.entries) {
    final candidates = (owners[path] ?? <String>{}).where(
      (owner) => names[owner] == name,
    );
    if (candidates.length != 1) {
      throw FormatException('$path: expected a unique owner for $name');
    }
    final file = files[path]!;
    file.libraryPath = candidates.single;
    file.edges.add(BorderEdge(path, candidates.single, 'part-of'));
  }
  if (!fixture) {
    for (final file in files.values) {
      final library = file.libraryPath;
      if (library != null && owners[file.path]?.singleOrNull != library) {
        throw FormatException('${file.path}: unmatched part of $library');
      }
      for (final edge in file.edges.where((e) => e.kind == 'part')) {
        if (files[edge.to]?.libraryPath != file.path) {
          throw FormatException('${file.path}: unmatched part ${edge.to}');
        }
      }
    }
  }
  if (!pinned) _exportNames(root, files, only);
  return files;
}

// Only exported files and their parts need declaration names. Reading a
// barrel's directives alone would treat "show A" as permission to follow
// every export, including files that expose only B.
Iterable<String> _declarations(String root, String path) sync* {
  final parsed = parseString(
    content: File(p.join(root, path)).readAsStringSync(),
    throwIfDiagnostics: false,
  );
  if (parsed.errors.isNotEmpty) {
    throw FormatException(
      '$path: cannot read exported names: ${parsed.errors}',
    );
  }
  for (final d in parsed.unit.declarations) {
    if (d is TopLevelVariableDeclaration) {
      for (final variable in d.variables.variables) {
        yield variable.name.lexeme;
      }
      continue;
    }
    final name = switch (d) {
      ClassDeclaration() => d.namePart.typeName,
      EnumDeclaration() => d.namePart.typeName,
      ExtensionTypeDeclaration() => d.primaryConstructor.typeName,
      MixinDeclaration() => d.name,
      ExtensionDeclaration() => d.name,
      FunctionDeclaration() => d.name,
      TypeAlias() => d.name,
      _ => throw FormatException('$path: unrecognized declaration'),
    };
    if (name != null) yield name.lexeme;
  }
}

void _exportNames(
  String root,
  Map<String, SourceFile> files,
  Map<BorderEdge, Set<String>> only,
) {
  final exports = files.values
      .expand((file) => file.edges)
      .where((e) => e.kind == 'export')
      .toList();
  final targets = {for (final e in exports) e.to};
  final names = <String, Set<String>>{};
  for (final path in targets) {
    final file = files[path];
    if (file == null) continue;
    names[path] = {
      for (final unit in [
        path,
        for (final e in file.edges)
          if (e.kind == 'part') e.to,
      ])
        for (final name in _declarations(root, unit))
          if (!name.startsWith('_')) name,
    };
  }
  Iterable<String> forwarded(BorderEdge e) =>
      (names[e.to] ?? const <String>{}).where(
        (name) => !e.hidden.contains(name) && (only[e]?.contains(name) ?? true),
      );

  // Close over chained exports, including cycles, before applying imports.
  var changed = true;
  while (changed) {
    changed = false;
    for (final e in exports) {
      final scope = names.putIfAbsent(e.from, () => {});
      final before = scope.length;
      scope.addAll(forwarded(e));
      if (scope.length != before) changed = true;
    }
  }
  for (final file in files.values) {
    for (final e in file.edges) {
      if (e.symbols == null) continue;
      for (final name in forwarded(e)) {
        e.symbols![name] = name;
      }
    }
  }
}

String edgeKey(BorderEdge e) => jsonEncode({
  'from': e.from,
  'to': e.to,
  'kind': e.kind,
  'conditional': e.conditional,
  'hasShow': e.hasShow,
  'show': e.shown.toList()..sort(),
  'hide': e.hidden.toList()..sort(),
});

Map<String, int> edgeCounts(Map<String, SourceFile> files) {
  final counts = <String, int>{};
  for (final file in files.values) {
    for (final e in file.edges) {
      if (e.kind == 'use') continue;
      final key = edgeKey(e);
      counts[key] = (counts[key] ?? 0) + 1;
    }
  }
  return counts;
}

/// Use a multiset so conditional arms and repeated directives cannot be
/// dropped just because another edge has the same endpoints.
int verifyEdges(
  Map<String, SourceFile> fast,
  Map<String, SourceFile> analyzer,
) {
  final a = edgeCounts(fast), b = edgeCounts(analyzer);
  final differences = [
    for (final path in {...fast.keys, ...analyzer.keys})
      if (fast.containsKey(path) != analyzer.containsKey(path))
        '$path: ast-grep=${fast.containsKey(path)} analyzer=${analyzer.containsKey(path)}',
    for (final key in {...a.keys, ...b.keys})
      if (a[key] != b[key])
        '$key: ast-grep=${a[key] ?? 0} analyzer=${b[key] ?? 0}',
  ];
  if (differences.isNotEmpty) {
    throw StateError('Directive graph differs:\n${differences.join('\n')}');
  }
  return a.values.fold(0, (n, m) => n + m);
}
