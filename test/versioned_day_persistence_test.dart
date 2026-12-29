import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/compute/derivation_engine.dart';
import 'package:openstrap_edge/data/db.dart';

import 'support/ed2a_recalc_fixture.dart';

Future<void> _seed({bool finalized = true, bool imported = false}) =>
    LocalDb.putDayResult(
      dayId: edDay,
      algoVersion: kAlgoVersion,
      // This fixture has daytime rows only. A real prior night would
      // deliberately survive a re-derive with missing sleep substrate.
      payloadJson: imported
          ? '{"imported":true}'
          : finalized ? '{"scalars":{"steps":25}}' : '{"scalars":{"rhr":51}}',
      windowJson: '{}',
      finalized: finalized,
      rhr: finalized ? null : 51,
      series: finalized ? const {} : const {'rhr': 51},
    );

void main() {
  edInit();
  setUp(() => edFresh('versioned_day_persistence_test.db'));
  tearDown(edDrop);

  test('a provisional update replaces the row and its indexed scalar', () async {
    await _seed(finalized: false);
    await LocalDb.putDayResult(
      dayId: edDay,
      algoVersion: kAlgoVersion,
      payloadJson: '{"scalars":{"rhr":52}}',
      windowJson: '{}',
      rhr: 52,
      series: const {'rhr': 52},
    );
    final db = await LocalDb.instance;
    expect((await db.query('day_result')).single['rhr'], 52);
    expect((await db.query('metric_series')).single['value'], 52);
  });

  test('an ordinary write cannot replace the finalized row or its series', () async {
    await _seed(finalized: false);
    await LocalDb.putDayResult(
      dayId: edDay,
      algoVersion: kAlgoVersion,
      payloadJson: '{"scalars":{"rhr":52}}',
      windowJson: '{}',
      rhr: 52,
      series: const {'rhr': 52},
      finalized: true,
    );
    final db = await LocalDb.instance;
    final before = await LocalDb.dayResult(edDay);
    await LocalDb.putDayResult(
      dayId: edDay,
      algoVersion: kAlgoVersion,
      payloadJson: '{"skipped":true}',
      windowJson: '{}',
      skipped: true,
      dropSeries: const {'rhr'},
    );
    expect(await LocalDb.dayResult(edDay), before);
    expect((await db.query('metric_series')).single['value'], 52);
  });

  for (final mode in ['force', 'rescan', 'import']) {
    test('selected days respect the finalized filter before $mode', () async {
      await edRows(edStart, edStart + 1200);
      await _seed(imported: mode == 'import');
      final before = await LocalDb.dayResult(edDay);
      final engine = DerivationEngine();
      final frozen = await LocalDb.finalizedDayIds(kAlgoVersion);
      expect(frozen.contains(edDay), mode != 'import');
      final initial = await engine.runDays(edProfile, {edDay}, force: false);
      if (mode == 'import') {
        expect(initial, 1);
      } else {
        expect(initial, 0);
        expect(await LocalDb.dayResult(edDay), before);
        if (mode == 'force') {
          expect(await engine.runDays(edProfile, {edDay}, force: true), 1);
        } else {
          await LocalDb.setCursor('baseline_sig', 'stale');
          expect(await engine.rescanRecent(edProfile), 1);
          expect(await LocalDb.getCursor('baseline_sig'), isNot('stale'));
        }
      }
      final after = (await LocalDb.dayResult(edDay))!;
      expect(after['payload_json'], isNot(before!['payload_json']));
      expect(after['algo_version'], kAlgoVersion);
      expect(LocalDb.isMeasuredDayRow(after), isTrue);
    });
  }
}
