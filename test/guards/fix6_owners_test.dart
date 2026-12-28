import 'package:flutter_test/flutter_test.dart';
import '../support/resolved_fixture.dart';

void main() {
  const owner =
      'class Values extends Iterable<int> { Iterator<int> get iterator=>[42].iterator; int answer()=>42; }';
  const facade =
      "import 'days/days.dart'; export 'days/days.dart'; final values=Values(); typedef Alias=Values; const extra=1; class Owners { final days=Values(); } Owners buildOwners()=>Owners();";
  for (final part in [false, true]) {
    for (final body in [
      'int val(){for(final n in values){return n;}return 0;}',
      'int val()=>values.answer();',
    ]) {
      test('R30 field primary/part=$part $body', () async {
        await checkResolvedFixture({
          'main.dart': facade,
          'days/days.dart': owner,
          'other.dart':
              "import 'main.dart' show values; ${part ? "part 'added.dart';" : body}",
          if (part) 'added.dart': "part of 'other.dart'; $body",
        }, true);
      });
    }
  }
  for (final e in {
    'typedef': "import 'main.dart' show Alias; int val()=>Alias().answer();",
    'buildOwners':
        "import 'main.dart' show buildOwners; int val()=>buildOwners().days.answer();",
    'startup':
        "import '../app_owners.dart' show buildOwners; int val()=>buildOwners().days.answer();",
  }.entries) {
    test('R30 ${e.key}', () async {
      await checkResolvedFixture({
        e.key == 'startup' ? 'app_owners.dart' : 'main.dart': facade,
        'days/days.dart': owner,
        e.key == 'startup' ? 'sync/background_sync.dart' : 'other.dart':
            e.value,
      }, true);
    });
  }
  for (final body in [
    "import 'main.dart' show extra; int val()=>extra;",
    "import 'main.dart'; int val()=>0;",
  ]) {
    test('R30 clean scalar/unused $body', () async {
      await checkResolvedFixture({
        'main.dart': facade,
        'days/days.dart': owner,
        'other.dart': body,
      }, false);
    });
  }
  test('R31 mixed directive unlisted', () async {
    await checkResolvedFixture({
      'other.dart':
          "import 'app_owners.dart' if (dart.library.html) 'band/band.dart'; part 'added.dart';",
      'app_owners.dart': "export 'days/days.dart';",
      'days/days.dart': 'int owner()=>42;',
      'band/band.dart': 'int owner()=>-1;',
      'added.dart': "part of 'other.dart'; int val()=>owner();",
    }, true);
  });
  test('R32 conditional facade differently named extension unlisted', () async {
    await checkResolvedFixture({
      'other.dart':
          "import 'safe.dart' if (dart.library.io) 'app_owners.dart'; part 'added.dart';",
      'app_owners.dart': "export 'days/days.dart';",
      'safe.dart': 'extension X on String {int get answer=>-1;}',
      'days/days.dart': 'extension Y on String {int get answer=>42;}',
      'added.dart': "part of 'other.dart'; int val()=> 's'.answer;",
    }, true);
  });
  test('R33 listed unit independent prefixes is clean', () async {
    await checkResolvedFixture({
      'main.dart':
          "import 'days/days.dart' as d; import 'app_owners.dart' as f; part 'added.dart'; final a=f.extra; final values=d.Values();",
      'app_owners.dart': "export 'days/days.dart'; const extra=0;",
      'days/days.dart': owner,
      'added.dart':
          "part of 'main.dart'; int val(){for(final n in values){return n;}return 0;}",
    }, false);
  });
}
