import 'package:flutter_test/flutter_test.dart';

import '../../tool/borders/engine.dart';
import '../../tool/borders/main_entries.dart';
import '../support/main_entry_fixture.dart';

const _root = 'lib/example/reader.dart';
const _caller = 'lib/example/view.dart';
const _helper = 'lib/example/codec.dart';
const _other = 'lib/example/other.dart';
const _entry = MainEntry(
  path: _root,
  decision: 'fixture',
  callers: ExactCallers(
    direct: {(_caller, 'import'), ('lib/ui2/page.dart', 'import')},
  ),
  dependencies: ClosedLocal({
    _root: {('import', _helper), ('import', 'lib/example/settings.dart')},
    _helper: {},
    'lib/example/settings.dart': {},
  }),
);

MainEntry _custom(String root, Map<String, Set<(String, String)>> rows) =>
    MainEntry(
      path: root,
      decision: 'fixture',
      callers: const ExactCallers(direct: {}),
      dependencies: ClosedLocal(rows),
    );

void main() {
  test('undeclared_main_caller_cannot_use_exact_entry', () async {
    final errors = await checkEntries(
      {
        _root: 'class Value {}',
        _caller: "import 'reader.dart';",
        'lib/example/stranger.dart': "import 'reader.dart';",
      },
      entries: [_entry],
    );
    expect(errors.map((v) => (v.from, v.to, v.reason)), [
      ('lib/example/stranger.dart', _root, 'undeclared main entry import'),
    ]);
    const ui = 'lib/ui2/extra.dart';
    final other = await checkEntries(
      {
        _root: 'class Value {}',
        _caller: "export 'reader.dart';",
        ui: "import '../example/reader.dart';",
        'lib/ui2/fresh.dart': "import '../example/reader.dart';",
        'lib/ui2/page.dart': "import '../example/reader.dart';",
      },
      entries: [_entry],
      baseline: {'$ui -> $_root'},
    );
    expect(
      other.map((e) => (e.from, e.to, e.reason)),
      unorderedEquals([
        (_caller, _root, 'undeclared main entry export'),
        (ui, _root, 'undeclared main entry import'),
        ('lib/ui2/fresh.dart', _root, 'undeclared main entry import'),
      ]),
    );
  });

  test('private_import_outside_closed_set_fails', () async {
    const files = {
      _helper: 'class Codec {}',
      'lib/example/settings.dart': 'class Settings {}',
      _other: 'class Other {}',
      _caller: 'class View {}',
    };
    final second = _custom('lib/example/report.dart', {
      'lib/example/report.dart': {('import', _other)},
      _other: {},
    });
    const allowed = "import 'codec.dart'; import 'settings.dart';";
    expect(
      await checkEntries({...files, _root: allowed}, entries: [_entry, second]),
      isEmpty,
    );
    for (final (directive, target) in [
      ("import 'other.dart';", _other),
      ("import 'package:openstrap_edge/example/other.dart';", _other),
      ("import 'view.dart';", _caller),
      ("export 'codec.dart';", _helper),
    ]) {
      final errors = await checkEntries(
        {...files, _root: '$allowed $directive'},
        entries: [_entry, second],
        baseline: {'$_root -> $target'},
      );
      final v = errors.singleWhere((v) => v.from == _root && v.to == target);
      expect(v.via, [_root, target]);
      expect(v.reason, 'undeclared ${directive.split(" ").first} from $_root');
    }
  });

  test('private_second_hop_cannot_return_to_caller', () async {
    for (final target in [_caller, _other]) {
      final errors = await checkEntries(
        {
          _root: "import 'codec.dart';",
          _helper: "import '${target.split('/').last}';",
          target: 'class Other {}',
        },
        entries: [_entry],
        baseline: {'$_root -> $_helper', '$_helper -> $target'},
      );
      expect(errors.single.via, [_root, _helper, target]);
      expect(errors.single.reason, 'undeclared import from $_helper');
    }
    final cycle = _custom(_root, {
      _root: {('import', _helper)},
      _helper: {('import', _other)},
      _other: {('import', _helper)},
    });
    expect(
      await checkEntries(
        {
          _root: "import 'codec.dart';",
          _helper: "import 'other.dart';",
          _other: "import 'codec.dart';",
        },
        entries: [cycle],
      ),
      isEmpty,
    );
  });

  test(
    'a declared public dependency keeps its own caller and local rules',
    () async {
      final caller = _custom(_caller, {
        _caller: {('import', _root)},
      });
      const source = {
        _caller: "import 'reader.dart';",
        _root: "import 'codec.dart';",
        _helper: 'class Codec {}',
      };
      expect(await checkEntries(source, entries: [caller, _entry]), isEmpty);
      final leaked = await checkEntries(
        {...source, _helper: "import 'other.dart';", _other: ''},
        entries: [caller, _entry],
      );
      expect(leaked.single.via, [_root, _helper, _other]);
      const signed = 'lib/platform/prefs.dart';
      final errors = await checkEntries(
        {signed: "import '../example/reader.dart';", _root: ''},
        entries: [_entry],
      );
      expect(
        errors.map((v) => v.reason),
        unorderedEquals([
          'signed leaf reaches app',
          'undeclared main entry import',
        ]),
      );
    },
  );

  test('entry_policy_cannot_override_other_borders', () async {
    const core = 'lib/days/core/use.dart';
    const owner = 'lib/days/use.dart';
    const entries = [_entry];
    final errors = await checkEntries({
      _root:
          "import '../app_owners.dart'; import '../days/core/transaction_hooks.dart';",
      core: "import '../../example/reader.dart';",
      owner: "import '../example/reader.dart';",
      _caller: "import 'reader.dart' if (dart.library.io) 'reader.dart';",
      'lib/app_owners.dart': 'class Owners {}',
      'lib/days/core/transaction_hooks.dart': 'class Hook {}',
    }, entries: entries);
    expect(
      errors.map((v) => v.reason),
      containsAll([
        'unlisted startup assembly',
        'main reaches hook implementation',
        'core reaches non-core',
        'owner module border',
        'conditional directives require a future plan change',
      ]),
    );
    const pair = '$_caller -> $_root';
    final retired = await checkEntries(
      {_root: '', _caller: "import 'reader.dart';"},
      entries: entries,
      baseline: {pair},
      pin: BorderPin({pair}, retired: {pair}),
    );
    expect(retired.single.rule, 'baseline-addition');
    final part = await checkEntries({
      _root: "part 'codec.dart';",
      _helper: "part of 'reader.dart';",
    }, entries: entries);
    expect(
      part.any(
        (v) => v.from == _root && v.reason == 'undeclared part from $_root',
      ),
      isTrue,
    );
    final unsupported = await checkEntries(
      {_root: "import 'codec.dart';", _other: 'class Other {}'},
      entries: entries,
      link: (_helper, 'other.dart'),
    );
    expect(unsupported.map((v) => v.rule), contains('unsupported-source'));
  });

  test('invalid and contradictory policies fail before walking', () async {
    for (final entries in [
      [_entry, _entry],
      [
        _entry,
        _custom(_helper, {_helper: {}}),
      ],
      [
        _custom(_root, {
          _root: {('import', _helper)},
        }),
      ],
      [
        _custom(_root, {_root: {}, _helper: {}}),
      ],
      [
        _custom(_root, {
          _root: {('export', _helper)},
          _helper: {},
        }),
      ],
      [
        _custom(_root, {
          _root: {('part', _other)},
          _other: {},
        }),
      ],
      for (final path in [
        'lib/example/*.dart',
        'lib/example/../extra.dart',
        'lib/days/entry.dart',
        'lib/app_owners.dart',
        'lib/l10n/locale_controller.dart',
        'lib/l10n/app_localizations.dart',
        'lib/data/day_label.dart',
      ])
        [
          _custom(path, {path: {}}),
        ],
      [
        const MainEntry(
          path: _root,
          decision: 'fixture',
          callers: ExactCallers(
            direct: {},
            visibleRoutes: [
              [(_caller, 'import', _other), (_other, 'import', _root)],
            ],
          ),
          dependencies: ClosedLocal({_root: {}}),
        ),
      ],
    ]) {
      await expectLater(
        checkEntries({_root: ''}, entries: entries),
        throwsArgumentError,
      );
    }
  });

  test('u27_fixture_separates_generated_import_from_public_api', () async {
    const root = 'lib/example/locale.dart';
    const gen = 'lib/example/generated.dart';
    const clock = 'lib/example/clock.dart';
    final entries = [
      _custom(root, {
        root: {('import', gen)},
        gen: {},
      }),
      _custom(clock, {clock: {}}),
    ];
    const files = {
      root: "import 'generated.dart';",
      gen: 'class Translations {}',
      clock: 'class Clock {}',
    };
    expect(await checkEntries(files, entries: entries), isEmpty);
    for (final (extra, via) in [
      ({root: "export 'generated.dart';"}, [root, gen]),
      ({root: "import 'clock.dart';"}, [root, clock]),
      ({_caller: "import 'locale.dart';"}, [_caller, root]),
      ({gen: "import 'other.dart';", _other: ''}, [root, gen, _other]),
    ]) {
      final errors = await checkEntries({...files, ...extra}, entries: entries);
      expect(errors.map((v) => v.via), contains(equals(via)));
    }
    final missing = await checkEntries({root: files[root]!}, entries: entries);
    expect(
      missing.any(
        (v) =>
            v.from == root &&
            v.to == gen &&
            v.reason == 'unresolvable local URI',
      ),
      isTrue,
    );
  });
}
