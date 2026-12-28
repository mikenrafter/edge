import 'package:flutter_test/flutter_test.dart';
import '../support/import_rules.dart';
import '../support/import_baseline.dart';

void main() {
  test('R2 adding a new pair to the baseline never exempts it', () async {
    final sources = {'lib/data/rogue.dart': "import '../compute/a.dart';"};
    expect(
      (await ImportRules(
        sources,
        baseline: {'lib/data/rogue.dart -> lib/compute/a.dart'},
      ).violations()),
      isNotEmpty,
    );
  });
  test('R2 a synthetic owner exemption cannot bypass D0', () async {
    expect(
      (await ImportRules(
        {'lib/ui2/rogue.dart': "import '../days/days.dart';"},
        baseline: {'lib/ui2/rogue.dart -> lib/days/days.dart'},
      ).violations()),
      isNotEmpty,
    );
  });
  test(
    'R2 immutable tree and previous inventory reject anchor changes and revival',
    () async {
      final pair = 'lib/data/a.dart -> lib/compute/a.dart';
      Map inventory(List<String> targets, {String anchor = importAnchor}) => {
        'base': anchor,
        'edges': {'lib/data/a.dart': targets},
      };
      expect(
        validateImportInventory(inventory(['lib/compute/a.dart']), {pair}),
        isEmpty,
      );
      expect(
        validateImportInventory(
          inventory(['lib/compute/a.dart'], anchor: 'forged'),
          {pair},
        ),
        isNotEmpty,
      );
      expect(
        validateImportInventory(inventory(['lib/compute/a.dart']), {
          pair,
        }, previous: inventory([])),
        isNotEmpty,
      );
      expect(
        validateImportInventory(inventory(['lib/compute/new.dart']), {pair}),
        isNotEmpty,
      );
    },
  );
  test(
    'R2 a revival cannot be washed through a later unchanged inventory',
    () async {
      final pair = 'lib/data/a.dart -> lib/compute/a.dart';
      final restored = {
        'base': importAnchor,
        'edges': {
          'lib/data/a.dart': ['lib/compute/a.dart'],
        },
      };
      final removed = {'base': importAnchor, 'edges': <String, List<String>>{}};
      final history = [restored, removed, restored];
      final failures = history.expand(
        (prior) => validateImportInventory(restored, {pair}, previous: prior),
      );
      expect(failures, isNotEmpty);
    },
  );
}
