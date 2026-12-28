import 'package:flutter_test/flutter_test.dart';
import '../support/resolved_fixture.dart';

void main() {
  for (final shape in ['plain', 'part', 'bridge', 'extensions', 'value']) {
    test('R34 $shape', () async {
      final files = <String, String>{
        'other.dart': "import 'main.dart'; void main()=>print(owner());",
        'main.dart':
            "export 'safe.dart' if (dart.library.io) 'days/days.dart';",
        'safe.dart': 'int owner()=>-1;',
        'days/days.dart': 'int owner()=>42;',
      };
      if (shape == 'part') {
        files['other.dart'] = "import 'main.dart'; part 'added.dart';";
        files['added.dart'] =
            "part of 'other.dart'; void main()=>print(owner());";
      }
      if (shape == 'bridge') {
        files['other.dart'] =
            "import 'bridge.dart' show owner; void main()=>print(owner());";
        files['bridge.dart'] = "export 'main.dart' show owner;";
      }
      if (shape == 'extensions') {
        files['other.dart'] =
            "import 'safe.dart' if (dart.library.io) 'main.dart'; void main()=>print('s'.answer);";
        files['safe.dart'] = 'extension X on String {int get answer=>-1;}';
        files['days/days.dart'] = 'extension Y on String {int get answer=>42;}';
      }
      if (shape == 'value') {
        files['other.dart'] =
            "import 'safe.dart' if (dart.library.io) 'main.dart' show value; void main()=>print(value.answer());";
        files['safe.dart'] =
            'class Stub{int answer()=>-1;} final value=Stub();';
        files['main.dart'] = "import 'days/days.dart'; final value=V();";
        files['days/days.dart'] = 'class V{int answer()=>42;}';
      }
      await checkResolvedFixture(files, true, rule: 'conditional');
    });
  }
  for (final conditional in [false, true]) {
    test(
      'R35 gestures credit cannot grant band conditional=$conditional',
      () async {
        final credit = {
          'edges': {
            'lib/state/gesture_controller.dart': [
              'lib/gestures/gesture_settings.dart',
            ],
          },
        };
        await checkResolvedFixture(
          {
            'state/gesture_controller.dart':
                "import ${conditional ? "'safe.dart' if (dart.library.io) " : ''}'../gestures/gesture_settings.dart' show answer; void main()=>print(answer());",
            'state/safe.dart': 'int answer()=>-1;',
            'gestures/gesture_settings.dart': "export '../band/band.dart';",
            'band/band.dart': 'int answer()=>42;',
          },
          true,
          baseline: credit,
          pinned: credit,
        );
      },
    );
  }
  for (final expression in [
    'for(final n in values){print(n);}',
    'print([...values]);',
    r'print("$values");',
  ]) {
    for (final listed in [false, true]) {
      test('R36 $expression listed=$listed', () async {
        await checkResolvedFixture({
          'days/days.dart':
              "class Values extends Iterable<int>{Iterator<int> get iterator=>[42].iterator; String toString()=>'owner';}",
          'main.dart':
              "import 'days/days.dart'; class Sub extends Values{} final values=Sub();",
          (listed ? 'app_owners.dart' : 'other.dart'):
              "import 'main.dart'; void main(){$expression}",
        }, !listed);
      });
    }
  }
  for (final before in [false, true]) {
    test('R37 literal before alias=$before', () async {
      await checkResolvedFixture({
        'days/days.dart': 'typedef Tick=int;',
        'main.dart': "import 'days/days.dart'; Tick get value=>42;",
        'other.dart':
            "import 'main.dart'; void main(){${before ? 'print(0);' : ''} print(value);}",
      }, true);
    });
  }
  test('ordinary unused facade stays clean', () async {
    await checkResolvedFixture({
      'main.dart': "export 'days/days.dart';",
      'days/days.dart': 'int owner()=>42;',
      'other.dart': "import 'main.dart'; void main()=>print(0);",
    }, false);
  });
  test('ordinary filtered owner stays clean', () async {
    await checkResolvedFixture({
      'main.dart': "export 'days/days.dart' hide owner; const extra=0;",
      'days/days.dart': 'int owner()=>42;',
      'other.dart': "import 'main.dart' show extra; void main()=>print(extra);",
    }, false);
  });
  test('non-owner conditional stub outside owner is rejected', () async {
    await checkResolvedFixture(
      {
        'other.dart': "import 'safe.dart' if (dart.library.io) 'stub.dart';",
        'safe.dart': 'int x=0;',
        'stub.dart': 'int x=0;',
      },
      true,
      rule: 'conditional',
    );
  });
  test('owner-local conditional is forbidden too', () async {
    await checkResolvedFixture(
      {
        'days/days.dart':
            "export 'stub.dart' if (dart.library.io) 'implementation.dart';",
        'days/stub.dart': 'int owner()=>-1;',
        'days/implementation.dart': 'int owner()=>42;',
      },
      true,
      rule: 'conditional',
    );
  });
}
