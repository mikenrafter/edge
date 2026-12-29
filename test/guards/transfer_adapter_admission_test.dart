import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../tool/borders/engine.dart';
import '../support/resolved_fixture.dart';

const _adapter = 'lib/data/transfer_container.dart';
const _helpers = ['disk_space.dart', 'storage_operation.dart'];

void main() {
  // why: owner U37-TRANSFER-ADMISSION permits only this IO adapter (scope202/315).
  // catches: direct permission that fails to carry the import-feature re-export.
  test('U37 adapter import and re-export remain usable through welcome', () async {
    for (final directive in ['import', 'export']) {
      await checkResolvedFixture({
        'import/import_container.dart': "$directive '../data/transfer_container.dart';",
        'data/transfer_container.dart': 'class Transfer {}',
      }, false);
    }
    await checkResolvedFixture({
      'ui2/onboarding/welcome.dart':
          "import '../../import/import_container.dart'; Transfer value()=>Transfer();",
      'import/import_container.dart': "export '../data/transfer_container.dart';",
      'data/transfer_container.dart': 'class Transfer {}',
    }, false, baseline: {
      // This first hop already exists at the immutable pin; only the leaf hop is new.
      'edges': {
        'lib/ui2/onboarding/welcome.dart': ['lib/import/import_container.dart'],
      },
    }, pinned: {
      'edges': {
        'lib/ui2/onboarding/welcome.dart': ['lib/import/import_container.dart'],
      },
    });
  });

  // why: only the adapter may import the two storage collaborators.
  // catches: admitting the adapter while the ordinary leaf-purity rule rejects its helpers.
  test('U37 adapter can import both declared helpers', () async {
    await checkResolvedFixture({
      'data/transfer_container.dart':
          "import 'disk_space.dart'; import 'storage_operation.dart';",
      for (final helper in _helpers) 'data/$helper': 'class Helper {}',
    }, false);
  });

  // why: helper permissions must not become general UI/main imports.
  // catches: adding the collaborators themselves to mainLeaves.
  test('U37 helpers cannot be reached by a fresh UI or main shortcut', () async {
    for (final caller in ['ui2/fresh.dart', 'fresh.dart']) {
      for (final helper in _helpers) {
        await checkResolvedFixture({
          caller: "import 'package:openstrap_edge/data/$helper';",
          'data/$helper': 'class Helper {}',
        }, true, rule: 'main', from: 'lib/$caller', to: 'lib/data/$helper',
            reason: 'new main cross-folder edge');
      }
    }
  });

  // why: a collaborator import is implementation permission, not public API.
  // catches: applying the closed set equally to imports and exports.
  test('U37 adapter cannot re-export either helper', () async {
    for (final helper in _helpers) {
      await checkResolvedFixture({
        'data/transfer_container.dart': "export '$helper';",
        'data/$helper': 'class Helper {}',
      }, true, rule: 'main', from: _adapter, to: 'lib/data/$helper',
          reason: 'signed leaf reaches app');
    }
  });

  // why: the adapter cannot recover its previous feature dependency or widen its set.
  // catches: exempting all data/ imports, or trusting a legacy edge from a leaf.
  test('U37 adapter refuses reverse and third local dependencies', () async {
    for (final target in ['lib/import/other.dart', 'lib/data/db.dart']) {
      await checkResolvedFixture({
        'data/transfer_container.dart': "import 'package:openstrap_edge/${target.substring(4)}';",
        target.substring(4): 'class Other {}',
      }, true, rule: 'main', from: _adapter, to: target,
          reason: 'signed leaf reaches app');
    }
  });

  // why: the declaration belongs to one file, not every admitted or nearby data leaf.
  // catches: a shared global collaborator list instead of a per-leaf closed set.
  test('U37 another data leaf cannot borrow the adapter dependency set', () async {
    for (final helper in _helpers) {
      await checkResolvedFixture({
        'data/csv_parser.dart': "import '$helper';",
        'data/$helper': 'class Helper {}',
      }, true, rule: 'main', from: 'lib/data/csv_parser.dart', to: 'lib/data/$helper',
          reason: 'signed leaf reaches app');
    }
    await checkResolvedFixture({
      'import/caller.dart': "import '../data/other.dart';",
      'data/other.dart': "import 'disk_space.dart';",
      'data/disk_space.dart': 'class Helper {}',
    }, true, rule: 'main', from: 'lib/import/caller.dart', to: 'lib/data/other.dart',
        reason: 'new main cross-folder edge');
  });

  // why: production must use the exact collaborator set, not merely pass a permissive fixture.
  // catches: a missing/extra helper, or quietly making either collaborator a leaf.
  test('U37 production adapter has exactly the declared local collaborators', () {
    final file = File(_adapter);
    expect(file.existsSync(), isTrue);
    final unit = parseString(content: file.readAsStringSync()).unit;
    final local = unit.directives.whereType<ImportDirective>()
        .map((d) => resolveTarget(_adapter, d.uri.stringValue!))
        .where((target) => target.startsWith('lib/')).toSet();
    expect(local, {
      'lib/data/transfer_types.dart',
      for (final helper in _helpers) 'lib/data/$helper',
    });
    expect(mainLeaves, contains(_adapter));
    // U27 adds a private import for locale only. The adapter keeps both helpers.
    expect(mainLeafImports.keys, unorderedEquals([
      _adapter,
      'lib/l10n/locale_controller.dart',
    ]));
    expect(mainLeafImports[_adapter], {
      for (final helper in _helpers) 'lib/data/$helper',
    });
    for (final helper in _helpers) {
      expect(mainLeaves, isNot(contains('lib/data/$helper')));
    }
  });
}
