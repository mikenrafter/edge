import 'package:flutter_test/flutter_test.dart';
import '../support/import_rules.dart';

void main() {
  test(
    'R5 unlisted consumer cannot use owners re-exported by listed main',
    () async {
      final errors = (await ImportRules({
        'lib/main.dart': "export 'days/days.dart';",
        'lib/days/days.dart': 'void owner() async {}',
        'lib/ui2/rogue.dart':
            "import '../main.dart'; void f() async { owner(); }",
      }).violations());
      expect(
        errors.any(
          (e) => e.contains('lib/ui2/rogue.dart') && e.contains('owner'),
        ),
        isTrue,
      );
    },
  );
  test('R5 listed main must use public owner entry', () async {
    expect(
      (await ImportRules({
        'lib/main.dart': "import 'days/private.dart';",
      }).violations()),
      isNotEmpty,
    );
  });
  test('R6 main cannot import the registered hook implementation', () async {
    expect(
      (await ImportRules({
        'lib/data/rogue.dart':
            "import '../days/core/transaction_hooks.dart' show dayStored; final callback = dayStored;",
      }).violations()),
      isNotEmpty,
    );
  });
  test(
    'R5 conditional exports expose owners but ordinary imports do not',
    () async {
      final hidden = (await ImportRules({
        'lib/main.dart': "import 'days/days.dart';",
        'lib/ui2/rogue.dart': "import '../main.dart';",
      }).violations());
      expect(
        hidden.where(
          (e) => e.contains('lib/ui2/rogue.dart') && e.contains('owner'),
        ),
        isEmpty,
      );
      final visible = (await ImportRules({
        'lib/main.dart':
            "export 'safe.dart' if (dart.library.io) 'days/days.dart';",
        'lib/safe.dart': "export 'days/days.dart';",
        'lib/days/days.dart': 'void owner() {}',
        'lib/state/rogue.dart': "import '../main.dart'; void f()=>owner();",
      }).violations());
      expect(
        visible.any(
          (e) => e.contains('lib/state/rogue.dart') && e.contains('owner'),
        ),
        isTrue,
      );
    },
  );
  test(
    'R6 implementation re-exports are forbidden and ordinary core values work',
    () async {
      expect(
        (await ImportRules({
          'lib/data/rogue.dart': "import '../days/core/facade.dart';",
          'lib/days/core/facade.dart': "export 'transaction_hooks.dart';",
        }).violations()).any(
          (e) =>
              e.contains('hook implementation') &&
              e.contains('lib/data/rogue.dart'),
        ),
        isTrue,
      );
      expect(
        (await ImportRules({
          'lib/data/okay.dart': "import '../days/core/signals.dart';",
        }).violations()),
        isEmpty,
      );
    },
  );
}
