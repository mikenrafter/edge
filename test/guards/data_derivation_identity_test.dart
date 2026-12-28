import 'dart:io';

import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final path in [
    'lib/data/db.dart',
    'lib/data/activity_store.dart',
    'lib/data/local_repository_impl.dart',
    'lib/data/substrate_archive.dart',
  ]) {
    test('U01b $path gets algorithm identity from the core leaf', () {
      final imports = parseString(
        content: File(path).readAsStringSync(),
      ).unit.directives.whereType<ImportDirective>().toList();
      expect(
        imports.any(
          (d) => d.uri.stringValue == '../store/core/derivation_identity.dart',
        ),
        isTrue,
        reason: 'Data must reach the identity without the compute engine.',
      );
      for (final directive in imports.where(
        (d) => d.uri.stringValue == '../compute/derivation_engine.dart',
      )) {
        final shows = directive.combinators.whereType<ShowCombinator>();
        final hides = directive.combinators.whereType<HideCombinator>();
        final excluded = hides.any(
          (c) => c.hiddenNames.any((n) => n.name == 'kAlgoVersion'),
        );
        final notShown = shows.isNotEmpty &&
            shows.every(
              (c) => c.shownNames.every((n) => n.name != 'kAlgoVersion'),
            );
        expect(
          excluded || notShown,
          isTrue,
          reason: 'Any remaining engine import must exclude its identity shim.',
        );
      }
    });
  }
}
