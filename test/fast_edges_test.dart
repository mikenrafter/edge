import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:flutter_test/flutter_test.dart';

import '../tool/borders/check.dart';
import '../tool/borders/engine.dart';
import '../tool/borders/fast_edges.dart';
import '../tool/borders/resolved.dart';
import '../tool/borders/sync_reach.dart';
import '../tool/check_edges.dart';

Future<void> _compare(Map<String, SourceFile> fast, String root) async {
  final analyzer = await resolveDirectory(root, resolveReferences: false);
  final count = verifyEdges(fast, analyzer);
  // ignore: avoid_print
  print('Matched ${fast.length} files, $count edges');
}

void main() {
  test('a different grammar needs explicit validation', () {
    expect(() => checkVersion('ast-grep 0.42.0'), throwsFormatException);
    expect(() => checkVersion('ast-grep 0.42.10'), throwsFormatException);
    checkVersion('ast-grep 0.42.1\n');
  });

  group('ast-grep directives', () {
    late Directory project;
    setUp(() {
      project = Directory.systemTemp.createTempSync('fast-edges-');
    });
    tearDown(() => project.deleteSync(recursive: true));
    void write(String path, String text) {
      final file = File('${project.path}/lib/$path');
      file.parent.createSync(recursive: true);
      file.writeAsStringSync(text);
    }

    Map<String, SourceFile> scan() =>
        scanEdges(root: project.path, executable: astGrepExecutable());

    test('a missing executable gives the pinned install command', () {
      expect(
        () => scanEdges(
          root: project.path,
          executable: '${project.path}/missing',
        ),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains(installHint),
          ),
        ),
      );
    });

    test('file and inline suppressions cannot hide edges or alter URIs', () {
      const source = '// ast-grep-ignore\n\n'
          "import 'ast-grep-ignore.dart';\n"
          "export 'dart:async'; // ast-grep-ignore: directive\n";
      write('entry.dart', source);
      write('ast-grep-ignore.dart', 'class Public {}');
      write('other.dart', "export 'dart:io'; /* TODO ast-grep-ignore */");
      final files = scan();
      expect(files['lib/entry.dart']!.edges.map((e) => e.to), [
        'lib/ast-grep-ignore.dart',
        'dart:async',
      ]);
      expect(files['lib/other.dart']!.edges.single.to, 'dart:io');
      expect(File('${project.path}/lib/entry.dart').readAsStringSync(), source);
    });

    test('a raw NUL in a marker string cannot hide an import', () {
      const source = "@A('/* ast-grep-ignore */\x00')\n\n"
          "import 'dart:io';\n\nclass A { const A(String s); }\n"
          "void main() => print(pid > 0);\n";
      write('entry.dart', source.replaceAll('\x00', r'\x00'));
      expect(scan()['lib/entry.dart']!.edges.single.to, 'dart:io');
      for (final (prefix, line) in [('', 1), ('// header\r\n// comment\r', 3)]) {
        write('entry.dart', '$prefix$source');
        expect(
          scan,
          throwsA(
            isA<FormatException>().having(
              (e) => e.message,
              'diagnostic',
              contains('lib/entry.dart:$line: raw NUL'),
            ),
          ),
        );
      }
    });

    // why: the source policy rejects raw NUL anywhere, even without a marker.
    // catches: checking NUL only on the marker path or after its early return.
    test('a raw NUL without a marker is refused', () {
      const source = "import 'dart:io';\nconst text = '\x00';\n";
      write('plain.dart', source.replaceAll('\x00', r'\x00'));
      expect(scan()['lib/plain.dart']!.edges.single.to, 'dart:io');
      write('plain.dart', source);
      expect(
        scan,
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'diagnostic',
            contains('lib/plain.dart:2: raw NUL'),
          ),
        ),
      );
    });

    test('a CR ends both a script tag and a suppression comment', () {
      write(
        'entry.dart',
        "#!/usr/bin/env dart\rimport 'dart:io';\r"
        "// ast-grep-ignore\rimport 'dart:async';",
      );
      expect(scan()['lib/entry.dart']!.edges.map((e) => e.to), [
        'dart:io',
        'dart:async',
      ]);
    });

    test('filtered exports respect parts, cycles and repeated show', () {
      write(
        'ui2/barrel.dart',
        "export 'other.dart'; export 'safe.dart'; export 'hidden.dart' hide B;",
      );
      write('ui2/other.dart', "export 'barrel.dart'; export 'ring.dart';");
      write('ui2/hidden.dart', "class B {}");
      write('ui2/safe.dart', 'class S {}');
      write('ui2/ring.dart', "part 'part.dart';");
      write('ui2/part.dart', "part of 'ring.dart'; class R {}");
      for (final filter in ['show S, R, B show S, B', 'hide R', 'show R']) {
        write('app.dart', "import 'ui2/barrel.dart' $filter;");
        final files = scan();
        final findings = checkDirectives(
          files,
          Inventory({}),
          Inventory({}),
        ).violations.where((v) => v.from == 'lib/app.dart').map((v) => v.to);
        expect(
          findings.contains('lib/ui2/ring.dart'),
          filter == 'show R',
          reason: filter,
        );
        expect(findings.contains('lib/ui2/hidden.dart'), isFalse);
      }
    });

    test('multiset check rejects a dropped duplicate and missing unit', () {
      write('a.dart', "import 'b.dart'; import 'b.dart';");
      write('b.dart', '');
      final files = scan(), reference = scan();
      expect(verifyEdges(files, reference), 2);
      files['lib/a.dart']!.edges.removeLast();
      expect(() => verifyEdges(files, reference), throwsStateError);
      reference['lib/a.dart']!.edges.removeLast();
      reference.remove('lib/b.dart');
      expect(() => verifyEdges(files, reference), throwsStateError);
    });

    test('valid null-aware map keys do not hide imports', () {
      write(
        'a.dart',
        "import 'dart:async'; final value = {for (final x in xs) ?key(x): x.displayName(context)};",
      );
      expect(scan()['lib/a.dart']!.edges.single.to, 'dart:async');
    });

    test('a symlink cannot silently evade the file count', () {
      write('a.dart', '');
      Link('${project.path}/lib/b.dart').createSync('a.dart');
      expect(scan, throwsFormatException);
    }, skip: Platform.isWindows);

    test(
      'conditional imports, exports, filters and both part forms',
      () async {
        for (final name in ['a', 'b', 'c']) {
          write('$name.dart', 'class A {} class B {}');
        }
        write('owner.dart', """
/// @docImport 'docs.dart';
library probe.owner;
import 'a.dart'
    if (dart.library.io) 'b.dart'
    if (probe.name == 'other') 'c.dart' as p show A, /* B */ B hide B;
export 'c.dart' if (dart.library.html) 'b.dart' hide B;
part 'named.dart';
part 'uri.dart';
const s = "import 'never.dart';";
""");
        write('named.dart', 'part of probe.owner;');
        write('uri.dart', "part of 'owner.dart';");
        final files = scan();
        expect(files.values.expand((f) => f.edges), hasLength(9));
        await _compare(files, '${project.path}/lib');
      },
      timeout: const Timeout(Duration(minutes: 3)),
    );

    test(
      'setter arity diagnostics leave both import edges intact',
      () async {
        write('first.dart', 'class First {}');
        write('second.dart', 'class Second {}');
        const source = '''
import 'first.dart' show First;
import 'second.dart' as second;
class Utility { set value() {} }
class Other { set value(int x, int y) {} }
''';
        write('utility.dart', source);
        final parsed = parseString(content: source, throwIfDiagnostics: false);
        expect(parsed.errors.map((e) => e.diagnosticCode.lowerCaseName), [
          'wrong_number_of_parameters_for_setter',
          'wrong_number_of_parameters_for_setter',
        ]);

        final files = scan();
        expect(files['lib/utility.dart']!.edges.map((e) => (e.kind, e.to)), [
          ('import', 'lib/first.dart'),
          ('import', 'lib/second.dart'),
        ]);
        await _compare(files, '${project.path}/lib');
      },
      timeout: const Timeout(Duration(minutes: 3)),
    );

    test('duplicates, annotation, encoded paths and a string lookalike', () {
      write('a.dart', 'class A {}');
      write('b.dart', """
// é
@deprecated import 'a.dart' show A;
import 'package:openstrap_edge/%61.dart' show A;
// augment macro
const text = "import 'never.dart';";
""");
      final rows = edgeCounts(scan());
      expect(rows.values.single, 2);
    });

    test('nine planted sync routes reach state', () async {
      write('state/units.dart', """
library probe.units;
part '../sync/named.dart';
part '../sync/uri.dart';
class UnitSystem {}
""");
      write('state/part.dart', "part of '../sync/part.dart';");
      write('widget/service.dart', "import '../state/units.dart';");
      write('data/db.dart', "import '../widget/service.dart';");
      write(
        'platform/barrel.dart',
        "export '../state/units.dart' show UnitSystem;",
      );
      const probes = {
        'direct': "import '../state/units.dart';",
        'package': "export 'package:openstrap_edge/state/units.dart';",
        'arm': "import 'dart:io' if (dart.library.js) '../state/units.dart';",
        'part': "part '../state/part.dart';",
        'widget': "import '../widget/service.dart';",
        'storage': "import '../data/db.dart';",
        'barrel': "import '../platform/barrel.dart';",
        'uri': "part of '../state/units.dart';",
        'named': 'part of probe.units;',
      };
      for (final probe in probes.entries) {
        write('sync/${probe.key}.dart', probe.value);
      }
      final files = scan();
      await _compare(files, '${project.path}/lib');
      final found = syncToState(syncGraph(files));
      expect(
        found.keys,
        unorderedEquals([for (final key in probes.keys) 'lib/sync/$key.dart']),
      );
      expect(
        found['lib/sync/storage.dart'],
        'lib/sync/storage.dart > lib/data/db.dart > lib/widget/service.dart > lib/state/units.dart',
      );
      expect(
        found['lib/sync/barrel.dart'],
        contains('lib/platform/barrel.dart'),
      );
    });

    for (final source in [
      'class Utility {',
      'class Utility { // ast-grep-ignore',
      'class {}',
      'class Utility { int f() => 1 }',
    ]) {
      test('reject missing tokens in an unexported unit: $source', () {
        write('utility.dart', source);
        expect(
          scan,
          throwsA(
            isA<FormatException>().having(
              (e) => e.message,
              'diagnostic',
              allOf(
                contains('lib/utility.dart:1:'),
                contains('tree-sitter recovery (MISSING token)'),
              ),
            ),
          ),
        );
      });
    }

    for (final code in [
      "import 'dart:async'; macro class Probe {}",
      "augment library 'owner.dart'; import 'dart:async'; augment class Probe {}",
      "import 'dart:async'; import 'broken;",
      "import 'dart:async'; augment class Probe {}",
      "import augment 'owner.dart';",
      "import 'dart:async'; augment void probe() {}",
      'part of lost.library;',
      "part of 'owner.dart';",
      'final map = {?key(x): };',
      "import 'missing.dart';",
      "import 'file:///tmp/x.dart';",
    ]) {
      test('refuse $code', () {
        write('owner.dart', 'library probe;');
        write('bad.dart', code);
        expect(scan, throwsFormatException);
      });
    }
  });
}
