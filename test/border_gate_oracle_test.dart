// Independent oracle: expectations come from chosen directives, never an AST
// walk or the production scanner. parseString only validates generated syntax.
// Contract: CONTRIBUTING.md, "Import and sync checks"; sync_reach.dart rule text.
// Grammar: https://storage.googleapis.com/dart-specification/DartLangSpecDraft.pdf
// sections 17.7 (LINE_BREAK), 19 (directives), 21.1.2 (nested comments).
// Deliberately undecided: @dart version overrides; future macro/augment support;
// effective vs syntactic filters when successive show clauses disagree.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:flutter_test/flutter_test.dart';

const _seedCount = 8;
const _firstSeed = 0x5f701;
const _main = 'lib/sync/oracle.dart';
const _state = 'lib/state/app_state.dart';
const _rewrites = [
  'plain',
  'line',
  'block',
  'nested',
  'doc-line',
  'doc-block',
  'ast-next',
  'ast-inline',
  'ast-block',
  'ast-doc-line',
  'ast-doc-block',
  'ast-rule',
  'ast-rules',
  'ast-multiline',
  'ignore',
  'ignore-file',
  'bom',
  'script',
  'bom-script',
  'annotation',
  'mixed',
];

void main() {
  late Directory scratch;
  late String gate;
  final clock = Stopwatch();
  final histories = <_History>[
    for (var seed = _firstSeed; seed < _firstSeed + _seedCount; seed++)
      _generate(seed, const _Rewrite('plain', '\n')),
    for (final eol in ['\n', '\r\n', '\r'])
      for (final rewrite in _rewrites)
        _generate(_firstSeed, _Rewrite(rewrite, eol)),
    for (var i = 1; i < _seedCount; i++)
      _generate(_firstSeed + i, _Rewrite('mixed', ['\n', '\r\n', '\r'][i % 3])),
  ];

  setUpAll(() async {
    clock.start();
    scratch = Directory.systemTemp.createTempSync('border-gate-oracle-');
    gate = '${scratch.path}/check_edges';
    final root = Directory.current.absolute.path;
    final config =
        jsonDecode(
              File('$root/.dart_tool/package_config.json').readAsStringSync(),
            )
            as Map;
    final flutterRoot =
        Platform.environment['FLUTTER_ROOT'] ??
        (config['flutterRoot'] == null
            ? null
            : Uri.parse(config['flutterRoot'] as String).toFilePath());
    final dart = flutterRoot == null ? 'dart' : '$flutterRoot/bin/dart';
    final compiled = await _process(dart, [
      'compile',
      'exe',
      '--packages=$root/.dart_tool/package_config.json',
      '$root/tool/check_edges.dart',
      '-o',
      gate,
    ], root);
    expect(
      compiled.exitCode,
      0,
      reason:
          'Cannot compile the unmodified public CLI:\n${compiled.stdout}\n${compiled.stderr}',
    );
    // No baseline or implementer test is copied into the fixture.
    stdout.writeln(
      'border oracle: seedCount=$_seedCount, firstSeed=$_firstSeed, '
      'histories=${histories.length}, compiled CLI, nine-minute wall budget',
    );
  });

  tearDownAll(() {
    stdout.writeln('border oracle elapsed: ${clock.elapsed}');
    scratch.deleteSync(recursive: true);
  });

  Future<_Observation> observe(_History history, String mode) async {
    if (clock.elapsed > const Duration(minutes: 9)) {
      fail('Oracle exhausted nine-minute budget; reduce histories explicitly.');
    }
    final dir = Directory('${scratch.path}/fixture');
    if (dir.existsSync()) dir.deleteSync(recursive: true);
    dir.createSync();
    File(
      '${dir.path}/pubspec.yaml',
    ).writeAsStringSync('name: openstrap_edge\nenvironment:\n  sdk: ^3.11.4\n');
    final sources = history.sources;
    for (final entry in sources.entries) {
      final file = File('${dir.path}/${entry.key}');
      file.parent.createSync(recursive: true);
      file.writeAsStringSync(entry.value);
      // A BOM is a byte-encoding signature, not a Dart source token. The
      // standard file decoder removes it before the syntax-only validation.
      final diagnostics = parseString(
        content: file.readAsStringSync(),
        path: entry.key,
        throwIfDiagnostics: false,
      ).errors;
      expect(
        diagnostics,
        isEmpty,
        reason:
            'Generator emitted invalid Dart; seed=${history.seed}, '
            '${history.label}, file=${entry.key}, source=${jsonEncode(entry.value)}',
      );
    }
    final result = await _process(gate, [mode], dir.path);
    final actual = <String, int>{};
    if (mode == '--edges' && result.exitCode == 0) {
      for (final line in const LineSplitter().convert(
        result.stdout as String,
      )) {
        if (line.trim().isEmpty) continue;
        // Only the public JSON-lines format is decoded. No production graph
        // key/count helper or parser contributes to the expected multiset.
        final row = jsonDecode(line) as Map<String, dynamic>;
        final key = _edgeKey(row);
        actual.update(key, (n) => n + 1, ifAbsent: () => 1);
      }
    }
    return _Observation(
      result.exitCode,
      actual,
      '${result.stdout}\n${result.stderr}',
    );
  }

  test(
    'P1/P2/P3: complete multiset, supported syntax, trivia invariance',
    () async {
      final failures = <_Failure>[];
      for (final history in histories) {
        final result = await observe(history, '--edges');
        final problem = _graphProblem(history, result);
        if (problem != null) failures.add(_Failure(problem, history, result));
      }
      if (failures.isEmpty) return;
      final witnesses = <_Failure>[];
      for (final problem in failures.map((f) => f.problem).toSet()) {
        final group = failures.where((f) => f.problem == problem).toList()
          ..sort(
            (a, b) =>
                a.history.source.length.compareTo(b.history.source.length),
          );
        var witness = group.first;
        // Shrink the chosen directive history, not parsed source. Every candidate
        // is revalidated and its expected edges are reconstructed from choices.
        for (var i = witness.history.directives.length - 1; i >= 0; i--) {
          final candidate = witness.history.copy(
            directives: [...witness.history.directives]..removeAt(i),
          );
          final result = await observe(candidate, '--edges');
          if (_graphProblem(candidate, result) == problem) {
            witness = _Failure(problem, candidate, result);
          }
        }
        final minimal = witness.history.copy(
          declarations: false,
          library: false,
        );
        final result = await observe(minimal, '--edges');
        if (_graphProblem(minimal, result) == problem) {
          witness = _Failure(problem, minimal, result);
        }
        witnesses.add(witness);
      }
      fail(_report(failures, witnesses));
    },
    timeout: const Timeout(Duration(minutes: 9)),
  );

  test(
    'P4: planted sync-to-state edge fails at every legal directive slot',
    () async {
      final failures = <_Failure>[];
      var plantedCount = 0;
      for (final history in histories) {
        final clean = await observe(history, '--sync');
        if (clean.code != 0) {
          failures.add(_Failure('P4 clean control must be 0', history, clean));
        }
        final firstPart = history.directives.indexWhere((d) => d.part);
        final lastSlot = firstPart < 0 ? history.directives.length : firstPart;
        for (var slot = 0; slot <= lastSlot; slot++) {
          final planted = history.copy(
            directives: [...history.directives]
              ..insert(
                slot,
                _Directive(
                  ['import', "'../state/app_state.dart'", ';'],
                  [_edge(_main, _state, 'import')],
                ),
              ),
          );
          final result = await observe(planted, '--sync');
          plantedCount++;
          if (result.code != 1) {
            failures.add(
              _Failure(
                'P4 planted edge must be 1 (slot $slot)',
                planted,
                result,
              ),
            );
          }
        }
      }
      stdout.writeln('border oracle P4 planted histories=$plantedCount');
      if (failures.isEmpty) return;
      final plantedFailures =
          failures.where((f) => f.problem.startsWith('P4 planted')).toList()
            ..sort(
              (a, b) =>
                  a.history.source.length.compareTo(b.history.source.length),
            );
      final witnesses = <_Failure>[];
      for (final code in plantedFailures.map((f) => f.actual.code).toSet()) {
        final first = plantedFailures.firstWhere((f) => f.actual.code == code);
        final minimal = first.history.copy(
          directives: [
            _Directive(
              ['import', "'../state/app_state.dart'", ';'],
              [_edge(_main, _state, 'import')],
            ),
          ],
          declarations: false,
          library: false,
        );
        final result = await observe(minimal, '--sync');
        final witness = result.code != 1
            ? _Failure('P4 planted edge must be 1', minimal, result)
            : first;
        final edges = await observe(witness.history, '--edges');
        witnesses.add(
          _Failure(
            witness.problem,
            witness.history,
            _Observation(
              witness.actual.code,
              edges.edges,
              '--sync: ${witness.actual.output}\n--edges (exit ${edges.code}): ${edges.output}',
            ),
          ),
        );
      }
      if (plantedFailures.isEmpty) {
        final witness = failures.first;
        final edges = await observe(witness.history, '--edges');
        witnesses.add(
          _Failure(
            witness.problem,
            witness.history,
            _Observation(
              witness.actual.code,
              edges.edges,
              '--sync: ${witness.actual.output}\n--edges (exit ${edges.code}): ${edges.output}',
            ),
          ),
        );
      }
      fail(_report(failures, witnesses));
    },
    timeout: const Timeout(Duration(minutes: 9)),
  );
}

