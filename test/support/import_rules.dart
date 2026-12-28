import 'dart:io';
import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import '../../tool/borders/check.dart';
import '../../tool/borders/engine.dart';
import '../../tool/borders/resolved.dart';
export '../../tool/borders/engine.dart' show modules, ownerImports;

class ImportRules {
  ImportRules(
    this.sources, {
    this.baseline = const {},
    this.trustedBaseline = const {},
  });
  final Map<String, String> sources;
  final Set<String> baseline, trustedBaseline;
  Future<List<String>> violations() async {
    final root = Directory.systemTemp.createTempSync('border-fixture-');
    final files = Map<String, String>.from(sources);
    // Older policy fixtures omit leaf bodies. Seed those leaves explicitly;
    // the directory regression tests exercise missing-file rejection separately.
    for (final entry in sources.entries) {
      for (final node in parseString(
        content: entry.value,
        throwIfDiagnostics: false,
      ).unit.directives) {
        final uris = switch (node) {
          ImportDirective n => [n.uri, ...n.configurations.map((c) => c.uri)],
          ExportDirective n => [n.uri, ...n.configurations.map((c) => c.uri)],
          PartDirective n => [n.uri],
          _ => <StringLiteral>[],
        };
        for (final literal in uris) {
          if (literal.stringValue case final uri?) {
            final target = resolveTarget(entry.key, uri);
            if (target.startsWith('lib/')) files.putIfAbsent(target, () => '');
          }
        }
      }
    }
    try {
      for (final entry in files.entries) {
        final file = File('${root.path}/${entry.key}');
        file.parent.createSync(recursive: true);
        file.writeAsStringSync(entry.value);
      }
      return checkResolved(
        await resolveDirectory('${root.path}/lib'),
        Inventory(baseline),
        Inventory(trustedBaseline),
      ).violations.map((v) => v.text).toList();
    } finally {
      root.deleteSync(recursive: true);
    }
  }
}
