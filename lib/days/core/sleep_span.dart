import 'dart:convert';

/// [next] (the following day's main sleep) when it is TONIGHT's from this
/// day's side: begun inside this day and after its own sleep ended.
({int startSec, int endSec})? tonightSleep(
  ({int startSec, int endSec})? next, {
  required int dayStartSec,
  required int dayEndSec,
  required int sleepOffsetSec,
}) {
  if (next == null) return null;
  if (next.startSec < dayStartSec || next.startSec >= dayEndSec) return null;
  if (next.startSec < sleepOffsetSec) return null;
  return next;
}

/// One `day_result.window_json` as epoch seconds, or null when it holds no
/// window. Every writer (this engine and both importers) stores a BARE
/// `SleepWindow.toJson()`; only reading a `value` envelope skipped every row,
/// so the midsleep prior never had history. Envelope still accepted (its
/// `value` is the string '—' on a night with no sleep).
({int startSec, int endSec})? storedWindowSpan(Object? raw) {
  if (raw is! String || raw.isEmpty) return null;
  final Object? decoded;
  try {
    decoded = jsonDecode(raw);
  } on FormatException {
    return null;
  }
  if (decoded is! Map) return null;
  final env = decoded['value'];
  final v = env is Map ? env : decoded;
  final onsetMs = (v['onset_ms'] as num?)?.toDouble();
  final offsetMs = (v['offset_ms'] as num?)?.toDouble();
  if (onsetMs == null || offsetMs == null) return null;
  final startSec = (onsetMs / 1000).round();
  final endSec = (offsetMs / 1000).round();
  if (startSec <= 0 || endSec <= startSec) return null;
  return (startSec: startSec, endSec: endSec);
}
