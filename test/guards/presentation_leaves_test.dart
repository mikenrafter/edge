import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../tool/borders/engine.dart';
import '../support/resolved_fixture.dart';

const _clock = 'lib/l10n/clock_format.dart';
const _locale = 'lib/l10n/locale_controller.dart';
const _generated = 'lib/l10n/app_localizations.dart';

void main() {
  test('U27 signs only the two presentation leaves and one private import', () {
    expect(
      mainLeaves.where((p) => p.startsWith('lib/l10n/')),
      unorderedEquals([_clock, _locale]),
    );
    expect(mainLeafImports[_clock], isNull);
    expect(mainLeafImports[_locale], {_generated});
    for (final leaf in [_clock, _locale]) {
      final source = File(leaf).readAsStringSync();
      final unit = parseString(content: source).unit;
      final local = <String>[];
      for (final d in unit.directives.whereType<UriBasedDirective>()) {
        expect(d, isA<ImportDirective>());
        final directive = d as ImportDirective;
        expect(directive.configurations, isEmpty);
        final target = resolveTarget(leaf, directive.uri.stringValue!);
        if (target.startsWith('lib/')) local.add(target);
      }
      expect(local, leaf == _clock ? isEmpty : equals([_generated]));
    }
  });

  test('presentation_imports_do_not_return_to_state', () {
    for (final leaf in [_clock, _locale]) {
      expect(
        File(leaf.replaceFirst('/l10n/', '/state/')).existsSync(),
        isFalse,
      );
    }
    final types = {
      'ClockFormatController': _clock,
      'ClockMaterialLocalizationsDelegate': _clock,
      'LocaleController': _locale,
    };
    final files = Directory('lib')
        .listSync(recursive: true, followLinks: false)
        .whereType<File>()
        .where((file) => file.path.endsWith('.dart'));
    final owners = <String, List<String>>{};
    for (final file in files) {
      final text = file.readAsStringSync();
      if (!types.keys.any(text.contains)) continue;
      for (final node in parseString(
        content: text,
      ).unit.declarations.whereType<ClassDeclaration>()) {
        final name = node.namePart.typeName.lexeme;
        if (types.containsKey(name)) (owners[name] ??= []).add(file.path);
      }
    }
    expect(owners, {
      for (final e in types.entries) e.key: [e.value],
    });
    final root = File('lib/app.dart').readAsStringSync();
    expect(
      'ClockMaterialLocalizationsDelegate('.allMatches(root),
      hasLength(1),
    );
    expect('.useForPresentation()'.allMatches(root), hasLength(1));
  });

  for (final kind in ['import', 'export']) {
    for (final (target, generated) in [
      (_generated, true),
      ('lib/l10n/app_localizations_en.dart', true),
      (_clock, false),
      (_locale, false),
      ('lib/l10n/date_text.dart', false),
      ('lib/l10n/app_localizations_controller.dart', false),
    ]) {
      final path = target.substring(4);
      test('owner $kind of $path requires generated translations', () async {
        const owner = 'gestures/device_action.dart';
        await checkResolvedFixture(
          {owner: "$kind '../$path';", path: 'class Leaf {}'},
          !generated,
          rule: generated ? null : 'gestures',
          from: generated ? null : 'lib/$owner',
          to: generated ? null : target,
          reason: generated ? null : 'owner module border',
        );
      });

      test('core cannot $kind $path', () async {
        const core = 'gestures/core/action.dart';
        await checkResolvedFixture(
          {core: "$kind '../../$path';", path: 'class Leaf {}'},
          true,
          rule: 'gestures',
          from: 'lib/$core',
          to: target,
          reason: 'core reaches non-core',
        );
      });
    }
  }

  test('U27 lower callers can use the leaves without a state shim', () async {
    await checkResolvedFixture({
      'notify/caller.dart':
          "import '../l10n/clock_format.dart'; import '../l10n/locale_controller.dart';",
      'l10n/clock_format.dart': 'class Clock {}',
      'l10n/locale_controller.dart': "import 'app_localizations.dart';",
      'l10n/app_localizations.dart': 'class Strings {}',
    }, false);
  });

  test(
    'U27 refuses forwarding or borrowing the generated dependency',
    () async {
      for (final (leaf, directive) in [
        (_locale, 'export'),
        (_clock, 'import'),
      ]) {
        await checkResolvedFixture(
          {
            leaf.substring(4): "$directive 'app_localizations.dart';",
            'l10n/app_localizations.dart': 'class Strings {}',
          },
          true,
          rule: 'main',
          from: leaf,
          to: _generated,
          reason: 'signed leaf reaches app',
        );
      }
    },
  );

  test('U27 locale cannot import another helper or return to state', () async {
    for (final target in ['l10n/other.dart', 'state/app_state.dart']) {
      await checkResolvedFixture(
        {
          'l10n/locale_controller.dart':
              "import 'package:openstrap_edge/$target';",
          target: 'class Other {}',
        },
        true,
        rule: 'main',
        from: _locale,
        to: 'lib/$target',
        reason: 'signed leaf reaches app',
      );
    }
  });
}
