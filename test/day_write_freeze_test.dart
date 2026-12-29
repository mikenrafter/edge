import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/cloud/cloud_import.dart';
import 'package:openstrap_edge/compute/derivation_engine.dart';
import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/data/series_codec.dart';
import 'package:openstrap_edge/data/transaction_hooks.dart';

import 'support/ed2a_recalc_fixture.dart';

const _measured = '{"scalars":{"steps":23}}';
const _snapshot = '{"imported":true,"scalars":{"steps":12}}';

Future<DayResultWriteResult> _write({
  DayResultWrite reason = DayResultWrite.ordinary,
  int version = kAlgoVersion,
  String payload = _measured,
  bool finalized = true,
  double? readiness,
  String? source,
  Map<String, double?> series = const {},
}) => LocalDb.putDayResult(
  dayId: edDay, algoVersion: version, reason: reason,
  payloadJson: payload, windowJson: '{}', finalized: finalized,
  readiness: readiness, source: source, series: series,
);

const _old = {'rhr': 52.0, 'rmssd': 61.0, 'readiness': 74.0};
const _new = {'rhr': 57.0, 'rmssd': 43.0, 'readiness': 48.0};

Future<DayResultWriteResult> _scored(
  Map<String, double> scalars, {
  DayResultWrite reason = DayResultWrite.ordinary,
  bool imported = false,
  bool finalized = true,
}) => LocalDb.putDayResult(
  dayId: edDay,
  algoVersion: kAlgoVersion,
  reason: reason,
  payloadJson: jsonEncode({if (imported) 'imported': true, 'scalars': scalars}),
  windowJson: '{"onset_ms":1,"offset_ms":2}',
  finalized: finalized,
  rhr: scalars['rhr'],
  rmssd: scalars['rmssd'],
  readiness: scalars['readiness'],
  series: scalars,
  source: imported ? 'whoop_export' : 'band',
  seriesMethod: (key) => (method: key, family: 'test', cls: 'measured'),
);

// Snapshot the actual stored JSON strings and all columns, including the
// computed timestamp, version stamp and method labels. Compare every byte.
Future<List<int>> _storedBytes() async {
  final db = await LocalDb.instance;
  return utf8.encode(jsonEncode({
    for (final table in ['day_result', 'metric_series', 'metric_series_version', 'metric_method'])
      table: await db.query(table, orderBy: 'rowid'),
  }));
}

Future<void> _expectScalars(Map<String, double> values) async {
  final db = await LocalDb.instance;
  final row = (await db.query('day_result')).single;
  expect(row['finalized'], 1);
  expect(row['algo_version'], kAlgoVersion);
  final payload = SeriesCodec.decodePayloadJson(row['payload_json'])!;
  for (final entry in values.entries) {
    expect(row[entry.key], entry.value, reason: entry.key);
    expect(payload['scalars'], containsPair(entry.key, entry.value));
    expect(await LocalDb.metricValueOn(edDay, entry.key), entry.value);
  }
}

