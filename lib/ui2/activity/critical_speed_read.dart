// Critical speed for a run's summary, from the user's own stored GPS runs.
// The maths is `ana.bestEfforts` / `ana.criticalSpeed`; this only gathers the
// runs. Nothing is stored and nothing leaves the phone.

import 'package:openstrap_analytics/onehz.dart' as ana;

const _windowSec = 84 * 86400;

/// Whether critical speed applies to a `sessions.type`.
bool isRunType(String? type) => const {'running', 'trail_running'}
    .contains(type?.toLowerCase().replaceAll(' ', '_'));

typedef RunCurves = Future<List<ana.BestEffort>?> Function(
    String sessionId, int from, int to,
    {required bool Function(String?) isRun, bool Function()? wanted});

/// Critical speed in m/s over this run and the GPS runs of the 84 days before
/// it, so an old run is read against the runner of that time. Null when this
/// run has no route or the runs do not support an estimate. Stops early, with
/// null, once [wanted] turns false.
Future<double?> readCriticalSpeed(
    RunCurves curves, String sessionId, DateTime start,
    {bool Function()? wanted}) async {
  final end = start.millisecondsSinceEpoch ~/ 1000;
  final efforts = await curves(sessionId, end - _windowSec, end,
      isRun: isRunType, wanted: wanted);
  if (efforts == null) return null;
  return ana.criticalSpeed(efforts).value?.speedMps;
}