// Runtime bounds also apply to process startup: never leave a stuck gate child.
Future<ProcessResult> _process(
  String executable,
  List<String> args,
  String cwd,
) async {
  final child = await Process.start(
    executable,
    args,
    workingDirectory: cwd,
    environment: {'CI': 'true'},
  );
  final out = child.stdout.transform(utf8.decoder).join();
  final err = child.stderr.transform(utf8.decoder).join();
  final code = await child.exitCode.timeout(
    const Duration(seconds: 75),
    onTimeout: () {
      child.kill(ProcessSignal.sigkill);
      throw TimeoutException('Gate process exceeded 75 seconds: $args');
    },
  );
  return ProcessResult(child.pid, code, await out, await err);
}

class _Rewrite {
  final String kind;
  final String eol;
  const _Rewrite(this.kind, this.eol);

  String get prefix =>
      switch (kind) {
        'bom' || 'bom-script' => '\ufeff',
        _ => '',
      } +
      (kind == 'script' || kind == 'bom-script'
          ? '#!/usr/bin/env dart$eol'
          : '');

  String get before => switch (kind) {
    'ast-next' => '// ast-grep-ignore$eol',
    'ast-block' => '/* ast-grep-ignore */$eol',
    'ast-doc-line' => '/// ast-grep-ignore$eol',
    'ast-doc-block' => '/** ast-grep-ignore */$eol',
    'ast-rule' => '// ast-grep-ignore: import$eol',
    'ast-rules' => '// ast-grep-ignore: import,export$eol',
    'ast-multiline' => '/*$eol ast-grep-ignore$eol */$eol',
    'ignore' => '// ignore: unused_import, implementation_imports$eol',
    'ignore-file' =>
      '// ignore_for_file: unused_import, implementation_imports$eol',
    _ => '',
  };

