import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../../tool/borders/main_entries.dart';
import '../support/main_entry_fixture.dart';

const _reader = 'lib/example/reader.dart';
const _hub = 'lib/example/hub.dart';
const _a = 'lib/example/a.dart';
const _b = 'lib/example/b.dart';
const _page = 'lib/example/page.dart';

const _entry = MainEntry(
  path: _reader,
  decision: 'fixture',
  callers: ExactCallers(
    direct: {(_hub, 'export')},
    visibleRoutes: [
      [(_a, 'export', _hub), (_hub, 'export', _reader)],
      [(_b, 'export', _hub), (_hub, 'export', _reader)],
      [(_page, 'import', _a), (_a, 'export', _hub), (_hub, 'export', _reader)],
    ],
  ),
  dependencies: ClosedLocal({_reader: {}}),
);

Future<void> _routes(
  String first,
  List<String>? bad, {
  bool cycle = false,
}) async {
  final violations = await checkEntries(
    {
      _page: first,
      _a: "export 'hub.dart';",
      _b: "export 'hub.dart';",
      _hub: "export 'reader.dart'; ${cycle ? "export 'a.dart';" : ''}",
      _reader: 'class Value {}',
    },
    entries: [_entry],
  );
  final page = violations.where((v) => v.from == _page && v.to == _reader);
  if (bad == null) {
    expect(violations, isEmpty);
  } else {
    expect(page.single.reason, 'undeclared visible main entry route');
    expect(page.single.via, bad);
  }
}

