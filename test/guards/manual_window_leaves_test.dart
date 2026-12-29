import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:flutter_test/flutter_test.dart';

CompilationUnit _read(String path) =>
    parseString(content: File('lib/$path.dart').readAsStringSync()).unit;

void main() {
  test('manual_and_nap_policy_have_one_core_owner', () {
    const leaves = {
      'manual_session': 'manual_window',
      'nap_edits': 'nap_edits',
      'accepted_naps': 'accepted_naps',
    };
    for (final entry in leaves.entries) {
      final facade = _read('compute/${entry.key}');
      final path = '../days/core/${entry.value}.dart';
      final exports = facade.directives.whereType<ExportDirective>();
      expect(
        exports.where(
          (e) => e.uri.stringValue == path && e.combinators.isEmpty,
        ),
        hasLength(1),
        reason: path,
      );
      if (entry.key != 'manual_session') {
        expect(facade.declarations, isEmpty);
      }
      final leaf = _read('days/core/${entry.value}');
      expect(
        leaf.directives.map((d) => d.toSource()),
        entry.key == 'accepted_naps' ? ["import 'nap_edits.dart';"] : isEmpty,
      );
    }

    // The remaining compute dependency can shrink as workout commands move.
    // An unrestricted import would also expose the policy compatibility export.
    const operations = {
      'manualSessionId',
      'computeManualSessionStats',
      'buildManualSessionRow',
      'supersededSuggestionIds',
      'reconcileSessionScore',
    };
    for (final file in [
      'activity_store',
      'db',
      'local_repository',
      'local_repository_impl',
    ]) {
      final imports = _read(
        'data/$file',
      ).directives.whereType<ImportDirective>();
      for (final directive in imports) {
        final uri = directive.uri.stringValue!;
        if (!leaves.keys.any((name) => uri.endsWith('/compute/$name.dart'))) {
          continue;
        }
        expect(file, 'local_repository_impl', reason: uri);
        expect(uri, endsWith('/compute/manual_session.dart'));
        final shows = directive.combinators.whereType<ShowCombinator>();
        expect(shows, hasLength(1));
        expect(
          shows.single.shownNames.map((n) => n.name),
          everyElement(isIn(operations)),
        );
      }
    }
  });
}
