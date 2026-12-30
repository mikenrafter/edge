import '../../data/day_label.dart';
import '../../store/core/small_stores.dart';
import 'journal_days.dart';

/// The first tap's instant and local day, captured before dispatch. Delayed
/// events supply the original fields explicitly, including any unknown offset.
final class MomentTime {
  const MomentTime(this.atMs, this.offsetMin, this.dayId);

  factory MomentTime.local(DateTime instant, {int rolloverMin = 0}) =>
      MomentTime(instant.millisecondsSinceEpoch,
          instant.toLocal().timeZoneOffset.inMinutes,
          logDayLabel(instant, rolloverMin));

  final int atMs;
  final int? offsetMin;
  final String dayId;
}

/// Tap keys are opaque group names supplied by the producer. The reserved
/// prefix gives the same group the same deletion key on every phone.
final class Moment {
  Moment.tap(String key, this.time)
      : id = 'tap:$key', sourceKey = key, label = '';
  Moment.screen(this.id, this.time, {this.label = ''}) : sourceKey = null;
  Moment._(this.id, this.sourceKey, this.time, this.label);

  final String id;
  final String? sourceKey;
  final MomentTime time;
  final String label;

  static final _key = RegExp(r'^[a-zA-Z0-9_.:-]+$');

  bool validAt(int nowMs) =>
      _key.hasMatch(id) &&
      (sourceKey == null
          ? !id.startsWith('tap:')
          : _key.hasMatch(sourceKey!) && id == 'tap:$sourceKey') &&
      !label.contains('\u0000') &&
      time.atMs > 0 && time.atMs <= nowMs &&
      (time.offsetMin == null || time.offsetMin!.abs() <= 1080) &&
      isJournalDayId(time.dayId);

  Map<String, Object?> toRow(int nowMs) => {
    'id': id, 'at_ms': time.atMs, 'offset_min': time.offsetMin,
    'day_id': time.dayId, 'label': label,
    'source': sourceKey == null ? 'screen' : 'tap', 'source_key': sourceKey,
    // A replay on another phone after a deletion must not look like a new edit.
    'updated_ms': sourceKey == null ? nowMs : time.atMs,
  };

  static Moment? decode(Map<String, Object?> row, int nowMs) {
    final id = row['id'], at = row['at_ms'], offset = row['offset_min'];
    final day = row['day_id'], key = row['source_key'], label = row['label'];
    final updated = row['updated_ms'];
    if (id is! String || at is! int || offset is! int? || day is! String ||
        key is! String? || label is! String || updated is! int ||
        updated < at || updated > nowMs ||
        row['source'] != (key == null ? 'screen' : 'tap')) {
      return null;
    }
    final value = Moment._(id, key, MomentTime(at, offset, day), label);
    return value.validAt(nowMs) ? value : null;
  }
}

abstract interface class Moments {
  /// Only Done warrants a confirmation. An erased item is also a replay.
  Future<Step> record(Moment moment);
  Future<Step> erase(String id);

  /// Null if absent. Storage and decoding failures propagate to the reader.
  /// The name is looked up from zone history and never stored on the moment.
  Future<({Moment moment, String? zoneId})?> read(String id);
}
