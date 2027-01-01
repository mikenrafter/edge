// Independent of the border gate. Check tracked Dart sources, including
// tooling and tests, before ast-grep ever sees a normalized copy.
import 'dart:convert';
import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/token.dart';

void main() {
  final issues = checkScanControls(Directory.current);
  for (final issue in issues) {
    stderr.writeln(issue);
  }
  if (issues.isNotEmpty) exitCode = 1;
}

List<String> checkScanControls(Directory root) {
  final git = Process.runSync('git', [
    'ls-files',
    '-z',
    '--',
    '*.dart',
  ], workingDirectory: root.path, stdoutEncoding: utf8);
  if (git.exitCode != 0) throw StateError('git ls-files: ${git.stderr}');
  final paths = (git.stdout as String).split('\x00').where((s) => s.isNotEmpty);
  if (paths.isEmpty) throw StateError('No tracked Dart sources');
  final issues = <String>[];
  for (final path in paths) {
    final file = File('${root.path}/$path');
    if (FileSystemEntity.isLinkSync(file.path)) {
      issues.add('$path:1: tracked Dart symlink');
      continue;
    }
    final text = file.readAsStringSync().replaceAll('\r\n', '\n');
    if (text.contains('\r') || text.contains('\x00')) {
      var line = 1;
      for (final end in RegExp(r'[\r\n\x00]').allMatches(text)) {
        if (end[0] == '\x00') {
          issues.add('$path:$line: raw NUL');
          continue;
        }
        if (end[0] == '\r') issues.add('$path:$line: replace lone CR with LF');
        line++;
      }
    }
    const marker = 'ast-grep-ignore';
    if (!text.contains(marker)) continue;
    // String literals (including the oracle's synthetic inputs) are data.
    final parsed = parseString(
      content: text.replaceAll('\r', '\n'),
      throwIfDiagnostics: false,
    );
    for (var t = parsed.unit.beginToken; ; t = t.next!) {
      Token? comment = t.precedingComments;
      while (comment != null) {
        for (final hit in marker.allMatches(comment.lexeme)) {
          final offset = comment.offset + hit.start;
          final line = parsed.lineInfo.getLocation(offset).lineNumber;
          issues.add('$path:$line: remove $marker from the comment');
        }
        comment = comment.next;
      }
      if (t.isEof) break;
    }
  }
  return issues;
}
