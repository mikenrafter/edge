import 'numbers.dart';

/// Main can finish writing a feature before publishing the corresponding day.
/// Every versioned output must be understood before taking over the file.
const kMainAlgorithmTables = [
  'day_result',
  'metric_series_version',
  'day_checkpoint',
  'sleep_session_candidates',
  'wake_day_features',
  'compute_jobs',
];

bool knownMainAlgorithm(String table, Object? value, MainNumbers numbers) {
  if (value == null) return table == 'compute_jobs';
  return value is int &&
      value >= 0 &&
      (value <= numbers.sharedAlgo ||
          numbers.algo.any((pair) => pair.main == value));
}

/// A historical step's number on our line, and its origin on main, if any.
class SchemaStep {
  const SchemaStep(this.ours, {this.main});
  final int ours;
  final int? main;
}

/// Keep each body in LocalDb's sequential ladder; this is its single inventory.
/// Main never shipped steps 15 or 37. Our markers, with no body, are steps
/// 97 and 99: a build's number is always above the main numbers it folds.
const kSchemaSteps = [
  SchemaStep(2, main: 2), SchemaStep(3, main: 3),
  SchemaStep(4, main: 4), SchemaStep(5, main: 5),
  SchemaStep(6, main: 6), SchemaStep(7, main: 7),
  SchemaStep(8, main: 8), SchemaStep(9, main: 9),
  SchemaStep(10, main: 10), SchemaStep(11, main: 11),
  SchemaStep(12, main: 12), SchemaStep(13, main: 13),
  SchemaStep(14, main: 14), SchemaStep(16, main: 16),
  SchemaStep(17, main: 17), SchemaStep(18, main: 18),
  SchemaStep(19, main: 19), SchemaStep(20, main: 20),
  SchemaStep(21, main: 21), SchemaStep(22, main: 22),
  SchemaStep(23, main: 23), SchemaStep(24, main: 24),
  SchemaStep(25, main: 25), SchemaStep(26, main: 26),
  SchemaStep(27, main: 27), SchemaStep(28, main: 28),
  SchemaStep(29, main: 29), SchemaStep(30, main: 30),
  SchemaStep(31, main: 31), SchemaStep(32, main: 32),
  SchemaStep(33, main: 33), SchemaStep(34, main: 34),
  SchemaStep(35, main: 35), SchemaStep(36, main: 36),
  SchemaStep(38, main: 38), SchemaStep(39, main: 39),
  SchemaStep(40, main: 40), SchemaStep(41, main: 41),
  SchemaStep(42, main: 42), SchemaStep(43, main: 43),
  SchemaStep(44, main: 44), SchemaStep(45, main: 45),
  SchemaStep(46, main: 46), SchemaStep(47, main: 47),
  SchemaStep(48, main: 48), SchemaStep(49, main: 49),
  SchemaStep(50, main: 50), SchemaStep(51, main: 51),
  SchemaStep(52, main: 52), SchemaStep(53, main: 53),
  SchemaStep(54, main: 54), SchemaStep(55, main: 55),
  SchemaStep(56, main: 56), SchemaStep(57, main: 57),
  SchemaStep(58, main: 58), SchemaStep(59, main: 59),
  SchemaStep(60, main: 60), SchemaStep(61, main: 61),
  SchemaStep(62, main: 62), SchemaStep(63, main: 63),
  SchemaStep(64, main: 64), SchemaStep(65, main: 65),
  SchemaStep(66, main: 66), SchemaStep(97),
  SchemaStep(98, main: 67), SchemaStep(99),
];

List<int> schemaStepsToRun({
  required int stored,
  required bool fromMain,
  List<SchemaStep> steps = kSchemaSteps,
}) => [
  for (final step in steps)
    if (fromMain ? step.main == null || step.main! > stored : step.ours > stored)
      step.ours,
];

