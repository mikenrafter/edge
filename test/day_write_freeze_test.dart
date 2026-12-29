import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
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

  test('a provisional row and a new version are independent of the lock', () async {
    await _write(finalized: false);
    expect(await _write(payload: _snapshot), isA<DayResultStored>());
    expect(await _write(version: kAlgoVersion + 1), isA<DayResultStored>());
    expect((await LocalDb.dayResult(edDay))!['payload_json'], _snapshot);
    expect(await (await LocalDb.instance).query('day_result'), hasLength(2));
  });

  for (final reason in [DayResultWrite.userRederive, DayResultWrite.baselineRescan]) {
    test('$reason may replace a finalized measured row', () async {
      await _write();
      expect(await _write(reason: reason, payload: '{}'), isA<DayResultStored>());
      expect((await LocalDb.dayResult(edDay))!['payload_json'], '{}');
    });
  }

  test('a snapshot can be superseded but a measured day survives import', () async {
    const reason = DayResultWrite.importSnapshotReplace;
    await _write(payload: _snapshot);
    expect(await _write(reason: reason), isA<DayResultStored>());
    final result = await _write(reason: reason, payload: _snapshot);
    expect((result as Refused).reason, DayResultRefusal.measured);
    expect((await LocalDb.dayResult(edDay))!['payload_json'], _measured);
  });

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

  test('the codec exception cannot edit values, flags or trends', () async {
    final legacy = jsonEncode({'series': {'hr_curve': [
      for (var i = 0; i < 40; i++) {'t': 60 * i, 'v': 65 + i},
    ]}});
    await _write();
    final db = await LocalDb.instance;
    await db.update('day_result', {'payload_json': legacy, 'computed_at': 42});
    const reason = DayResultWrite.valueIdenticalReencode;
    final encoded = SeriesCodec.encodePayloadJson(legacy);
    expect(encoded, isNot(legacy));
    expect(await _write(reason: reason, payload: encoded), isA<DayResultStored>());
    final after = await LocalDb.dayResult(edDay);
    expect(after!['payload_json'], encoded);
    expect(after['computed_at'], 42);
    expect(await _write(reason: reason), isA<Refused>());
    expect(await _write(reason: reason, payload: legacy, finalized: false), isA<Refused>());
    expect(await _write(reason: reason, payload: legacy, readiness: 50), isA<Refused>());
    expect(await _write(reason: reason, payload: legacy, series: {'hr': 42}), isA<Refused>());
    expect(await LocalDb.dayResult(edDay), after);
    expect(await db.query('metric_series'), isEmpty);
  });

  test('a refused calibration cannot leave its trend behind', () async {
    await _write(readiness: 71, series: {'readiness': 71});
    expect(await _write(reason: DayResultWrite.readinessBackfill,
        readiness: 50), isA<Refused>());
    final db = await LocalDb.instance;
    expect((await db.query('metric_series')).single['value'], 71);
  });
}