  String gap(int seed, int token) {
    const text =
        "import '../state/app_state.dart'; export 'ghost.dart'; part of ghost;";
    final choices = [
      ' ',
      eol,
      '//$text$eol',
      '/*$text*/',
      '/* outer /* $text */ end */',
      '///$text$eol',
      '/**$text*/',
    ];
    return switch (kind) {
      'line' => choices[2],
      'block' => choices[3],
      'nested' => choices[4],
      'doc-line' => choices[5],
      'doc-block' => choices[6],
      'mixed' => choices[Random(seed + token * 31).nextInt(choices.length)],
      _ => ' ',
    };
  }

  String render(List<String> tokens, int seed) {
    final annotation = kind == 'annotation'
        ? ['@', 'deprecated', ...tokens]
        : tokens;
    final b = StringBuffer(before);
    for (var i = 0; i < annotation.length; i++) {
      if (i > 0) b.write(gap(seed, i));
      b.write(annotation[i]);
    }
    if (kind == 'ast-inline') b.write(' // ast-grep-ignore');
    return '$b$eol';
  }
}

class _Directive {
  final List<String> tokens;
  final List<Map<String, dynamic>> edges;
  final bool part;
  _Directive(this.tokens, this.edges, {this.part = false});
}

class _History {
  final int seed;
  final _Rewrite rewrite;
  final List<_Directive> directives;
  final bool uriPart;
  final bool declarations;
  final bool library;
  _History(
    this.seed,
    this.rewrite,
    this.directives,
    this.uriPart, {
    this.declarations = true,
    this.library = true,
  });

