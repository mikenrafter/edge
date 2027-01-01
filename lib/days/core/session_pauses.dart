import 'dart:convert';
import 'dart:math' as math;

/// The (start, end) epoch-ms pauses in a session's `pauses_json`. Empty when
/// none are stored or the text cannot be read.
List<(int, int)> pauseSpansOf(Object? json) {
  if (json is! String || json.isEmpty) return const [];
  try {
    return [
      for (final v in jsonDecode(json) as List)
        ((v[0] as num).toInt(), (v[1] as num).toInt()),
    ];
  } catch (_) {
    return const [];
  }
}

/// Seconds of [spans] inside [startSec, endSec), each span in whole seconds as
/// the live clock counts it.
int pausedSecIn(List<(int, int)> spans, int startSec, int endSec) {
  var sum = 0;
  for (final (a, b) in spans) {
    final ms = math.min(b, endSec * 1000) - math.max(a, startSec * 1000);
    if (ms > 0) sum += ms ~/ 1000;
  }
  return sum;
}
