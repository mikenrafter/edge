part of 'db.dart';

// LocalDb owns the transaction and dayStored hook. All writes use its handle.

Future<Map<String, Object?>?> _ldbFinalizedDay(
  Transaction txn, String dayId, int algoVersion,
) async {
  final rows = await txn.query(
    'day_result',
    where: 'day_id = ? AND algo_version = ? AND finalized = 1',
    whereArgs: [dayId, algoVersion],
    limit: 1,
  );
  return rows.isEmpty ? null : rows.single;
}

bool _ldbAdvancesRawSnapshot(
  Map<String, Object?> frozen, String? source, String payloadJson,
) {
  if (source != 'band') return false;
  final incoming = SeriesCodec.decodePayloadJson(payloadJson);
  final edge = incoming?['data_edge_sec'];
  return incoming?['import_snapshot'] == true && edge is int &&
      LocalDb.importReachesFurther(frozen, edge,
          incomplete: incoming?['import_incomplete'] == true,
          hasProfile: incoming?['import_no_profile'] != true);
}

Future<void> _ldbPutMetricSeriesValue(
  DatabaseExecutor db, String date, String key, double? value,
) async {
  await db.insert('metric_series', {
    'date': date,
    'key': key,
    'value': value,
  }, conflictAlgorithm: ConflictAlgorithm.replace);
}

