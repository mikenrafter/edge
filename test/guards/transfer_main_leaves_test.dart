import 'package:flutter_test/flutter_test.dart';
import '../support/resolved_fixture.dart';

void main() {
  for (final leaf in [
    'lib/data/transfer_types.dart',
    'lib/data/csv_parser.dart',
    'lib/platform/coach_defaults.dart',
  ]) {
    test('U37 main may import or re-export $leaf', () async {
      for (final directive in ['import', 'export']) {
        await checkResolvedFixture({
          'import/caller.dart': "$directive 'package:openstrap_edge/${leaf.substring(4)}';",
          leaf.substring(4): 'class Value {}',
        }, false);
      }
    });
    for (final directive in ['import', 'export']) {
      test('$leaf refuses a credited app $directive', () async {
        final inventory = {
          'edges': {leaf: ['lib/state/app_state.dart']},
          'directives': [
            {'from': leaf, 'to': 'lib/state/app_state.dart', 'kind': directive},
          ],
        };
        await checkResolvedFixture({
          leaf.substring(4): "$directive '../state/app_state.dart';",
          'state/app_state.dart': 'class AppState {}',
        }, true, baseline: inventory, pinned: inventory, rule: 'main',
            from: leaf, to: 'lib/state/app_state.dart', reason: 'signed leaf reaches app');
      });
    }
    test('U37 does not make $leaf a core', () async {
      await checkResolvedFixture({
        'store/core/caller.dart': "import 'package:openstrap_edge/${leaf.substring(4)}';",
        leaf.substring(4): 'class Value {}',
      }, true, from: 'lib/store/core/caller.dart', to: leaf,
          reason: 'core reaches non-core');
    });
    test('U37 $leaf cannot hide an owner facade', () async {
      await checkResolvedFixture({
        'import/caller.dart': "import 'package:openstrap_edge/${leaf.substring(4)}'; Owned value()=>Owned();",
        leaf.substring(4): "export '../days/days.dart';",
        'days/days.dart': 'class Owned {}',
      }, true, from: 'lib/import/caller.dart', to: 'lib/days/days.dart',
          reason: 'main owner detour');
    });
  }
  test('U37 admits no other data helper', () async {
    await checkResolvedFixture({
      'import/caller.dart': "import '../data/other.dart';",
      'data/other.dart': 'class Other {}',
    }, true, rule: 'main', from: 'lib/import/caller.dart', to: 'lib/data/other.dart',
        reason: 'new main cross-folder edge');
  });
}
