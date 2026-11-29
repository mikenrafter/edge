import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/cleanroom/session_report.dart';

void main() {
  test(
    'Session aggregates outlive the bounded trace without mixing sessions',
    () {
      // Why: dropping points from a scrolling chart must not silently change
      // the totals in a report, and a new approved band starts from empty.
      // # catches: computing the report from the last 60 points or shared state.
      final time = DateTime.utc(2026, 11, 29);
      final first = CleanroomSessionReport('Bench A', 'id-a', time);
      first.recordHeartRate(120);
      for (var i = 0; i < 60; i++) {
        first.recordHeartRate(59);
      }
      first.endedAt = time.add(const Duration(minutes: 1));
      first.recordHeartRate(220);
      final second = CleanroomSessionReport('Bench B', 'id-b', time);

      expect(first.heartRateTrace, List<double>.filled(60, 59));
      expect(first.heartRateCount, 61);
      expect(first.minHeartRate, 59);
      expect(first.maxHeartRate, 120);
      expect(first.meanHeartRate, 60);
      expect(second.meanHeartRate, isNull);
      expect(second.heartRateTrace, isEmpty);
    },
  );
}