Future<void> _ldbPutDayResult(
  Transaction txn,
  int now, {
  required String dayId,
  required int algoVersion,
  required String payloadJson,
  required String windowJson,
  required bool finalized,
  required bool skipped,
  required bool partial,
  required double? rhr,
  required double? rmssd,
  required double? readiness,
  required Map<String, double?> series,
  required Set<String> clearIfAbsent,
  required Set<String> dropSeries,
  required Map<String, double?> patchSeries,
  required String? source,
  required ({String method, String family, String cls}) Function(String key)? seriesMethod,
  required String? deviceFamily,
  required String? coverageDevices,
  required String? priorityHash,
}) async {
  var reviewedSeries = series;
  // The served row this write replaces and the incoming bundle, each
  // decoded once: this runs on the caller's isolate for every derived day.
  Map<String, dynamic>? old;
  final previous = await txn.query('day_result',
      columns: ['payload_json'],
      where: 'day_id = ? AND algo_version <= ?',
      whereArgs: [dayId, kAlgoVersion],
      orderBy: 'algo_version DESC',
      limit: 1);
  if (previous.isNotEmpty) {
    // a corrupt stored row must not block replacing it
    try {
      old = Map<String, dynamic>.from(jsonDecode(previous.single['payload_json'] as String) as Map);
    } catch (_) {}
  }
  Object? incoming;
  try {
    incoming = jsonDecode(payloadJson);
  } catch (_) {}
  Map<String, dynamic>? bundle;
  if (source == 'band' && old != null) {
    await ActivityStore.preserveLegacyNaps(txn, dayId, old);
  }
  // A WHOOP import replaces the whole day too, and one without recordings
  // never derives again to get a nap the user logged on it back. A day with
  // no nap edits is stored exactly as imported.
  final edits = source == 'band' || source == 'whoop_export'
      ? await ActivityStore.napEdits(txn, dayId)
      : const <NapEdit>[];
  if (source == 'band' || edits.isNotEmpty) {
    // Shallow copy: composing replaces top-level keys only, so [incoming]
    // keeps the night window as it arrived.
    bundle = Map<String, dynamic>.from(incoming as Map);
    composeAcceptedNaps(bundle, edits,
        nearbyWindows: await ActivityStore.nextNightWindows(txn, dayId));
    reviewedSeries = {...series, 'nap_min': ((bundle['scalars'] as Map?)?['nap_min'] as num?)?.toDouble()};
  }
  // Any source that stores a night window, an import included, can take or
  // hand back a neighbouring day's auto-logged nap credit.
  if (incoming is Map) {
    await ActivityStore.queueNapsCoveredBy(txn, dayId, incoming,
        previous: old);
  }
  // A bundle that cannot be encoded is stored as it came, never lost.
  final toStore = bundle ?? incoming;
  String? encodedPayload;
  if (toStore is Map) {
    try {
      encodedPayload = jsonEncode(
          SeriesCodec.encodePayload(toStore.cast<String, dynamic>()));
    } catch (_) {}
  }
  encodedPayload ??= bundle != null ? jsonEncode(bundle) : payloadJson;
  await txn.insert('day_result', {
    'day_id': dayId,
    'algo_version': algoVersion,
    'payload_json': encodedPayload,
    'window_json': windowJson,
    'computed_at': now,
    'finalized': finalized ? 1 : 0,
    'skipped': skipped ? 1 : 0,
    'partial': partial ? 1 : 0,
    'rhr': rhr,
    'rmssd': rmssd,
    'readiness': readiness,
  }, conflictAlgorithm: ConflictAlgorithm.replace);
  for (final key in dropSeries) {
    await txn.delete('metric_series',
        where: 'date = ? AND key = ?', whereArgs: [dayId, key]);
    await txn.delete('metric_method',
        where: 'date = ? AND key = ?', whereArgs: [dayId, key]);
  }
  // A `partial` row already doesn't count as "derived" for the raw-pruning
  // guard (see above) — extend the same caution to the rolling baselines:
  // don't let a day whose second-half compute failed/timed out overwrite
  // (or seed, for a brand-new day) the value tomorrow's readiness/illness
  // baseline reads via metric_series. The next successful (non-partial)
  // pass writes the real value once it lands.
  if (!partial) {
    // [clearIfAbsent]: keys this write OWNS, so absence means "no
    // longer". PE-1's device night RMSSD exists only on a day an admitted
    // device's readings produced it; a re-derive that no longer does (the
    // day now belongs to another wearable, or its readings stopped
    // passing the gate) takes the old row and its method label with it,
    // or that device's baseline keeps reading a night it no longer owns.
    // Only the full derive passes it: a backfill writing one key must not
    // clear the rest.
    for (final key in clearIfAbsent) {
      if (reviewedSeries.containsKey(key)) continue;
      await txn.delete('metric_series',
          where: 'date = ? AND key = ?', whereArgs: [dayId, key]);
      await txn.delete('metric_method',
          where: 'date = ? AND key = ?', whereArgs: [dayId, key]);
    }
    final seriesBatch = txn.batch();
    for (final e in [...reviewedSeries.entries, ...patchSeries.entries]) {
      seriesBatch.insert('metric_series', {
        'date': dayId,
        'key': e.key,
        'value': e.value,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    }
    // Whose maths wrote those scalars (see _createMetricSeriesVersion).
    // REPLACE, not IGNORE: the last pass to write the series is the one
    // that owns the stamp, including a ROLLED-BACK build writing a lower
    // version over a higher one — that is the case a MAX() over day_result
    // gets wrong, and the reason this is a stamp and not a query.
    //
    // Inside the same transaction as the values, so the stamp and what it
    // describes can never disagree. Skipped when the series map is empty:
    // an empty map wrote nothing, so there is nothing to attribute.
    if (seriesMethod != null) {
      for (final key in reviewedSeries.keys) {
        final m = seriesMethod(key);
        seriesBatch.insert('metric_method', {
          'date': dayId,
          'key': key,
          'method': m.method,
          'family': m.family,
          'class': m.cls,
        }, conflictAlgorithm: ConflictAlgorithm.replace);
      }
    } else if (reviewedSeries.isNotEmpty) {
      // No method for these values (a window spanning two straps, or an
      // unstamped one): the previous writer's class no longer describes
      // them, and an 'estimated' left behind would hide a real value.
      await txn.delete('metric_method',
          where: 'date = ? AND key IN '
              '(${List.filled(reviewedSeries.length, '?').join(',')})',
          whereArgs: [dayId, ...reviewedSeries.keys]);
    }
    await seriesBatch.commit(noResult: true);
    if (reviewedSeries.isNotEmpty) {
      await txn.insert('metric_series_version', {
        'date': dayId,
        'algo_version': algoVersion,
        // The last pass to write the series owns the stamp — provenance
        // included, so a caller that does not know its own writes NULL
        // here rather than inheriting the previous writer's claim.
        'source': source,
        'device_family': deviceFamily,
        'coverage_devices': coverageDevices,
        'priority_hash': priorityHash,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    }
  }
}

Future<void> _ldbRewriteDayPayload(
  DatabaseExecutor db,
  String dayId,
  int algoVersion,
  String payloadJson,
) async {
  await db.update(
    'day_result',
    {'payload_json': payloadJson},
    where: 'day_id = ? AND algo_version = ?',
    whereArgs: [dayId, algoVersion],
  );
}
