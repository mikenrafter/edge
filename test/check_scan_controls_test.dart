import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../tool/check_scan_controls.dart';

void main() {
  late Directory root;
  void git(List<String> args) {
    final result = Process.runSync('git', args, workingDirectory: root.path);
    expect(result.exitCode, 0, reason: result.stderr.toString());
  }

  void track(String path, String content) {
    final file = File('${root.path}/$path');
    file.parent.createSync(recursive: true);
    file.writeAsStringSync(content);
    git(['add', '--', path]);
  }

  setUp(() {
    root = Directory.systemTemp.createTempSync('scan-controls-');
    git(['init', '-q']);
  });
  tearDown(() => root.deleteSync(recursive: true));

  test('checks every tracked Dart path and reports each affected line', () {
    track('tool/a b.dart', '// ast-grep-ignore\n\nclass A {}\n');
    track(
      'test/b.dart',
      '/* outer\n /* ast-grep-ignore: directive */ */\n'
      'class B {} // TODO ast-grep-ignore\n'
      '/// ast-grep-ignore\n',
    );
    track('root.dart', '#!/usr/bin/env dart\r// comment\r\nclass C {}\r');
    expect(checkScanControls(root), unorderedEquals([
      'tool/a b.dart:1: remove ast-grep-ignore from the comment',
      'test/b.dart:2: remove ast-grep-ignore from the comment',
      'test/b.dart:3: remove ast-grep-ignore from the comment',
      'test/b.dart:4: remove ast-grep-ignore from the comment',
      'root.dart:1: replace lone CR with LF',
      'root.dart:3: replace lone CR with LF',
    ]));
  });

  test('allows CRLF, strings, untracked files and non-Dart sources', () {
    track(
      'ok.dart',
      "import 'ast-grep-ignore.dart';\r\n"
      "const text = r'''// ast-grep-ignore\r\n/* ast-grep-ignore */''';",
    );
    track('notes.md', '// ast-grep-ignore\r');
    File('${root.path}/local.dart').writeAsStringSync('// ast-grep-ignore');
    expect(checkScanControls(root), isEmpty);
  });

  test('raw NUL is reported even inside a marker string', () {
    track(
      'a.dart',
      "// header\r\n@A('/* ast-grep-ignore */\x00')\n\n"
          "import 'dart:io';\nclass A { const A(String s); }\n",
    );
    track('plain.dart', "const value = '\x00';");
    track('escaped.dart', r"const value = '\x00';");
    expect(
      checkScanControls(root),
      unorderedEquals(['a.dart:2: raw NUL', 'plain.dart:1: raw NUL']),
    );
  });

  test('the scan command exits zero when clean and one on a finding', () async {
    Future<ProcessResult> run() => Process.run('dart', [
      '--packages=${File('.dart_tool/package_config.json').absolute.path}',
      File('tool/check_scan_controls.dart').absolute.path,
    ], workingDirectory: root.path);
    track('cli.dart', 'class Clean {}\n');
    final clean = await run();
    expect(clean.exitCode, 0, reason: clean.stderr.toString());
    track('cli.dart', '// ast-grep-ignore\nclass Hidden {}\n');
    final finding = await run();
    expect(finding.stderr, contains('cli.dart:1: remove ast-grep-ignore'));
    expect(finding.exitCode, 1);
  }, timeout: const Timeout(Duration(minutes: 3)));

  test('a missing tracked source cannot pass', () {
    track('gone.dart', 'class Gone {}');
    File('${root.path}/gone.dart').deleteSync();
    expect(() => checkScanControls(root), throwsA(isA<FileSystemException>()));
  });
}