void main() {
  test('visible_forwarding_requires_the_whole_signed_route', () async {
    await _routes("import 'a.dart' show Value;", null);
    await _routes("import 'b.dart' hide Value;", null);
    await _routes("import 'b.dart' show Value;", [_page, _b, _hub, _reader]);
    await _routes("export 'a.dart';", [_page, _a, _hub, _reader]);
    const middle = 'lib/example/extra.dart';
    final errors = await checkEntries(
      {
        _page: "import 'extra.dart';",
        middle: "export 'a.dart';",
        _a: "export 'hub.dart';",
        _hub: "export 'reader.dart';",
        _reader: 'class Value {}',
      },
      entries: [_entry],
    );
    expect(errors.singleWhere((v) => v.from == _page).via, [
      _page,
      middle,
      _a,
      _hub,
      _reader,
    ]);
  });

  test('converging_routes_do_not_hide_the_bad_path', () async {
    for (final reverse in [false, true]) {
      final imports = ["import 'a.dart';", "import 'b.dart';"];
      final source = (reverse ? imports.reversed : imports).join(' ');
      await _routes(source, [_page, _b, _hub, _reader], cycle: true);
    }
  });

  test('a visible grant never legalizes a forbidden first hop', () async {
    const ui = 'lib/ui2/view.dart';
    const entry = MainEntry(
      path: _reader,
      decision: 'fixture',
      callers: ExactCallers(
        direct: {(_hub, 'export')},
        visibleRoutes: [
          [(ui, 'import', _hub), (_hub, 'export', _reader)],
        ],
      ),
      dependencies: ClosedLocal({_reader: {}}),
    );
    const files = {
      ui: "import '../example/hub.dart';",
      _hub: "export 'reader.dart';",
      _reader: 'class Value {}',
    };
    final errors = await checkEntries(files, entries: [entry]);
    expect(errors.single.to, _hub);
    expect(errors.single.reason, 'new main cross-folder edge');
    expect(
      await checkEntries(files, entries: [entry], baseline: {'$ui -> $_hub'}),
      isEmpty,
    );
  });

  test('pinned_first_hop_cannot_expose_private_helper', () async {
    const ui = 'lib/ui2/view.dart';
    const facade = 'lib/data/facade.dart';
    for (final helper in [
      'disk_space',
      'storage_operation',
      'transfer_container',
    ]) {
      for (final kind in ['import', 'export']) {
        final target = 'lib/data/$helper.dart';
        final errors = await checkEntries(
          {
            ui: "import '../data/facade.dart';",
            facade: "$kind '$helper.dart';",
            target: 'class Visible {}',
          },
          baseline: {'$ui -> $facade'},
        );
        if (kind == 'export' && helper != 'transfer_container') {
          expect(errors.single.via, [ui, facade, target]);
          expect(errors.single.reason, 'new main cross-folder edge');
        } else {
          expect(errors, isEmpty);
        }
      }
    }
  });

  for (final kind in ['import', 'export']) {
    test('the CLI checks $kind for both signed private dependencies', () async {
      final root = await Directory.systemTemp.createTemp('main-entry-cli-');
      addTearDown(() => root.delete(recursive: true));
      final baseline = File('${root.path}/empty.json')..writeAsStringSync('[]');
      const locale = 'lib/l10n/locale_controller.dart';
      const generated = 'lib/l10n/app_localizations.dart';
      const adapter = 'lib/data/transfer_container.dart';
      const space = 'lib/data/disk_space.dart';
      final files = {
        locale: "$kind 'app_localizations.dart';",
        generated: "import 'generated_en.dart'; class Translation {}",
        'lib/l10n/generated_en.dart': 'class English {}',
        adapter: "$kind 'disk_space.dart';",
        space: 'class Space {}',
        'lib/l10n/clock_format.dart': "export 'locale_controller.dart';",
        'lib/ui2/fresh.dart':
            "import '../l10n/clock_format.dart' hide Translation; import '../data/transfer_container.dart' hide Space;",
      };
      for (final entry in files.entries) {
        File('${root.path}/${entry.key}')
          ..createSync(recursive: true)
          ..writeAsStringSync(entry.value);
      }
      final result = await Process.run('dart', [
        '--packages=.dart_tool/package_config.json',
        'tool/check_borders.dart',
        '--lib',
        '${root.path}/lib',
        '--baseline',
        baseline.path,
        '--json',
      ]);
      expect(
        result.exitCode,
        kind == 'import' ? 0 : 1,
        reason: result.stderr.toString(),
      );
      final violations =
          jsonDecode(result.stdout as String)['violations'] as List;
      expect(
        violations.map((v) => v['via']),
        unorderedEquals([
          if (kind == 'export') ...[
            [locale, generated],
            [adapter, space],
          ],
        ]),
      );
    });
  }

  test('u37_migration_keeps_the_existing_decisions', () async {
    const adapter = 'lib/data/transfer_container.dart';
    const helper = 'lib/data/disk_space.dart';
    const barrel = 'lib/import/import_container.dart';
    const welcome = 'lib/ui2/onboarding/welcome.dart';
    const files = {
      adapter: "import 'disk_space.dart'; class Inflate {}",
      helper: "import 'internal.dart'; class Space {}",
      'lib/data/internal.dart': 'class Private {}',
      'lib/data/unrelated.dart': "import 'disk_space.dart';",
      'lib/data/db.dart': "import 'transfer_container.dart';",
      barrel:
          "import '../data/transfer_container.dart'; export '../data/transfer_container.dart' show Inflate;",
      welcome: "import '../../import/import_container.dart';",
      'lib/ui2/fresh.dart': "import '../data/transfer_container.dart';",
      'lib/import/noop_backup_import.dart': "import 'import_container.dart';",
      'lib/import/noop_import.dart': "import 'import_container.dart';",
      'lib/import/own_export_import.dart': "import 'import_container.dart';",
      'lib/import/whoop_import.dart': "import 'import_container.dart';",
    };
    const baseline = {'$welcome -> $barrel'};
    expect(await checkEntries(files, baseline: baseline), isEmpty);
    for (final (from, source, reason) in [
      (adapter, "export 'disk_space.dart';", 'signed leaf reaches app'),
      (
        'lib/ui2/fresh.dart',
        "import '../data/disk_space.dart';",
        'new main cross-folder edge',
      ),
    ]) {
      final errors = await checkEntries({
        ...files,
        from: source,
      }, baseline: baseline);
      final v = errors.singleWhere((v) => v.from == from && v.to == helper);
      expect(v.via, [from, helper]);
      expect(v.reason, reason);
    }
  });
}
