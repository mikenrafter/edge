import 'package:flutter_test/flutter_test.dart';
import '../support/import_rules.dart';

void main() {
  test('R7 exported preferences cannot bypass the storage boundary', () async {
    expect(
      (await ImportRules({
        'lib/store/store.dart':
            "export 'package:shared_preferences/shared_preferences.dart';",
        'lib/days/days.dart':
            "import '../store/store.dart'; void f() async { SharedPreferences.getInstance(); }",
      }).violations()),
      isNotEmpty,
    );
  });
  test('R7 sqflite core allowance grants only the two types', () async {
    expect(
      (await ImportRules({
        'lib/days/core/a.dart':
            "import 'package:sqflite/sqflite.dart'; void f() async { deleteDatabase('x'); }",
      }).violations()),
      isNotEmpty,
    );
  });
  test(
    'R7 narrow core types remain allowed and chained storage exports do not',
    () async {
      expect(
        (await ImportRules({
          'lib/days/core/a.dart':
              "import 'package:sqflite/sqflite.dart' show Transaction, Database;",
        }).violations()),
        isEmpty,
      );
      expect(
        (await ImportRules({
          'lib/store/store.dart': "export 'bridge.dart';",
          'lib/store/bridge.dart':
              "export 'package:shared_preferences/shared_preferences.dart';",
          'lib/days/days.dart': "import '../store/store.dart';",
        }).violations()),
        isNotEmpty,
      );
    },
  );
}
