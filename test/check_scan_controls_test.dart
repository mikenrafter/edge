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

  test('a missing tracked source cannot pass', () {
    track('gone.dart', 'class Gone {}');
    File('${root.path}/gone.dart').deleteSync();
    expect(() => checkScanControls(root), throwsA(isA<FileSystemException>()));
  });
}
