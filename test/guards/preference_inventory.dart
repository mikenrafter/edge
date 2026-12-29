// Run with the Dart SDK so package resolution uses the same SDK as analysis.
import 'dart:io';

import 'package:analyzer/dart/analysis/analysis_context_collection.dart';
import 'package:analyzer/dart/analysis/results.dart';
import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/dart/element/element.dart';

// The plugin is a separate package. Read its actual literal inventory without
// adding a dependency from the app to the analyzer plugin.
Set<String> readLegacyOpeners() {
  final source = File('tool/storage_rules/lib/legacy_preferences.dart');
  final declarations = parseString(
    content: source.readAsStringSync(),
  ).unit.declarations;
  final variable = declarations
      .whereType<TopLevelVariableDeclaration>()
      .expand((d) => d.variables.variables)
      .singleWhere((v) => v.name.lexeme == 'legacyOpeners');
  final literal = variable.initializer as SetOrMapLiteral;
  return {for (final e in literal.elements) (e as SimpleStringLiteral).value};
}

class _Opens extends RecursiveAstVisitor<void> {
  bool seen = false;
  @override
  void visitComment(Comment node) {}
  @override
  void visitSimpleIdentifier(SimpleIdentifier node) {
    final method = node.element;
    if (method is MethodElement &&
        method.name == 'getInstance' &&
        method.enclosingElement?.name == 'SharedPreferences' &&
        method.library.uri.toString().startsWith(
          'package:shared_preferences/',
        )) {
      seen = true;
    }
  }
}

Future<void> main() async {
  final root = Directory('lib').absolute;
  final contexts = AnalysisContextCollection(includedPaths: [root.path]);
  try {
    final live = <String>{};
    for (final f
        in root
            .listSync(recursive: true, followLinks: false)
            .whereType<File>()) {
      if (!f.path.endsWith('.dart') ||
          !f.readAsStringSync().contains('getInstance')) {
        continue;
      }
      final result =
          await contexts
                  .contextFor(f.path)
                  .currentSession
                  .getResolvedUnit(f.path)
              as ResolvedUnitResult;
      final visitor = _Opens();
      result.unit.accept(visitor);
      if (visitor.seen) live.add(f.path.substring(root.path.length + 1));
    }
    final expected = {...readLegacyOpeners(), 'store/settings_store.dart'};
    if (live.length != expected.length || !live.containsAll(expected)) {
      throw StateError(
        'New preference openers ${live.difference(expected)}, retire ${expected.difference(live)}',
      );
    }
    stdout.writeln('Resolved physical preference openers: ${live.length}');
  } finally {
    await contexts.dispose();
  }
}
