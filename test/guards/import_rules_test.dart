// Resolving both trees took 296.9 seconds under full-suite contention, just
// under the old five-minute limit. Each phase gets its own ten-minute budget.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import '../support/import_rules.dart';
import '../../tool/borders/check.dart';
import '../../tool/borders/main_entries.dart';
import '../../tool/borders/resolved.dart';

void main() {
  Future<List<String>> check(
    Map<String, String> files, {
    Set<String> baseline = const {},
    Set<String>? trusted,
  }) async => (await ImportRules(
    files,
    baseline: baseline,
    trustedBaseline: trusted ?? baseline,
  ).violations());

  group('production inventories', () {
    late Inventory baseline;
    late Inventory pinned;
    late Set<String> directives;
    late List<Inventory> history;

    setUpAll(() async {
      final elapsed = Stopwatch()..start();
      await (() async {
        baseline = Inventory.parse(
          jsonDecode(File('test/guards/import_baseline.json').readAsStringSync()),
        );
        history = historicalInventories();
        final original = await resolvedPin(
          requiredPairs: baseline.pairs,
          resolveTypes: baseline.typePairs.isNotEmpty,
        );
        directives = original.directives;
        pinned = Inventory(
          original.pairs,
          base: importAnchor,
          typePairs: directives
              .where((d) => d.startsWith('use:'))
              .map((d) => d.substring(4))
              .toSet(),
        );
      })().timeout(const Duration(minutes: 10));
      stderr.writeln('border pin/history phase: ${elapsed.elapsedMilliseconds} ms');
    });

    test(
      'D0 production module map and U00 pinned edges',
      () async {
        final elapsed = Stopwatch()..start();
        final files = await resolveDirectory('lib');
        final report = checkResolved(
          files,
          baseline,
          pinned,
          directives: directives,
          history: history,
        );
        stderr.writeln('border live phase: ${elapsed.elapsedMilliseconds} ms');
        expect(report.violations.map((v) => v.text), isEmpty);
        // Keep the signed roster independent of the policy evaluator. No
        // historical grant should become an exact caller restriction here.
        const locale = 'lib/l10n/locale_controller.dart';
        const generated = 'lib/l10n/app_localizations.dart';
        const adapter = 'lib/data/transfer_container.dart';
        const space = 'lib/data/disk_space.dart';
        const operation = 'lib/data/storage_operation.dart';
        const types = 'lib/data/transfer_types.dart';
        const prefs = 'lib/platform/prefs.dart';
        const live = <String, Set<(String, String)>>{
          prefs: {},
          'lib/platform/vitals_only.dart': {('import', prefs)},
          'lib/l10n/clock_format.dart': {},
          locale: {('import', generated)},
          types: {},
          adapter: {('import', types), ('import', space), ('import', operation)},
          'lib/data/csv_parser.dart': {},
          'lib/platform/coach_defaults.dart': {},
        };
        expect(exactMainEntries, isEmpty);
        expect(mainLeaves, {'lib/models/derivation_identity.dart', ...live.keys});
        expect(mainLeafImports, {
          locale: {generated},
          adapter: {space, operation},
        });
        expect(files, contains(generated));
        // Audit the U37 helpers as they stand. Generated translations can
        // reference further generated units and have no terminal guarantee.
        for (final row in <String, Set<(String, String)>>{
          ...live, space: {}, operation: {},
        }.entries) {
          expect(files, contains(row.key));
          expect({
            for (final edge in files[row.key]!.edges)
              if (edge.to.startsWith('lib/')) (edge.kind, edge.to),
          }, row.value, reason: row.key);
        }
      },
      timeout: const Timeout(Duration(minutes: 10)),
    );
  });

  final forbidden = <String, String>{
    'lib/days/core/rule.dart': "import '../days.dart';",
    'lib/haptics/haptics.dart': "import '../alarms/alarms.dart';",
    'lib/data/new_reader.dart': "import '../days/days.dart';",
    'lib/ble/new_link.dart': "import '../band/band.dart';",
    'lib/compute/new_work.dart': "import '../store/store.dart';",
    'lib/sync/new_sync.dart': "import '../days/days.dart';",
    'lib/alarms/alarms.dart': "import '../haptics/private.dart';",
    'lib/new_main.dart': "import 'days/days.dart';",
    'lib/days/days.dart':
        "import 'package:shared_preferences/shared_preferences.dart';",
    'lib/days/core/sql.dart':
        "import 'package:sqflite_common_ffi/sqflite_ffi.dart';",
    'lib/data/day_label.dart': "import '../days/core/rule.dart';",
    'lib/alarms/core/new.dart': "import '../../wake/core/new.dart';",
    'lib/band/band.dart': "import '../ui2/new_screen.dart';",
  };
  for (final entry in forbidden.entries) {
    test('D0 rejects ${entry.key}: ${entry.value}', () async {
      expect(await check({entry.key: entry.value}), isNotEmpty);
    });
  }
  test(
    'D0 three-file and export detours report the originating main file',
    () async {
      for (final directive in ['import', 'export']) {
        final problems = await check({
          'lib/data/a.dart': "import '../bridge.dart';",
          'lib/bridge.dart': "$directive 'bridge2.dart';",
          'lib/bridge2.dart': "export 'days/days.dart';",
        });
        expect(
          problems,
          contains(
            'main owner detour: lib/data/a.dart -> '
            'lib/bridge.dart -> lib/bridge2.dart -> lib/days/days.dart',
          ),
        );
      }
    },
  );
  test('D0 core closure follows legal core and helper hops', () async {
    final problems = await check({
      'lib/days/core/a.dart': "import '../../band/core/b.dart';",
      'lib/band/core/b.dart': "import '../../data/day_label.dart';",
      'lib/data/day_label.dart': "export '../days/days.dart';",
    });
    expect(
      problems,
      contains(
        'core detour: lib/days/core/a.dart -> '
        'lib/band/core/b.dart -> lib/data/day_label.dart -> lib/days/days.dart',
      ),
    );
  });
  test('D0 main owner use needs a slice entry even via export', () async {
    expect(
      await check({
        'lib/unknown.dart': "import 'facade.dart'; void f()=>owner();",
        'lib/facade.dart': "export 'days/days.dart';",
        'lib/days/days.dart': 'void owner() {}',
      }),
      isNotEmpty,
    );
  });
  test('U00 catches parts and every conditional branch', () async {
    for (final directive in [
      "part '../compute/new.dart';",
      "import 'safe.dart' if (dart.library.io) '../compute/new.dart';",
      "export 'safe.dart' if (dart.library.io) '../compute/new.dart';",
    ]) {
      expect(await check({'lib/data/new.dart': directive}), isNotEmpty);
    }
  });
  test('U00 package alias normalizes to the same local edge', () async {
    expect(
      await check({
        'lib/data/a.dart':
            "import 'package:openstrap_edge/compute/b.dart' as alias;",
      }),
      isNotEmpty,
    );
  });
  test('U00 replacement cannot spend a removed edge', () async {
    final baseline = {'lib/data/a.dart -> lib/compute/old.dart'};
    expect(
      await check({
        'lib/data/a.dart': "import '../compute/old.dart';",
      }, baseline: baseline),
      isEmpty,
    );
    expect(
      await check({
        'lib/data/a.dart': "import '../compute/new.dart';",
      }, baseline: baseline),
      isNotEmpty,
    );
    expect(
      await check({
        'lib/data/new.dart': "import '../compute/old.dart';",
      }, baseline: baseline),
      isNotEmpty,
    );
  });
  test('D0 allows the signed owner directions and sqflite core types', () async {
    expect(
      await check({
        'lib/alarms/alarms.dart': "import '../haptics/haptics.dart';",
        'lib/haptics/haptics.dart': "import '../band/band.dart';",
        'lib/days/core/day.dart':
            "import 'package:sqflite/sqflite.dart' show Transaction, Database; import '../../data/day_label.dart';",
        'lib/data/day_label.dart': "import 'package:clock/clock.dart';",
      }),
      isEmpty,
    );
  });
  test(
    'D0 sqflite core allowance does not allow opening or an opener alias',
    () async {
      for (final body in [
        "void wrong() async { openDatabase('wrong'); }",
        'final opener = sql.openDatabase;',
      ]) {
        expect(
          await check({
            'lib/days/core/a.dart':
                "import 'package:sqflite/sqflite.dart' as sql; $body",
          }),
          isNotEmpty,
        );
      }
    },
  );
  // Resolve one owner's matrix per test so the full matrix cannot exhaust
  // the ordinary fixture timeout on a contended runner.
  for (final entry in ownerImports.entries) {
    test('D0 ${entry.key} follows its selected allowed modules', () async {
      for (final target in modules.difference({entry.key, 'permits'})) {
        final problems = await check({
          'lib/${entry.key}/${entry.key}.dart':
              "import '../$target/$target.dart';",
        });
        expect(
          problems.isEmpty,
          entry.value.contains(target),
          reason: '${entry.key} -> $target',
        );
      }
    });
  }
  test('D0 scanner ignores commented and string-shaped directives', () async {
    expect(
      await check({
        'lib/data/a.dart': r"""
      // import '../compute/a.dart';
      const text = "export '../compute/b.dart';";
    """,
      }),
      isEmpty,
    );
  });
}
