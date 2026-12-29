import 'derivation_identity.dart';
import 'numbers.dart';

sealed class StoreState {
  const StoreState();
}

final class StoreOpen extends StoreState {
  const StoreOpen();
}

/// A transient lifecycle refusal; callers keep their data and skip this wake.
final class StoreRestoring extends StoreState {
  const StoreRestoring();
}

final class StoreNewerThanApp extends StoreState {
  const StoreNewerThanApp();
}

final class StoreFromPilot extends StoreState {
  const StoreFromPilot();
}

final class StoreUnknown extends StoreState {
  const StoreUnknown({this.newerDayAlgorithm = false});

  /// Only a recognized main schema can identify a newer day calculation.
  final bool newerDayAlgorithm;
}

final class StoreRefused implements Exception {
  const StoreRefused(this.state);
  final StoreState state;

  @override
  String toString() => 'StoreRefused(${state.runtimeType})';
}

/// Null permits opening. A refusal describes the file without changing it.
StoreState? judgeFile({
  required int stored,
  required String? line,
  required int highestAlgo,
  required bool pilotTables,
  MainNumbers numbers = kMainNumbers,
  int schemaVersion = kStoreSchemaVersion,
  int algoVersion = kAlgoVersion,
}) {
  if (pilotTables) return const StoreFromPilot();
  if (stored < 0 || highestAlgo < 0) return const StoreUnknown();
  if (line == 'rebuild') {
    if (stored > schemaVersion || highestAlgo > algoVersion) {
      return const StoreNewerThanApp();
    }
    return null;
  }
  if (line != null) return const StoreUnknown();
  if (stored == 0 && highestAlgo == 0) return null;
  if (stored >= 1 &&
      stored <= numbers.foldedSchema &&
      highestAlgo <= numbers.foldedAlgo) {
    return null;
  }
  return const StoreUnknown();
}