  String get label =>
      'seed=$seed rewrite=${rewrite.kind} eol=${jsonEncode(rewrite.eol)}';
  bool get hasPart => directives.any((d) => d.part);
  _History copy({
    List<_Directive>? directives,
    bool? declarations,
    bool? library,
  }) => _History(
    seed,
    rewrite,
    directives ?? this.directives,
    uriPart,
    declarations: declarations ?? this.declarations,
    library: library ?? this.library,
  );

  String get source {
    final b = StringBuffer(rewrite.prefix);
    if (library || hasPart) {
      b.write(rewrite.render(['library', 'oracle', ';'], seed));
    }
    for (var i = 0; i < directives.length; i++) {
      b.write(rewrite.render(directives[i].tokens, seed + i));
    }
    if (declarations) {
      // Directive-looking strings are declarations, never graph edges. Include
      // raw/non-raw and both triple-quoted forms, with fake control comments.
      b.write(
        <String>[
          '''const plain = "import '../state/app_state.dart'; // ast-grep-ignore";''',
          '''const raw = r"export '../state/app_state.dart'; /* ast-grep-ignore */";''',
          'const triple = """part \'ghost.dart\';${rewrite.eol}import \'../state/app_state.dart\';""";',
          "const rawTriple = r'''part of ghost;${rewrite.eol}// ignore_for_file: everything''';",
        ].join(rewrite.eol),
      );
    }
    return b.toString();
  }

  Map<String, String> get sources => {
    _main: source,
    'lib/shared/a.dart': 'const Alpha=1, Beta=2, Gamma=3, Delta=4;\n',
    'lib/shared/b.dart': 'const Alpha=1, Beta=2, Gamma=3, Delta=4;\n',
    _state: 'class AppState {}\n',
    for (final name in [
      'reset_gate',
      'paired_device',
      'file_log',
      'sync_policy',
      'background_sync',
      'headless_gate',
    ])
      'lib/sync/$name.dart': '',
    'lib/ble/ios_ble_restore.dart':
        "import '../sync/background_sync.dart';\n"
        "import '../sync/headless_gate.dart';\n",
    if (hasPart)
      'lib/sync/piece.dart': rewrite.render([
        'part',
        'of',
        if (uriPart) "'oracle.dart'" else 'oracle',
        ';',
      ], seed),
  };

  Map<String, int> get expected {
    final result = <String, int>{};
    final edges = [
      _edge(
        'lib/ble/ios_ble_restore.dart',
        'lib/sync/background_sync.dart',
        'import',
      ),
      _edge(
        'lib/ble/ios_ble_restore.dart',
        'lib/sync/headless_gate.dart',
        'import',
      ),
      for (final directive in directives) ...directive.edges,
      if (hasPart) _edge('lib/sync/piece.dart', _main, 'part-of'),
    ];
    for (final edge in edges) {
      result.update(_edgeKey(edge), (n) => n + 1, ifAbsent: () => 1);
    }
    return result;
  }
}

