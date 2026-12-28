import 'package:flutter_test/flutter_test.dart';
import '../../tool/borders/engine.dart' show mainLeaves;
import '../support/resolved_fixture.dart';

void main() {
  for (final name in ['prefs', 'vitals_only']) {
    test('U26 main caller can import signed platform/$name', () async {
      await checkResolvedFixture({
        'data/caller.dart': "import '../platform/$name.dart';",
        'platform/prefs.dart': 'class Prefs {}',
        'platform/vitals_only.dart': "import 'prefs.dart'; class Vitals {}",
      }, false);
    });
  }

  for (final leaf in mainLeaves) {
    for (final directive in ['import', 'export']) {
      test('$leaf rejects a credited app $directive', () async {
        final inventory = {
          'edges': {
            leaf: ['lib/state/app_state.dart'],
          },
          'directives': [
            {
              'from': leaf,
              'to': 'lib/state/app_state.dart',
              'kind': directive,
            },
          ],
        };
        await checkResolvedFixture(
          {
            leaf.substring(4):
                "$directive 'package:openstrap_edge/state/app_state.dart';",
            'state/app_state.dart': 'class AppState {}',
          },
          true,
          baseline: inventory,
          pinned: inventory,
          rule: 'main',
          from: leaf,
          to: 'lib/state/app_state.dart',
          reason: 'signed leaf reaches app',
        );
      });
    }
  }

  test('U26 does not admit core to noncore', () async {
    await checkResolvedFixture(
      {
        'store/core/caller.dart': "import '../../platform/prefs.dart';",
        'platform/prefs.dart': 'class Prefs {}',
      },
      true,
      from: 'lib/store/core/caller.dart',
      to: 'lib/platform/prefs.dart',
      reason: 'core reaches non-core',
    );
  });

  test('U26 preserves private owner access refusal', () async {
    await checkResolvedFixture(
      {
        'data/caller.dart': "import '../days/private.dart';",
        'days/private.dart': 'class Private {}',
      },
      true,
      rule: 'owner-visibility',
      from: 'lib/data/caller.dart',
      to: 'lib/days/private.dart',
      reason: 'private owner',
    );
  });

  test('U26 does not hide an owner behind a signed leaf facade', () async {
    await checkResolvedFixture(
      {
        'data/caller.dart':
            "import '../platform/prefs.dart'; Owned value()=>Owned();",
        'platform/prefs.dart': "export '../days/days.dart';",
        'days/days.dart': 'class Owned {}',
      },
      true,
      from: 'lib/data/caller.dart',
      to: 'lib/days/days.dart',
      reason: 'main owner detour',
    );
  });

  test('U26 does not admit another platform file', () async {
    await checkResolvedFixture(
      {
        'data/caller.dart': "import '../platform/x.dart';",
        'platform/x.dart': 'class X {}',
      },
      true,
      rule: 'main',
      from: 'lib/data/caller.dart',
      to: 'lib/platform/x.dart',
      reason: 'new main cross-folder edge',
    );
  });
}