void main() {
  edInit();
  setUp(() => edFresh('day_write_freeze_test.db'));
  tearDown(edDrop);

  test('refusal precedes all side effects and the post-write hook', () async {
    final original = MainTransactionHooks.dayStored;
    addTearDown(() => MainTransactionHooks.dayStored = original);
    var calls = 0;
    MainTransactionHooks.dayStored = (_, _) async { calls++; };
    expect(await _write(series: {'steps': 23}), isA<DayResultStored>());
    final before = await LocalDb.dayResult(edDay);
    final db = await LocalDb.instance;
    final stamp = await db.query('metric_series_version');
    final result = await _write(payload: '{}', source: 'band',
        series: {'steps': 99}, finalized: false);
    expect(result, isA<Refused>());
    expect((result as Refused).reason, DayResultRefusal.finalized);
    expect(await LocalDb.dayResult(edDay), before);
    expect(await db.query('metric_series_version'), stamp);
    expect((await db.query('metric_series')).single['value'], 23);
    expect(calls, 1);
  });

  test('a competing ordinary writer cannot win after finalization', () async {
    final outcomes = await Future.wait([
      _write(), _write(payload: '{"scalars":{"steps":55}}'),
    ]);
    expect(outcomes.whereType<DayResultStored>(), hasLength(1));
    expect(outcomes.whereType<Refused>(), hasLength(1));
  });

  test('a routine pass cannot replace a day finalized after selection', () async {
    await edRows(edStart, edStart + 1200);
    expect(await _write(finalized: false), isA<DayResultStored>());
    var planned = 0;
    Future<DayResultWriteResult>? competingWrite;
    await DerivationEngine().run(edProfile, heavy: true, onDaysPlanned: (n) {
      planned = n;
      competingWrite = _write();
    });
    expect(planned, 1);
    expect(await competingWrite, isA<DayResultStored>());
    final row = (await LocalDb.dayResult(edDay))!;
    expect(row['finalized'], 1);
    expect(row['payload_json'], _measured);
  });

  test('cloud import cannot count a refused write after preflight', () async {
    // Queue the measurement behind the importer's read but ahead of its
    // transaction on the same database handle.
    final imported = CloudImporter.debugWriteDay(edDay, {'resting_hr': 99}, null);
    expect(await _scored(_old), isA<DayResultStored>());
    expect(await imported, isFalse);
    await _expectScalars(_old);
  });

  test('a provisional row and a new version are independent of the lock', () async {
    await _write(finalized: false);
    expect(await _write(payload: _snapshot), isA<DayResultStored>());
    expect(await _write(version: kAlgoVersion + 1), isA<DayResultStored>());
    expect((await LocalDb.dayResult(edDay))!['payload_json'], _snapshot);
    expect(await (await LocalDb.instance).query('day_result'), hasLength(2));
  });

  for (final reason in [
    DayResultWrite.userRederive,
    DayResultWrite.baselineRescan,
    DayResultWrite.importSnapshotReplace,
  ]) {
    test('$reason lands the new finalized scalars in every representation', () async {
      final snapshot = reason == DayResultWrite.importSnapshotReplace;
      expect(await _scored(_old, imported: snapshot), isA<DayResultStored>());
      await _expectScalars(_old);
      final before = await _storedBytes();
      final denied = await _scored(_new);
      expect((denied as Refused).reason, DayResultRefusal.finalized);
      expect(await _storedBytes(), before);
      expect(await _scored(_new, reason: reason), isA<DayResultStored>());
      await _expectScalars(_new);
    });
  }

  for (final (reason, refusal) in [
    (DayResultWrite.ordinary, DayResultRefusal.finalized),
    (DayResultWrite.readinessBackfill, DayResultRefusal.finalized),
    (DayResultWrite.importSnapshotReplace, DayResultRefusal.measured),
    (DayResultWrite.valueIdenticalReencode, DayResultRefusal.changedValues),
  ]) {
    test('$reason leaves the finalized day and all series byte-identical', () async {
      expect(await _scored(_old), isA<DayResultStored>());
      await _expectScalars(_old);
      final before = await _storedBytes();
      final result = await _scored(_new, reason: reason,
          imported: reason == DayResultWrite.importSnapshotReplace);
      expect((result as Refused).reason, refusal);
      expect(await _storedBytes(), before);
      await _expectScalars(_old);
    });
  }

  test('a measured raw import can advance only its own snapshot edge', () async {
    String raw(int edge) => jsonEncode({'import_snapshot': true, 'data_edge_sec': edge});
    Future<DayResultWriteResult> update(int edge) => _write(
      reason: DayResultWrite.importSnapshotReplace, source: 'band', payload: raw(edge));
    await _write(payload: raw(100));
    expect(await update(100), isA<Refused>());
    expect(await update(99), isA<Refused>());
    expect(await update(101), isA<DayResultStored>());
    expect(await _write(reason: DayResultWrite.importSnapshotReplace,
        payload: _snapshot), isA<Refused>());
  });

  Future<DayResultWriteResult> rewrite(String payload, {
    String window = '{"onset_ms":1,"offset_ms":2}',
    bool finalized = true,
    bool skipped = false,
    bool partial = false,
    double? rhr,
    double? rmssd,
    double? readiness,
    Map<String, double?> series = const {},
  }) => LocalDb.putDayResult(
    dayId: edDay,
    algoVersion: kAlgoVersion,
    reason: DayResultWrite.valueIdenticalReencode,
    payloadJson: payload,
    windowJson: window,
    finalized: finalized,
    skipped: skipped,
    partial: partial,
    rhr: rhr ?? _old['rhr'],
    rmssd: rmssd ?? _old['rmssd'],
    readiness: readiness ?? _old['readiness'],
    series: series,
  );

  test('a re-encode cannot create a missing day', () async {
    final before = await _storedBytes();
    final result = await rewrite(_measured);
    expect(result, isA<Refused>());
    expect((result as Refused).reason, DayResultRefusal.noFinalizedRow);
    expect(await _storedBytes(), before);
  });

  test('a re-encode cannot change RHR or finalize a provisional day', () async {
    final scalars = {..._old, 'rhr': 50.0};
    expect(await _scored(scalars, finalized: false), isA<DayResultStored>());
    final before = await _storedBytes();
    final result = await rewrite(jsonEncode({'scalars': scalars}), rhr: 99);
    expect(result, isA<Refused>());
    expect((result as Refused).reason, DayResultRefusal.noFinalizedRow);
    expect(await _storedBytes(), before);
  });

  final payload = jsonEncode({'scalars': _old});
  for (final (field, attempt) in [
    ('window', () => rewrite(payload, window: '{"onset_ms":1,"offset_ms":3}')),
    ('skipped', () => rewrite(payload, skipped: true)),
    ('partial', () => rewrite(payload, partial: true)),
    ('RHR', () => rewrite(payload, rhr: 57)),
    ('RMSSD', () => rewrite(payload, rmssd: 43)),
  ]) {
    test('re-encode refuses a change to $field alone', () async {
      expect(await _scored(_old), isA<DayResultStored>());
      final before = await _storedBytes();
      final result = await attempt();
      expect(result, isA<Refused>());
      expect((result as Refused).reason, DayResultRefusal.changedValues);
      expect(await _storedBytes(), before);
    });
  }

  test('a lossless re-encode preserves populated scalars, flags and trends', () async {
    final legacy = jsonEncode({
      'scalars': _old,
      'series': {'hr_curve': [
        for (var i = 0; i < 40; i++) {'t': 60 * i, 'v': 65 + i},
      ]},
    });
    await _scored(_old);
    final db = await LocalDb.instance;
    await db.update('day_result', {'payload_json': legacy, 'computed_at': 42});
    final encoded = SeriesCodec.encodePayloadJson(legacy);
    expect(encoded, isNot(legacy));

    expect(await rewrite(encoded), isA<DayResultStored>());
    final after = (await LocalDb.dayResult(edDay))!;
    expect(after['payload_json'], encoded);
    expect(after['computed_at'], 42);
    await _expectScalars(_old);
    final before = await _storedBytes();
    expect(await rewrite(_measured), isA<Refused>());
    expect(await rewrite(legacy, finalized: false), isA<Refused>());
    expect(await rewrite(legacy, readiness: 50), isA<Refused>());
    expect(await rewrite(legacy, series: {'hr': 42}), isA<Refused>());
    expect(await _storedBytes(), before);
  });

  test('a refused calibration cannot leave its trend behind', () async {
    await _write(readiness: 71, series: {'readiness': 71});
    expect(await _write(reason: DayResultWrite.readinessBackfill,
        readiness: 50), isA<Refused>());
    final db = await LocalDb.instance;
    expect((await db.query('metric_series')).single['value'], 71);
  });
}
