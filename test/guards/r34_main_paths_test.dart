import 'package:flutter_test/flutter_test.dart';
import '../support/import_rules.dart';

void main() {
  test('R3 moved declarations cannot forward compute through models', () async {
    expect(
      (await ImportRules({
        'lib/data/rogue.dart': "import '../models/t.dart'; T? value;",
        'lib/models/t.dart': "export '../compute/a.dart' show T;",
        'lib/compute/a.dart': 'class T {}',
      }).violations()),
      isNotEmpty,
    );
  });
  test('R3 every new main folder is classified', () async {
    expect(
      (await ImportRules({
        'lib/data/rogue.dart': "import '../bridge/t.dart';",
        'lib/bridge/t.dart': "export '../compute/a.dart';",
      }).violations()),
      isNotEmpty,
    );
  });
  for (final uri in [
    'package:openstrap_edge/./band/band.dart',
    'package:openstrap_edge/%62and/band.dart',
  ]) {
    test('R4 normalizes $uri', () async {
      expect(
        (await ImportRules({
          'lib/data/rogue.dart': "import '$uri';",
        }).violations()),
        isNotEmpty,
      );
    });
  }
  test('R4 nested private core directory is not a core', () async {
    expect(
      (await ImportRules({
        'lib/alarms/core/a.dart': "import '../../band/private/core/impl.dart';",
      }).violations()),
      isNotEmpty,
    );
  });
}
