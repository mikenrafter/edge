import 'package:flutter_test/flutter_test.dart';
import '../support/resolved_fixture.dart';

void main() {
  test('R38 owner-local core stub hides native owner', () async {
    await checkResolvedFixture(
      {
        'other.dart': "import 'main.dart'; void main()=>print(value.answer());",
        'main.dart': "import 'days/days.dart'; final value=V();",
        'days/days.dart':
            "export 'core/stub.dart' if (dart.library.io) 'native.dart';",
        'days/core/stub.dart': 'class V{int answer()=>-1;}',
        'days/native.dart': 'class V{int answer()=>42;}',
      },
      true,
      rule: 'conditional',
    );
  });
  test('R38 real gestures credits cannot hide native band', () async {
    final inventory = {
      'edges': {
        'lib/state/gesture_controller.dart': [
          'lib/gestures/gesture_dispatcher.dart',
          'lib/gestures/gesture_settings.dart',
        ],
      },
      'uses': [
        {
          'from': 'lib/state/gesture_controller.dart',
          'to': 'lib/gestures/gestures.dart',
          'kind': 'use',
        },
      ],
    };
    await checkResolvedFixture(
      {
        'state/gesture_controller.dart':
            "import '../gestures/gesture_dispatcher.dart'; import '../gestures/gesture_settings.dart'; void main(){GestureDispatcher(); print(answer());}",
        'gestures/gesture_dispatcher.dart': 'class GestureDispatcher{}',
        'gestures/gesture_settings.dart':
            "export 'stub.dart' if (dart.library.io) 'native.dart';",
        'gestures/stub.dart': 'int answer()=>-1;',
        'gestures/native.dart': "export '../band/band.dart';",
        'band/band.dart': 'int answer()=>42;',
      },
      true,
      baseline: inventory,
      pinned: inventory,
      rule: 'conditional',
    );
  });
  for (final kind in ['import', 'export']) {
    test('R38 every owner-local $kind is forbidden', () async {
      await checkResolvedFixture(
        {
          'days/days.dart':
              "$kind 'stub.dart' if (dart.library.io) 'native.dart';",
          'days/stub.dart': 'class T{}',
          'days/native.dart': 'class T{}',
        },
        true,
        rule: 'conditional',
      );
    });
  }
  for (final listed in [false, true]) {
    test('R39 collection await listen listed=$listed', () async {
      await checkResolvedFixture({
        'main.dart':
            "import 'days/days.dart'; class Sub extends Values{} final values=Sub();",
        (listed ? 'app_owners.dart' : 'other.dart'):
            "import 'main.dart'; Future<void> main()async{print([await for(final i in values) i]);}",
        'days/days.dart':
            "import 'dart:async'; class Values extends Stream<int>{StreamSubscription<int> listen(void Function(int)? f,{Function? onError,void Function()? onDone,bool? cancelOnError})=>Stream.value(42).listen(f,onDone:onDone);}",
      }, !listed);
    });
    test('R39 map spread inherited forEach listed=$listed', () async {
      await checkResolvedFixture({
        'main.dart':
            "import 'days/days.dart'; class Sub extends Values{int get extra=>0;} final values=Sub();",
        (listed ? 'app_owners.dart' : 'other.dart'):
            "import 'main.dart'; void main()=>print({...values});",
        'days/days.dart':
            "import 'dart:collection'; class Values extends MapBase<int,int>{void forEach(void Function(int,int) f)=>f(1,42); dynamic noSuchMethod(Invocation i)=>super.noSuchMethod(i);}",
      }, !listed);
    });
  }
  test('R39 unrelated use of subtype stays clean', () async {
    await checkResolvedFixture({
      'main.dart':
          "import 'days/days.dart'; class Sub extends Values{int get extra=>0;} final values=Sub();",
      'other.dart': "import 'main.dart'; void main()=>print(values.extra);",
      'days/days.dart':
          "import 'dart:collection'; class Values extends MapBase<int,int>{void forEach(void Function(int,int) f)=>f(1,42); dynamic noSuchMethod(Invocation i)=>super.noSuchMethod(i);}",
    }, false);
  });
  for (final e in <String, (String, String)>{
    'list': ('List<Tick>', '<int>[]'),
    'record': ('({Tick n})', '(n:0)'),
    'function': ('Tick Function()', '()=>0'),
    'nested map': ('Map<int,List<Tick>>', '<int,List<int>>{}'),
  }.entries) {
    for (final part in [false, true]) {
      test('R40 ${e.key} nested alias part=$part', () async {
        final body = "void main(){print(${e.value.$2});print(value);}";
        await checkResolvedFixture(
          {
            'days/days.dart': 'typedef Tick=int;',
            'main.dart':
                "import 'days/days.dart'; ${e.value.$1} get value=>throw UnimplementedError();",
            'other.dart':
                "import 'main.dart'; ${part ? "part 'added.dart';" : body}",
            if (part) 'added.dart': "part of 'other.dart'; $body",
          },
          true,
          rule: 'owner-visibility',
        );
      });
    }
  }
}
