import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/compute/derivation_engine.dart';
import 'package:openstrap_edge/compute/inputs/canonical.dart';
import 'package:openstrap_edge/data/db.dart';

import 'support/ed2a_recalc_fixture.dart';

Future<void> _row(String id, String adapter, int seen) async {
  final db = await LocalDb.instance;
  await db.insert('device', {
    'id': id,
    'adapter_id': adapter,
    'first_seen': 1,
    'last_seen': seen,
    'role': id.isEmpty ? 'primary' : 'paired',
  });
}

void main() {
  setUpAll(edInit);
  setUp(() async {
    await edFresh('u08_selection.db');
    await _row('old', 'garmin', 2);
    await _row('new', 'garmin', 1);
    await _row('strap', 'ble_hrs', 3);
  });
  tearDown(() async {
    onWearableDaysChanged = null;
    endWearableDayIndexPass();
    LocalDb.sessionWearableDeviceId = null;
    await edDrop();
  });

  test('paired_row_prefers_adoption_over_newer_sync', () async {
    expect(await activeWearableId(), 'old');
    expect(await LocalDb.getCursor(kActiveWearableCursor), 'old');
    await setActiveWearable(null);
    expect(await activeWearableId(), isNull);
    expect((await pairedRowOf('garmin'))?['id'], 'old');
    await adoptPairedWearable('strap', 'ble_hrs');
    expect(await LocalDb.getCursor(kActiveWearableCursor), kNoActiveWearable);
    expect(await LocalDb.getCursor(wearableEnabledCursor('ble_hrs')), isNull);
    await adoptPairedWearable('new', 'garmin');
    final db = await LocalDb.instance;
    await db.update(
      'device',
      {'last_seen': 9},
      where: 'id = ?',
      whereArgs: ['old'],
    );
    expect((await LocalDb.deviceRows()).first['id'], 'old');
    expect((await pairedRowOf('garmin'))?['id'], 'new');
    expect(await activeWearable(), ('new', 'garmin'));
    expect((await pairedRowOf('ble_hrs'))?['id'], 'strap');
    expect(await pairedRowOf('oura'), isNull);
    await LocalDb.deleteDevice('new');
    expect(await activeWearableId(), 'old');
    expect(await LocalDb.getCursor(kActiveWearableCursor), 'old');
  });

  test('off_and_coros_flags_mask_selection_and_rankings', () async {
    await _row('watch', 'coros', 4);
    await _row('', 'gen4', 5);
    await LocalDb.setCursor(wearableEnabledCursor('coros'), '1');
    const ids = ['watch', 'old', '', 'missing', 'strap'];
    expect(await activeWearable(), isNull);
    expect(await flagOnOrPrimary(ids), ['', 'missing']);
    expect(await deviceFlagOn(null), isFalse);
    expect(await deviceFlagOn('missing'), isFalse);
    expect(await deviceFlagOn('watch'), isFalse);
    expect(await wearableEnabled('coros'), isFalse);
    expect(isWearableRow({'id': '', 'adapter_id': 'garmin'}), isFalse);
    expect(
      isWearableRow({'id': 'x', 'adapter_id': 'garmin', 'role': 'primary'}),
      isFalse,
    );
    expect(isWearableRow({'id': 'x', 'adapter_id': 'unknown'}), isFalse);
    await useDevice('old', 'garmin', true);
    await setWearableEnabled('ble_hrs', true);
    expect(await deviceFlagOn('old'), isTrue);
    expect(await flagOnOrPrimary(ids), ['old', '', 'missing', 'strap']);
    expect(await flagOnOrPrimary(ids, bandDay: true), ['', 'missing']);
    await useDevice('old', 'garmin', false);
    expect(await activeWearable(), isNull);
    expect(await flagOnOrPrimary(ids), ['', 'missing', 'strap']);
  });

  test('selection_refreshes_exact_session_sources', () async {
    await setWearableEnabled('ble_hrs', true);
    await setWearableEnabled('polar_pmd', true);
    await adoptPairedWearable('new', 'garmin');
    expect(LocalDb.sessionSensorSources, {'ble_hrs', 'polar_pmd'});
    expect(LocalDb.sessionStampSourcesOn, {'ble_hrs', 'polar_pmd', 'garmin'});
    expect(LocalDb.sessionWearableSource, 'garmin');
    expect(LocalDb.sessionWearableDeviceId, 'new');
    await setActiveWearable('old');
    expect(LocalDb.sessionWearableDeviceId, 'old');
    await setWearableEnabled('ble_hrs', false);
    expect(LocalDb.sessionSensorSources, {'polar_pmd'});
    await setWearableEnabled('polar_pmd', false);
    await setWearableEnabled('garmin', false);
    expect(LocalDb.sessionStampSourcesOn, isEmpty);
    expect(LocalDb.sessionWearableSource, isNull);
    expect(LocalDb.sessionWearableDeviceId, isNull);
  });

  test('a same-brand replacement retains old days without rederiving them', () async {
    final moved = <Set<String>>[];
    onWearableDaysChanged = (days) async => moved.add(days);
    await adoptPairedWearable('old', 'garmin');
    await edRows(edStart, edStart + 1, id: 'old', family: 'garmin', source: 'garmin');
    await LocalDb.putDayResult(
      dayId: edDay,
      algoVersion: kAlgoVersion,
      payloadJson: '{"date":"$edDay"}',
      windowJson: '{}',
      finalized: true,
    );
    final saved = await LocalDb.dayResult(edDay);
    expect(saved, isNotNull);
    await adoptPairedWearable('new', 'garmin');
    expect(await activeWearable(), ('new', 'garmin'));
    expect(LocalDb.sessionWearableDeviceId, 'new');
    expect(await LocalDb.dayResult(edDay), saved);
    expect(moved, isEmpty);
  });

  test('adoption_awaits_one_rederive_after_refresh_and_recheck', () async {
    // 435dcc4f8 keeps same-brand history. A different brand still needs
    // the coverage recheck before the old wearable's days can be cleared.
    await _row('ring', 'oura', 1);
    final moved = <Set<String>>[];
    onWearableDaysChanged = (days) async => moved.add(days);
    await adoptPairedWearable('old', 'garmin');
    expect(moved, isEmpty);
    await edRows(
      edStart,
      edStart + 1,
      id: 'old',
      family: 'garmin',
      source: 'garmin',
    );
    beginWearableDayIndexPass();
    expect(await wearableRecTsMaxByDay(('old', 'garmin')), {edDay: edStart});
    final changed = LocalDb.deviceRowChanged.stream.first.then(
      (id) => (id, LocalDb.sessionWearableDeviceId, debugWearableDayIndexSize),
    );
    final waiting = Completer<void>();
    final callback = Completer<void>();
    final release = Completer<void>();
    onWearableDaysChanged = (days) async {
      moved.add(days);
      callback.complete();
      await release.future;
    };
    var done = false;
    DerivationEngine.debugRunning = true;
    // Observe the first whileIdle wait, so the late band row arrives after
    // the initial coverage read and before the under-latch recheck.
    final pair = runZoned(
      () => adoptPairedWearable('ring', 'oura').then((_) {
        done = true;
      }),
      zoneSpecification: ZoneSpecification(
        createTimer: (self, parent, zone, duration, f) {
          if (duration == const Duration(milliseconds: 250) &&
              !waiting.isCompleted) {
            waiting.complete();
          }
          return parent.createTimer(zone, duration, f);
        },
      ),
    );
    try {
      await waiting.future.timeout(const Duration(seconds: 10));
      expect(await changed, ('', 'ring', 0));
      expect(moved, isEmpty);
      await edRows(edStart + 5, edStart + 6);
      DerivationEngine.debugRunning = false;
      await callback.future.timeout(const Duration(seconds: 10));
      expect(done, isFalse);
      expect(await activeWearable(), ('ring', 'oura'));
      expect(moved, [
        {edDay},
      ]);
    } finally {
      DerivationEngine.debugRunning = false;
      release.complete();
      await pair;
    }
    expect(done, isTrue);
    expect(moved, hasLength(1));
  });
}
