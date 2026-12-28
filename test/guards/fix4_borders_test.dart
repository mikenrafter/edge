import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import '../support/resolved_fixture.dart';
import '../../tool/borders/check.dart';

void main() {
  for (final reverse in [false, true]) {
    test('R22 conditional part reverse=$reverse', () async {
      await checkResolvedFixture({
        'main.dart':
            "import '${reverse ? 'days/days.dart' : 'safe.dart'}' if (dart.library.io) '${reverse ? 'safe.dart' : 'days/days.dart'}'; part 'added.dart';",
        'safe.dart': 'int owner()=>-1;',
        'days/days.dart': 'int owner()=>42;',
        'added.dart': "part of 'main.dart'; int val()=>owner();",
      }, true);
    });
  }
  for (final expression in ['"a" ^ 2', '1[3]']) {
    test('R23 implicit extension $expression', () async {
      await checkResolvedFixture({
        'main.dart': "import 'days/days.dart'; part 'added.dart';",
        'days/days.dart':
            'extension X on String { int operator ^(int x)=>length+x; } extension Y on int { int operator [](int x)=>this+x; }',
        'added.dart': "part of 'main.dart'; int val()=>$expression;",
      }, false);
    });
  }
  test('R23 built in operator unused owner stays clean', () async {
    await checkResolvedFixture({
      'main.dart': "import 'days/days.dart'; part 'added.dart';",
      'days/days.dart': 'class D {}',
      'added.dart': "part of 'main.dart'; int val()=>1+2;",
    }, false);
  });
  test('R24 subclass cannot construct Board', () async {
    await checkResolvedFixture({
      'band/core/band_board.dart':
          'final class BandBoard { BandBoard._(); } final bandBoard=BandBoard._(); final class Other extends BandBoard { Other():super._(); } final second=Other();',
    }, true);
  });
  test('R25 file URI is forbidden', () async {
    final root = Directory.systemTemp.createTempSync('file-uri-');
    try {
      final lib = Directory('${root.path}/lib')..createSync();
      File('${lib.path}/leaf.dart').writeAsStringSync('class T {}');
      File(
        '${lib.path}/main.dart',
      ).writeAsStringSync("import '${File('${lib.path}/leaf.dart').uri}';");
      final baseline = File('${root.path}/b.json')..writeAsStringSync('[]');
      expect(
        (await checkDirectory(lib.path, baseline.path)).violations,
        isNotEmpty,
      );
    } finally {
      root.deleteSync(recursive: true);
    }
  });
  test('R25 direct linked leaf is forbidden', () async {
    await checkResolvedFixture(
      {'data/a.dart': "import 'bridge.dart';", 'data/leaf.dart': 'class T {}'},
      true,
      link: 'leaf.dart',
    );
  });
  for (final body in <String, String>{
    'prefix': 'int val()=>-"a";',
    'compound read write':
        'int val(){ var s="a"; s.value+=2; return s.value; }',
    'implicit invocation': 'int val()=>"a"(2);',
    'extension override': 'int val()=>X("a").value;',
  }.entries) {
    test('R23 resolved node ${body.key}', () async {
      await checkResolvedFixture({
        'main.dart': "import 'days/days.dart'; part 'added.dart';",
        'days/days.dart':
            'extension X on String { int operator -()=>length; void operator []=(int i,int v){} int get value=>length; set value(int v){} int call(int x)=>length+x; }',
        'added.dart': "part of 'main.dart'; ${body.value}",
      }, false);
    });
  }
  test('R23 compound index on extension', () async {
    await checkResolvedFixture({
      'main.dart': "import 'days/days.dart'; part 'added.dart';",
      'days/days.dart':
          'extension X on int { int operator [](int i)=>this+i; void operator []=(int i,int v){} }',
      'added.dart':
          "part of 'main.dart'; int val(){ var n=1; n[0]+=2; return n[0]; }",
    }, false);
  });
  test('R23 implicit callable tear off from main global', () async {
    await checkResolvedFixture({
      'main.dart':
          "import 'days/days.dart'; part 'added.dart'; final instance=Callable();",
      'days/days.dart': 'class Callable { int call(int n)=>n; }',
      'added.dart':
          "part of 'main.dart'; int val(){ int Function(int) f=instance; return f(2); }",
    }, false);
  });
  test('R22 prefixed conditional uses retain show combinators', () async {
    await checkResolvedFixture({
      'main.dart':
          "import 'safe.dart' if (dart.library.io) 'days/days.dart' as p show owner; part 'added.dart';",
      'safe.dart': 'int owner()=>-1;',
      'days/days.dart': 'int owner()=>42;',
      'added.dart': "part of 'main.dart'; int val()=>p.owner();",
    }, true);
  });
  test(
    'R22 unused conditional prefix does not inherit another prefix use',
    () async {
      await checkResolvedFixture({
        'main.dart':
            "import 'safe.dart' as a; import 'safe.dart' if (dart.library.io) 'days/days.dart' as b; part 'added.dart';",
        'safe.dart': 'int owner()=>-1;',
        'days/days.dart': 'int owner()=>42;',
        'added.dart': "part of 'main.dart'; int val()=>a.owner();",
      }, true);
    },
  );
  for (final expression in ['n++', '++n']) {
    test('R23 record extension increment $expression', () async {
      await checkResolvedFixture({
        'main.dart': "import 'days/days.dart'; part 'added.dart';",
        'days/days.dart':
            r'extension X on (int,int) { (int,int) operator +(int n)=>(this.$1+n,this.$2); }',
        'added.dart':
            "part of 'main.dart'; int val(){ var n=(1,2); $expression; return n.\$1; }",
      }, false);
    });
  }
  test('R22 implicit callable use expands prefixed conditional type', () async {
    await checkResolvedFixture({
      'main.dart':
          "import 'safe.dart' if (dart.library.io) 'days/days.dart' as p; part 'added.dart'; final instance=p.Callable();",
      'safe.dart': 'class Callable { int call(int n)=>-1; }',
      'days/days.dart': 'class Callable { int call(int n)=>42; }',
      'added.dart':
          "part of 'main.dart'; int val(){ int Function(int) f=instance; return f(2); }",
    }, true);
  });
  test('R24 enum cannot implement the one-global interface', () async {
    await checkResolvedFixture({
      'band/core/band_board.dart':
          'final class BandBoard { BandBoard._(); } final bandBoard=BandBoard._(); enum Other implements BandBoard { second; }',
    }, true);
  });
}
