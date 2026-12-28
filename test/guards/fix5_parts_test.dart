import 'package:flutter_test/flutter_test.dart';
import '../support/resolved_fixture.dart';

void main() {
  for (final listed in [false, true]) {
    for (final same in [false, true]) {
      for (final op in [false, true]) {
        test('R28 direct library listed=$listed same=$same operator=$op', () async {
          await checkResolvedFixture({
            (listed ? 'main.dart' : 'other.dart'):
                "import 'safe.dart' if (dart.library.io) 'days/days.dart'; part 'added.dart';",
            'safe.dart':
                'extension X on String { int get answer=>-1; int operator ^(int n)=>-1; }',
            'days/days.dart':
                'extension ${same ? 'X' : 'DaysExtension'} on String { int get answer=>42; int operator ^(int n)=>42; }',
            'added.dart':
                "part of '${listed ? 'main.dart' : 'other.dart'}'; int val()=>${op ? '"s" ^ 2' : '"s".answer'};",
          }, true);
        });
      }
    }
  }
  final owner = """import 'dart:async';
 class Values extends Iterable<int> { Iterator<int> get iterator=>[42].iterator; }
 class Reply implements Future<int> { Future<R> then<R>(FutureOr<R> Function(int) f,{Function? onError})=>Future.value(42).then(f,onError:onError); dynamic noSuchMethod(Invocation i)=>super.noSuchMethod(i); }
 class Events extends Stream<int> { StreamSubscription<int> listen(void Function(int)? onData,{Function? onError,void Function()? onDone,bool? cancelOnError})=>Stream.value(42).listen(onData); }
 class Message { String toString()=>'42'; }
 """;
  final expressions = <String, String>{
    'for-in': 'int val(){ for(final n in values){ return n; } return 0; }',
    'spread': 'List<int> val()=>[...values];',
    'await': 'Future<int> val() async=>await reply;',
    'await-for':
        'Future<int> val() async { await for(final n in events){return n;} return 0; }',
    'interpolation': r'String val()=>"$message";',
    'explicit': 'int val()=>values.iterator.current;',
  };
  for (final listed in [false, true]) {
    for (final facade in [false, true]) {
      if (facade && !listed) continue;
      for (final e in expressions.entries) {
        test('R29 ${e.key} listed=$listed facade=$facade', () async {
          await checkResolvedFixture({
            (listed ? 'main.dart' : 'other.dart'):
                "import '${facade ? 'app_owners.dart' : 'days/days.dart'}'; part 'added.dart'; final values=Values(); final reply=Reply(); final events=Events(); final message=Message();",
            if (facade) 'app_owners.dart': "export 'days/days.dart';",
            'days/days.dart': owner,
            'added.dart':
                "part of '${listed ? 'main.dart' : 'other.dart'}'; ${e.value}",
          }, !listed);
        });
      }
    }
  }
  test('R29 ordinary list is clean', () async {
    await checkResolvedFixture({
      'main.dart': "part 'added.dart'; final values=[1,2];",
      'added.dart':
          "part of 'main.dart'; int val(){for(final n in values){return n;}return 0;}",
    }, false);
  });
  test(
    'unused conditional direct owner import from unlisted library fails',
    () async {
      await checkResolvedFixture({
        'other.dart':
            "import 'safe.dart' if (dart.library.io) 'days/days.dart' as unused hide Values;",
        'safe.dart': 'class Safe {}',
        'days/days.dart': owner,
      }, true);
    },
  );
  test('ordinary list through an unused owner facade stays clean', () async {
    await checkResolvedFixture({
      'main.dart':
          "import 'app_owners.dart'; part 'added.dart'; final values=[1,2];",
      'app_owners.dart': "export 'days/days.dart';",
      'days/days.dart': owner,
      'added.dart':
          "part of 'main.dart'; int val(){for(final n in values){return n;}return 0;}",
    }, false);
  });
}
