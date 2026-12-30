import 'package:sqflite/sqflite.dart' show Transaction;

import 'core/small_stores.dart';
import 'store_gate.dart';

/// Owns `zone_span`. Rows are only ever added. Samples may arrive out of
/// order: the store's write queue takes them one at a time, and their own
/// timestamps decide.
final class ZoneSpanLog implements ZoneLog {
  ZoneSpanLog(this._gate);
  final StoreGate _gate;

  // An id such as Europe/Berlin or Etc/GMT+5, or the phone's own GMT+05:30.
  static final _zoneId = RegExp(r'^[A-Za-z0-9_+:/-]{1,64}$');

  @override
  Future<Step> saw(String zoneId, int offsetMin, int atMs) => observe(
      () async => (zoneId: zoneId, offsetMin: offsetMin, atMs: atMs));

  @override
  Future<Step> observe(Future<ZoneSample> Function() sample) async {
    late final ZoneSample seen;
    return _gate.step(prepare: () async => seen = await sample(), (txn) async {
      if (!_zoneId.hasMatch(seen.zoneId) ||
          seen.offsetMin.abs() > 18 * 60 ||
          seen.atMs <= 0) {
        // Says nothing of the place, so it can go in a log line.
        throw ArgumentError('Invalid zone sample');
      }
      return _add(txn, seen);
    });
  }

  Future<bool> _add(Transaction txn, ZoneSample seen) async {
    final rows = await txn.rawQuery('SELECT start_ms,zone_id,offset_min '
        'FROM zone_span ORDER BY start_ms DESC LIMIT 1');
    if (rows.isNotEmpty) {
      final last = rows.single;
      if (last['zone_id'] == seen.zoneId &&
          last['offset_min'] == seen.offsetMin) {
        return false;
      }
      // A clock set back, or a restored later row. Keep what was recorded.
      if ((last['start_ms'] as int) >= seen.atMs) {
        throw StateError('A later zone change is already recorded');
      }
    }
    await txn.rawInsert(
        'INSERT INTO zone_span(start_ms,zone_id,offset_min) VALUES(?,?,?)',
        [seen.atMs, seen.zoneId, seen.offsetMin]);
    return true;
  }
}

/// Only a change already recorded by this instant can name its zone. Travel
/// after the mark, or a different offset in a merged history, cannot do so.
Future<String?> zoneAt(Transaction txn, int atMs, int? offsetMin) async {
  if (offsetMin == null) return null;
  final rows = await txn.rawQuery('SELECT zone_id,offset_min FROM zone_span '
      'WHERE start_ms <= ? ORDER BY start_ms DESC LIMIT 1', [atMs]);
  if (rows.isEmpty || rows.single['offset_min'] != offsetMin) return null;
  final name = rows.single['zone_id'];
  return name is String && ZoneSpanLog._zoneId.hasMatch(name) ? name : null;
}
