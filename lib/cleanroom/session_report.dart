// Owns one connection's summary. The recent chart and all aggregates live
// in memory, and sharing a report snapshots values without clearing them.
import 'dart:collection';

class CleanroomSessionReport {
  CleanroomSessionReport(this.bandName, this.bluetoothId, this.startedAt);

  final String bandName;
  final String bluetoothId;
  final DateTime startedAt;
  DateTime? endedAt;
  String? firmware;
  String? serial;
  String? ecgStatus;

  final _heartRateTrace = ListQueue<int>();
  int _heartRateTotal = 0;
  int _heartRateCount = 0;
  int? _minHeartRate;
  int? _maxHeartRate;
  int gyroSamples = 0;
  int gestures = 0;

  int get heartRateCount => _heartRateCount;
  int? get minHeartRate => _minHeartRate;
  int? get maxHeartRate => _maxHeartRate;
  double? get meanHeartRate =>
      _heartRateCount == 0 ? null : _heartRateTotal / _heartRateCount;
  List<double> get heartRateTrace => [
    for (final value in _heartRateTrace) value.toDouble(),
  ];

  void recordHeartRate(int bpm) {
    if (endedAt != null || bpm <= 0) return;
    _heartRateCount++;
    _heartRateTotal += bpm;
    if (_minHeartRate == null || bpm < _minHeartRate!) _minHeartRate = bpm;
    if (_maxHeartRate == null || bpm > _maxHeartRate!) _maxHeartRate = bpm;
    if (_heartRateTrace.length == 60) _heartRateTrace.removeFirst();
    _heartRateTrace.addLast(bpm);
  }

  String format(DateTime reportTime, {int? liveHeartRate}) => [
    'Edge Cleanroom session report',
    'Band: $bandName',
    'Bluetooth ID: $bluetoothId',
    'Serial: ${serial ?? '—'}',
    'Firmware: ${firmware ?? '—'}',
    'Started: ${startedAt.toUtc().toIso8601String()}',
    'Ended: ${endedAt?.toUtc().toIso8601String() ?? 'In progress'}',
    'Exported: ${reportTime.toUtc().toIso8601String()}',
    'Live heart rate (bpm): ${liveHeartRate ?? '—'}',
    'Observed range (bpm): ${_minHeartRate ?? '—'} to ${_maxHeartRate ?? '—'}',
    'Mean heart rate (bpm): ${meanHeartRate?.toStringAsFixed(1) ?? '—'}',
    'Heart rate readings: $heartRateCount',
    'Valid gyroscope samples: $gyroSamples',
    'Gestures detected: $gestures',
    'ECG capture: ${ecgStatus ?? '—'}',
  ].join('\n');
}
