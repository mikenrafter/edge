import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/store/core/derivation_identity.dart';
import 'package:openstrap_edge/store/core/numbers.dart';
import 'package:openstrap_edge/store/core/store_state.dart';

const folded = MainNumbers(
  mergeBase: 'same-lineage-anchor',
  sharedSchema: 66,
  sharedAlgo: 158,
  schema: [NumberMapping(67, 98), NumberMapping(68, 100)],
  algo: [
    NumberMapping(159, 165),
    NumberMapping(160, 166),
    NumberMapping(161, 167),
  ],
);

void main() {
  test('D1 own numbers start above the shared main lineage', () {
    expect(kStoreSchemaVersion, 99);
    expect(kAlgoVersion, 167);
    expect(kFoldedMainSchema, 67);
    expect(kFoldedMainAlgo, 164);
    expect(kMainNumbers.mergeBase,
        'a685276fab4f76264a7cd9ba5d6c4f646525baf3');
    expect(numberProblems(kMainNumbers), isEmpty);
  });

  final rows = <(String, int, String?, int, Type?)>[
    ('new', 0, null, 0, null),
    ('ours', 99, 'rebuild', 167, null),
    ('older ours', 97, 'rebuild', 164, null),
    ('newer schema', 100, 'rebuild', 167, StoreNewerThanApp),
    ('newer algorithm only', 99, 'rebuild', 168, StoreNewerThanApp),
    ('legacy main', 1, null, 1, null),
    ('current main', 67, null, 164, null),
    ('older main', 66, null, 162, null),
    ('main backup', 67, null, 157, null),
    ('unmerged main calculation', 67, null, 165, StoreUnknown),
    ('unmerged main schema', 68, null, 158, StoreUnknown),
    ('same number without our marker', 99, null, 158, StoreUnknown),
    ('unknown marker', 66, 'other', 158, StoreUnknown),
  ];
  for (final row in rows) {
    test('D1 judgeFile ${row.$1}', () {
      final state = judgeFile(
        stored: row.$2,
        line: row.$3,
        highestAlgo: row.$4,
        pilotTables: false,
      );
      expect(state?.runtimeType, row.$5);
    });
    test('D1 pilot tables win over ${row.$1}', () {
      expect(
        judgeFile(
          stored: row.$2,
          line: row.$3,
          highestAlgo: row.$4,
          pilotTables: true,
        ),
        isA<StoreFromPilot>(),
      );
    });
  }

  test('D1 all skipped main numbers have an ordered mapping', () {
    expect(numberProblems(folded, schemaVersion: 101, algoVersion: 168), isEmpty);
    for (final source in [66, 67, 68]) {
      expect(
        judgeFile(
          stored: source,
          line: null,
          highestAlgo: 161,
          pilotTables: false,
          numbers: folded,
          schemaVersion: 101,
          algoVersion: 168,
        ),
        isNull,
      );
    }
  });

  test('D1 a skipped mapping cannot leave a gap', () {
    const gap = MainNumbers(
      mergeBase: 'same-lineage-anchor',
      sharedSchema: 66,
      sharedAlgo: 158,
      schema: [],
      algo: [NumberMapping(159, 165), NumberMapping(161, 167)],
    );
    expect(numberProblems(gap, algoVersion: 168), isNotEmpty);
  });

  test('D1 wrong folded final line fails for either number axis', () {
    expect(
      numberProblems(folded,
          schemaVersion: 101,
          algoVersion: 168,
          foldedSchema: 67,
          foldedAlgo: 161),
      isNotEmpty,
    );
    expect(
      numberProblems(folded,
          schemaVersion: 101,
          algoVersion: 168,
          foldedSchema: 68,
          foldedAlgo: 160),
      isNotEmpty,
    );
  });

  test('D1 our algorithm is above every mapped line and is not one', () {
    expect(numberProblems(folded, schemaVersion: 101, algoVersion: 167),
        isNotEmpty);
    expect(numberProblems(folded, schemaVersion: 101, algoVersion: 166),
        isNotEmpty);
  });

  test('D1 hasOurs rejects every mapped main calculation', () {
    for (final row in folded.algo) {
      expect(hasOurs(row.ours, 164, numbers: folded), isFalse);
    }
    expect(hasOurs(164, 164, numbers: folded), isTrue);
    expect(hasOurs(163, 164, numbers: folded), isFalse);
    expect(hasOurs(168, 164, numbers: folded), isTrue);
    expect(hasOurs(158, 159), isFalse);
  });
}
