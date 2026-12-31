part of 'db.dart';

Future<Map<String, int>> _ldbLastVendorSleepEndTsByDevice(
  DatabaseExecutor db,
) async {
  return {
    for (final r in await db.rawQuery('SELECT device_id, MAX(end_ts) AS t '
        'FROM vendor_sleep_epoch GROUP BY device_id'))
      r['device_id'] as String: (r['t'] as num).toInt(),
  };
}

Future<List<VendorNight>> _ldbVendorSleepNights(
  DatabaseExecutor db,
  int fromSec,
  int toSec,
) async {
  final rows = await db.rawQuery(
    'SELECT * FROM vendor_sleep_epoch '
    'WHERE night_onset_ts >= ? AND night_onset_ts < ? '
    'ORDER BY device_id, night_onset_ts, start_ts',
    [fromSec, toSec],
  );
  final out = <VendorNight>[];
  String? key;
  for (final r in rows) {
    final k = '${r['device_id']}|${r['night_onset_ts']}';
    final ep = VendorEpoch((r['start_ts'] as num).toInt(),
        (r['end_ts'] as num).toInt(), r['stage'] as String);
    final decodedAt = (r['decoded_at'] as num).toInt();
    if (k != key) {
      key = k;
      out.add(VendorNight(
        deviceId: r['device_id'] as String,
        source: r['source'] as String,
        decodedAtSec: decodedAt,
        epochs: [ep],
      ));
    } else {
      final n = out.removeLast();
      out.add(VendorNight(
        deviceId: n.deviceId,
        source: n.source,
        decodedAtSec:
            decodedAt > n.decodedAtSec ? decodedAt : n.decodedAtSec,
        epochs: n.epochs..add(ep),
      ));
    }
  }
  return out;
}

Future<List<Map<String, dynamic>>> _ldbImportedMeasurements(
  DatabaseExecutor db,
  String kind,
  int? limit,
  int? fromTs,
) async {
  return db.query(
    'imported_measurement',
    where: fromTs == null ? 'kind = ?' : 'kind = ? AND ts >= ?',
    whereArgs: [kind, ?fromTs],
    orderBy: 'ts DESC',
    limit: limit,
  );
}

Future<List<Map<String, dynamic>>> _ldbImportedMeasurementsOfKinds(
  DatabaseExecutor db,
  List<String> kinds,
  int fromTs,
) async {
  return db.query(
    'imported_measurement',
    where: 'kind IN (${List.filled(kinds.length, '?').join(', ')}) '
        'AND ts >= ?',
    whereArgs: [...kinds, fromTs],
    orderBy: 'ts DESC',
  );
}

Future<List<Map<String, dynamic>>> _ldbImportedWorkouts(
  DatabaseExecutor db,
  int limit,
  int? sinceTs,
) async {
  return db.query(
    'imported_workout',
    where: sinceTs == null ? null : 'start_ts >= ?',
    whereArgs: sinceTs == null ? null : [sinceTs],
    orderBy: 'start_ts DESC',
    limit: limit,
  );
}

Future<List<Map<String, dynamic>>> _ldbExternalHrForSession(
  DatabaseExecutor db,
  String sessionId,
) async {
  return db.query(
    'external_hr',
    where: 'session_id = ?',
    whereArgs: [sessionId],
    orderBy: 'ts ASC',
  );
}
