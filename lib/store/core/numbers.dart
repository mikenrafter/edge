import 'derivation_identity.dart';

const kStoreSchemaVersion = 99;
const kFoldedMainSchema = 67;
const kFoldedMainAlgo = 164;

/// Shared history stays unchanged; subsequent legacy main numbers get an
/// explicit mapping before a build of this lineage writes its next number.
const kMainNumbers = MainNumbers(
  mergeBase: 'a685276fab4f76264a7cd9ba5d6c4f646525baf3',
  sharedSchema: 66,
  sharedAlgo: 158,
  schema: [NumberMapping(67, 98)],
  algo: [
    NumberMapping(159, 160),
    NumberMapping(160, 161),
    NumberMapping(161, 162),
    NumberMapping(162, 163),
    NumberMapping(163, 165),
    NumberMapping(164, 166),
  ],
);

class NumberMapping {
  const NumberMapping(this.main, this.ours);
  final int main;
  final int ours;
}

class MainNumbers {
  const MainNumbers({
    required this.mergeBase,
    required this.sharedSchema,
    required this.sharedAlgo,
    required this.schema,
    required this.algo,
  });

  final String mergeBase;
  final int sharedSchema;
  final int sharedAlgo;
  final List<NumberMapping> schema;
  final List<NumberMapping> algo;
  int get foldedSchema => schema.isEmpty ? sharedSchema : schema.last.main;
  int get foldedAlgo => algo.isEmpty ? sharedAlgo : algo.last.main;
}

/// A mapped legacy-main calculation never acquires an ours-only feature merely
/// because its mapped number is above that feature's limit.
bool hasOurs(int algo, int limit, {MainNumbers numbers = kMainNumbers}) =>
    algo > numbers.sharedAlgo &&
    algo >= limit &&
    !numbers.algo.any((row) => row.ours == algo);

List<String> numberProblems(
  MainNumbers numbers, {
  int schemaVersion = kStoreSchemaVersion,
  int algoVersion = kAlgoVersion,
  int? foldedSchema,
  int? foldedAlgo,
}) {
  final problems = <String>[];
  void axis(String name, List<NumberMapping> rows, int shared, int current,
      int folded) {
    var next = shared + 1;
    var previous = shared;
    for (final row in rows) {
      if (row.main != next) problems.add('$name mapping gap at $next');
      if (row.ours <= previous || row.ours >= current) {
        problems.add('$name mapped number ${row.ours} is not before $current');
      }
      previous = row.ours;
      next++;
    }
    if (folded != next - 1) problems.add('$name folded final line differs');
    if (current <= previous) problems.add('$name build number is not above main');
  }

  axis('schema', numbers.schema, numbers.sharedSchema, schemaVersion,
      foldedSchema ?? numbers.foldedSchema);
  axis('algo', numbers.algo, numbers.sharedAlgo, algoVersion,
      foldedAlgo ?? numbers.foldedAlgo);
  return problems;
}
