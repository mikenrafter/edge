import 'metric.dart';

/// Headline asleep minutes across main sleep and naps, never stage accounting.
/// Uses the published aggregate when present. When accepted naps exist without
/// a known aggregate, returns null rather than silently dropping them. When no
/// naps exist, falls back to main duration so unassessed mornings stay visible.
/// Accepts both scalar night fields and getToday's metric envelopes.
num? combinedSleepAsleepMin(Map<String, dynamic> night, {List? timelineNaps}) {
  final total = Metric.parse(night['total_asleep_min']).value;
  if (total != null) return total;
  final periods = night['periods'];
  final hasNaps = (timelineNaps?.isNotEmpty ?? false) ||
      (periods is List &&
          periods.whereType<Map>().any((period) => period['is_main'] != true));
  if (hasNaps) return null;
  return Metric.parse(night['duration_min']).value;
}