_History _generate(int seed, _Rewrite rewrite) {
  final random = Random(seed);
  final directives = <_Directive>[
    _Directive(
      ['import', "'dart:async'", ';'],
      [_edge(_main, 'dart:async', 'import')],
    ),
    _Directive(
      [
        'import',
        "'../shared/a.dart'",
        'if',
        '(',
        'dart',
        '.',
        'library',
        '.',
        'io',
        ')',
        "'../shared/b.dart'",
        'if',
        '(',
        'dart',
        '.',
        'library',
        '.',
        'html',
        '==',
        "'true'",
        ')',
        "'../shared/a.dart'",
        'as',
        'chosen',
        'show',
        'Alpha',
        ',',
        'Beta',
        'hide',
        'Gamma',
        'show',
        'Alpha',
        ',',
        'Beta',
        'hide',
        'Delta',
        ';',
      ],
      [
        for (final target in [
          'lib/shared/a.dart',
          'lib/shared/b.dart',
          'lib/shared/a.dart',
        ])
          _edge(
            _main,
            target,
            'import',
            conditional: true,
            show: ['Alpha', 'Beta'],
            hide: ['Delta', 'Gamma'],
          ),
      ],
    ),
    _Directive(
      ['export', "'../shared/b.dart'", 'show', 'Alpha', 'hide', 'Gamma', ';'],
      [
        _edge(
          _main,
          'lib/shared/b.dart',
          'export',
          show: ['Alpha'],
          hide: ['Gamma'],
        ),
      ],
    ),
    _Directive(
      ['import', "'../shared/b.dart'", 'deferred', 'as', 'later', ';'],
      [_edge(_main, 'lib/shared/b.dart', 'import')],
    ),
  ];
  final duplicate = _Directive(
    ['import', "'../shared/a.dart'", ';'],
    [_edge(_main, 'lib/shared/a.dart', 'import')],
  );
  for (var i = 0, n = 1 + random.nextInt(3); i < n; i++) {
    directives.add(duplicate);
  }
  directives.shuffle(random);
  directives.add(
    _Directive(
      ['part', "'piece.dart'", ';'],
      [_edge(_main, 'lib/sync/piece.dart', 'part')],
      part: true,
    ),
  );
  return _History(seed, rewrite, directives, random.nextBool());
}

Map<String, dynamic> _edge(
  String from,
  String to,
  String kind, {
  bool conditional = false,
  List<String>? show,
  List<String> hide = const [],
}) => {
  'from': from,
  'to': to,
  'kind': kind,
  'conditional': conditional,
  'hasShow': show != null,
  'show': show ?? <String>[],
  'hide': hide,
};

String _edgeKey(Map<String, dynamic> edge) => jsonEncode([
  edge['from'],
  edge['to'],
  edge['kind'],
  edge['conditional'],
  edge['hasShow'],
  (List<String>.from(edge['show'] as List)..sort()),
  (List<String>.from(edge['hide'] as List)..sort()),
]);

class _Observation {
  final int code;
  final Map<String, int> edges;
  final String output;
  _Observation(this.code, this.edges, this.output);
}

String? _graphProblem(_History history, _Observation actual) {
  if (actual.code == 2) {
    // P1 permits an explicit refusal naming a source, but P2 excludes blanket
    // refusal of this grammar-valid, supported corpus.
    if (!history.sources.keys.any(actual.output.contains)) {
      return 'P1 refusal must name a file';
    }
    return 'P2 supported source refused';
  }
  if (actual.code != 0) return 'P1 unexpected exit ${actual.code}';
  if (!const _Counts().equal(history.expected, actual.edges)) {
    return 'P1/P3 edge multiset changed';
  }
  return null;
}

class _Counts {
  const _Counts();
  bool equal(Map<String, int> a, Map<String, int> b) =>
      a.length == b.length && a.entries.every((e) => b[e.key] == e.value);
}

class _Failure {
  final String problem;
  final _History history;
  final _Observation actual;
  _Failure(this.problem, this.history, this.actual);
}

String _report(List<_Failure> failures, List<_Failure> witnesses) {
  final b = StringBuffer('${failures.length} failed generated histories\n');
  for (final f in failures) {
    b.writeln('${f.problem}: ${f.history.label}, exit=${f.actual.code}');
  }
  for (final f in witnesses) {
    b.writeln('\nSmallest failing file after directive deletion: $_main');
    b.writeln('${f.problem}: ${f.history.label}');
    b.writeln('source (JSON escaped): ${jsonEncode(f.history.source)}');
    b.writeln('expected multiset: ${jsonEncode(f.history.expected)}');
    b.writeln(
      'actual multiset: ${f.actual.code == 2 && f.actual.edges.isEmpty ? "not returned (refusal)" : jsonEncode(f.actual.edges)}, exit=${f.actual.code}',
    );
    b.writeln('gate output: ${f.actual.output}');
  }
  return b.toString();
}
