import 'package:flutter_test/flutter_test.dart';
import '../support/resolved_fixture.dart';

void main() {
  for (final facade in [false, true]) {
    test('docImport owner visibility through facade=$facade', () async {
      const owner = 'gestures/gestures.dart';
      final target = facade ? 'facade.dart' : owner;
      final name = facade ? 'value' : 'Value';
      await checkResolvedFixture(
        {
          owner: 'class Value { int answer()=>42; }',
          if (facade) target: "import '$owner'; final value=Value();",
          'fresh.dart':
              "/// @docImport '$target';\nlibrary;\n\n"
              '/// See [$name].\nint read()=>1;',
        },
        true,
        rule: 'owner-visibility',
        from: 'lib/fresh.dart',
        to: 'lib/$owner',
      );
    });
  }

  test('R17 active credits must still exist', () async {
    final pin = {
      'edges': {
        'lib/data/a.dart': ['lib/compute/b.dart'],
      },
    };
    await checkResolvedFixture(
      {'data/a.dart': 'class A {}', 'compute/b.dart': 'class B {}'},
      true,
      baseline: pin,
      pinned: pin,
    );
  });
  for (final declaration in ["part of 'main.dart';", 'part of demo;']) {
    test('R18 owner use in $declaration shares its listed library', () async {
      await checkResolvedFixture({
        'main.dart':
            "library demo; import 'days/days.dart'; part 'added.dart';",
        'added.dart': '$declaration int value()=>owner();',
        'days/days.dart': 'int owner()=>42;',
      }, false);
      await checkResolvedFixture({
        'main.dart':
            "library demo; import 'days/days.dart'; part 'added.dart';",
        'added.dart': '$declaration int value()=>42;',
        'days/days.dart': 'int owner()=>42;',
      }, false);
    });
  }
  for (final linked in [false, true]) {
    test('R19 reachable non-dart and linked libraries linked=$linked', () async {
      await checkResolvedFixture(
        {
          'data/a.dart':
              "import '${linked ? 'bridge.dart' : 'bridge.inc'}'; T value()=>T();",
          'data/bridge.inc': "export '../compute/b.dart';",
          'compute/b.dart': 'class T {}',
        },
        true,
        link: linked ? 'bridge.inc' : null,
      );
    });
  }
  test('R21 owner main permissions follow exports', () async {
    await checkResolvedFixture({
      'days/days.dart': "import '../store/store.dart' show T; T f()=>T();",
      'store/store.dart': "export '../data/details.dart' show T;",
      'data/details.dart': 'class T {}',
    }, true);
  });

  test('R19 missing local library is a violation', () async {
    await checkResolvedFixture({'data/a.dart': "import 'missing.inc';"}, true);
  });
  test('R21 conditional export uses the origin owner rules', () async {
    await checkResolvedFixture({
      'days/days.dart': "import '../store/store.dart' show T; T f()=>T();",
      'store/store.dart':
          "export 'safe.dart' if (dart.library.io) '../data/details.dart' show T;",
      'store/safe.dart': 'class T {}',
      'data/details.dart': 'class T {}',
    }, true);
  });
  test(
    'resolved combinators hide backing libraries along export chains',
    () async {
      await checkResolvedFixture({
        'days/days.dart':
            "import '../store/store.dart' show Safe; Safe f()=>Safe();",
        'store/store.dart':
            "export 'safe.dart'; export '../data/details.dart' show Forbidden;",
        'store/safe.dart': 'class Safe {}',
        'data/details.dart': 'class Forbidden {}',
      }, false);
    },
  );
  test(
    'resolved combinator visibility survives cycles and independent imports',
    () async {
      await checkResolvedFixture({
        'days/days.dart':
            "import '../store/store.dart' show Safe; import '../store/store.dart' show Forbidden;",
        'store/store.dart': "export 'safe.dart'; export 'loop.dart';",
        'store/loop.dart':
            "export 'store.dart'; export '../data/details.dart';",
        'store/safe.dart': 'class Safe {}',
        'data/details.dart': 'class Forbidden {}',
      }, true);
    },
  );
  test('relative imports escaping the supplied lib cannot disappear', () async {
    await checkResolvedFixture({'a.dart': "import '../missing.dart';"}, true);
  });
}
