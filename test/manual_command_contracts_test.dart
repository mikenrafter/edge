import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/compute/manual_session.dart';
import 'package:openstrap_edge/data/activity_store.dart';
import 'package:openstrap_edge/data/day_label.dart';
import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/data/local_repository_impl.dart';
import 'package:openstrap_edge/gps/route_models.dart';
import 'package:openstrap_edge/health/health_export.dart' show kHealthSyncPref;
import 'package:openstrap_edge/models/activity_suggestion.dart';
import 'package:openstrap_edge/days/core/activity_kind.dart' show ActivityKind;
import 'package:openstrap_edge/state/app_state.dart' show createLocalRepository;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'support/ed2a_recalc_fixture.dart';

void main() {
  final now = DateTime.now();
  final start =
      DateTime(now.year, now.month, now.day - 1, 10).millisecondsSinceEpoch ~/
      1000;
  final end = start + 600;
  final id = 'manual:$start';
  late LocalRepositoryImpl repo;
  late ActivityStore store;
  late Database db;
  late int refreshes;
  late Map<String, dynamic>? profile;

  setUpAll(edInit);
  setUp(() async {
    await edFresh('u10_manual');
    db = await LocalDb.instance;
    await db.update('activity_review_meta', {'activated_at': start - 1});
    store = ActivityStore(db);
    LocalDb.sessionSensorSources = {'ble_hrs'};
    LocalDb.sessionWearableSource = 'garmin';
    refreshes = 0;
    profile = null;
    repo = createLocalRepository(
      getProfileMap: () => profile,
      onActivitiesChanged: () async {
        refreshes++;
      },
    );
    profile = edProfile.toMap();
  });
  tearDown(edDrop);

  Future<ActivitySuggestion> suggest(int at) async =>
      (await store.reconcile(ActivityKind.workout, [
        {'start_ts': at, 'end_ts': at + 1800},
      ])).single;
  Future<Map<String, dynamic>> create({String type = 'run', int? until}) =>
      repo.logManualWorkout(
        startTs: start,
        endTs: until ?? end,
        type: type,
        source: 'coach',
      );
  Future<void> route() => LocalDb.appendRoutePoints(id, [
    RoutePoint(seq: 0, tsMs: start * 1000, lat: 51.5, lng: -0.12).toRow(id),
  ]);
  Future<Map<String, Object?>> snapshot() async => {
    for (final name in [
      'sessions',
      'workout_route',
      'activity_suggestions',
      'session_sensor',
      'day_result',
    ])
      name: await db.query(name),
    'refreshes': refreshes,
  };
  Future<void> refuses(
    Future<Object?> Function() command,
    Matcher error,
  ) async {
    final before = await snapshot();
    await expectLater(command(), throwsA(error));
    expect(await snapshot(), before);
  }

  Future<void> rejectSensorStamp() =>
      db.execute("""CREATE TRIGGER reject_stamp BEFORE INSERT ON session_sensor
        BEGIN SELECT RAISE(ABORT,'reject stamp'); END""");

  Matcher window(ManualWindowError error) =>
      isA<ManualWindowException>().having((e) => e.error, 'error', error);

  test('create_confirm_and_retime_keep_session_rows', () async {
    final old = await suggest(start);
    await edRows(start, end);
    await edRows(end, end + 1, hr: 212);
    final logged = await create();
    // a61f18a7c reports coverage separately from the sample count.
    expect(logged, {
      'workout_id': id,
      'unscored': false,
      'covers_window': true,
      'hr_samples': 600,
    });
    final row = (await LocalDb.session(id))!;
    expect(row['source'], 'coach');
    expect(row['device_family'], 'gen4');
    expect(row['max_hr'], 170);
    expect(row['avg_hr'], 170);
    expect(row['calories'], isPositive);
    expect(row['strain'], isNull, reason: 'no quiet history');
    expect(await LocalDb.sessionSensorsOf(id), isEmpty);
    expect((await store.get(old.id))!.status, ActivityReviewStatus.superseded);
    expect(await create(), logged);
    expect(await LocalDb.session(id), row);
    final overlaps = window(ManualWindowError.overlapsExisting);
    await refuses(() => create(type: 'walk'), overlaps);
    await refuses(() => create(until: end + 60), overlaps);
    await route();
    final points = await db.query('workout_route');
    expect(points, hasLength(1));
    await db.update('sessions', {'private': 1, 'rpe': 7});
    await edRows(start + 2000, start + 2600, family: 'gen5');
    final moved = await repo.setWorkoutWindow(
      id,
      startTs: start + 2000,
      endTs: start + 2600,
    );
    expect(moved, logged);
    expect(await LocalDb.session(id), {
      ...row,
      'private': 1,
      'rpe': 7,
      'start_ts': start + 2000,
      'end_ts': start + 2600,
    });
    expect(await db.query('workout_route'), points);
    final replacement = await create();
    expect(replacement['workout_id'], startsWith('$id:'));
    expect(await create(), replacement);
    expect(await db.query('workout_route'), points);

    final first = await suggest(start + 4000);
    final second = await suggest(start + 7000);
    await edRows(first.startTs, first.startTs + 120);
    await db.update(
      'decoded_onehz',
      {'device_family': null},
      where: 'rec_ts = ?',
      whereArgs: [first.startTs],
    );
    await repo.confirmActivity(
      first,
      endTs: second.endTs,
      workoutType: 'cycling',
      mergeWith: [second],
    );
    final saved = (await LocalDb.session('suggestion:${first.id}'))!;
    expect(saved['start_ts'], first.startTs);
    expect(saved['end_ts'], second.endTs);
    expect(saved['type'], 'cycling');
    expect(saved['device_family'], isNull);
    expect(await LocalDb.sessionSensorsOf(saved['id']), isEmpty);
    expect((await store.get(first.id))!.status, ActivityReviewStatus.confirmed);
    expect(
      (await store.get(second.id))!.status,
      ActivityReviewStatus.superseded,
    );
    expect(await store.pending(), isEmpty);
    final empty = start + 10000;
    final result = await repo.logManualWorkout(
      startTs: empty,
      endTs: empty + 600,
      type: 'walk',
    );
    expect(result, {
      'workout_id': 'manual:$empty',
      'unscored': true,
      'covers_window': false,
      'hr_samples': 0,
    });
    final unscored = (await LocalDb.session('manual:$empty'))!;
    for (final key in [
      'strain',
      'calories',
      'max_hr',
      'avg_hr',
      'device_family',
    ]) {
      expect(unscored[key], isNull);
    }
    expect(refreshes, 1);
    expect(await db.query('day_result'), isEmpty);
  });

  test('unobserved_or_conflicting_edit_preserves_old_session', () async {
    await edSession(id: 'other', start: end + 200, end: end + 800);
    await edSession(
      id: 'live',
      status: 'live',
      start: end + 1200,
      end: end + 1800,
    );
    for (final key in ['live', 'missing']) {
      await refuses(
        () => repo.setWorkoutWindow(key, startTs: start, endTs: end),
        isA<StateError>(),
      );
    }
    // A minute of wearable HR followed by a 1 Hz strap.
    await edRows(start, start + 1, source: 'garmin');
    await edRows(start + 60, end, source: 'ble_hrs');
    await create();
    await route();
    expect(await LocalDb.sessionSensorsOf(id), {'ble_hrs', 'garmin'});
    await refuses(
      () => repo.setWorkoutWindow(id, startTs: start, endTs: end + 400),
      window(ManualWindowError.overlapsExisting),
    );
    final lost = window(ManualWindowError.scoreNotRecomputable);
    await refuses(
      () => repo.setWorkoutWindow(id, startTs: end + 3000, endTs: end + 3600),
      lost,
    );
    await db.update(
      'sessions',
      {'trace_json': '{"trace_seconds":660}'},
      where: 'id = ?',
      whereArgs: [id],
    );
    await refuses(
      () => repo.setWorkoutWindow(id, startTs: start, endTs: end - 60),
      lost,
    );
    // Legacy traces counted the inclusive endpoint. The old 600 seconds
    // still cover one such trace, even though only 541 samples remain.
    await db.update(
      'sessions',
      {'trace_json': null, 'trace_samples': 601},
      where: 'id = ?',
      whereArgs: [id],
    );
    final edited = await repo.setWorkoutWindow(
      id,
      startTs: start,
      endTs: end - 60,
    );
    expect(edited, {
      'workout_id': id,
      'unscored': false,
      'covers_window': true,
      'hr_samples': 481,
    });
    final pending = await suggest(start + 5000);
    await db.execute(
      """CREATE TRIGGER reject_confirmation BEFORE UPDATE ON activity_suggestions
        WHEN NEW.status = 'confirmed' BEGIN SELECT RAISE(ABORT,'reject confirmation'); END""",
    );
    await refuses(
      () => repo.confirmActivity(pending),
      predicate((e) => '$e'.contains('reject confirmation')),
    );
    expect(refreshes, 0);

    // The stamp runs in a second transaction. Failure here leaves the
    // already committed edit paired with the previous wearable stamp.
    await edRows(start + 9000, start + 9600, source: 'ble_hrs');
    final before = await snapshot();
    expect(await LocalDb.sessionSensorsOf(id), {'ble_hrs', 'garmin'});
    await rejectSensorStamp();
    await expectLater(
      repo.setWorkoutWindow(id, startTs: start + 9000, endTs: start + 9600),
      throwsA(predicate((e) => '$e'.contains('reject stamp'))),
    );
    final after = await snapshot();
    final changed = (await LocalDb.session(id))!;
    expect(changed['start_ts'], start + 9000);
    expect(changed['end_ts'], start + 9600);
    expect(after, {...before, 'sessions': after['sessions']});
    expect(await LocalDb.sessionSensorsOf(id), {'ble_hrs', 'garmin'});
  });

  test('detail_and_sweep_reconcile_the_same_score', () async {
    await edSession(id: id, start: start, end: end);
    const banked = {
      'device_family': 'gen4',
      'calories': 999.0,
      'max_hr': 210,
      'zone_min_json': '[10,0,0,0,0]',
      'hrr_bpm': 32,
      'rpe': 7,
    };
    await db.update('sessions', banked);
    await LocalDb.appendRoutePoints(id, [
      for (var i = 0; i <= 30; i++)
        RoutePoint(
          seq: i,
          tsMs: (start + 11 * i) * 1000,
          lat: 40.0 + 0.009 * i / 30,
          lng: -74.0,
        ).toRow(id),
    ]);
    // 539 seconds keeps the stronger live split. One more reaches 90%.
    await edRows(start, start + 400, hr: 150);
    await edRows(end - 139, end, hr: 150);
    await edRows(end + 55, end + 65, hr: 110);
    final sparse = await repo.getWorkout(id);
    expect(sparse['zone_min_rebinned'], isFalse);
    expect(sparse['calories'], 999);
    expect(sparse['zone_min'], [10, 0, 0, 0, 0]);
    expect(sparse['max_hr'], 150);
    final partial = (await LocalDb.session(id))!;
    expect(partial['trace_samples'], 539);
    expect(partial['vo2max_estimate'], inInclusiveRange(30, 70));
    expect((await LocalDb.workoutSplits(id)).first['avg_hr'], 150);
    await edRows(start + 400, start + 401, hr: 150);
    final detail = await repo.getWorkout(id);
    expect(detail['zone_min_rebinned'], isTrue);
    expect(detail['calories'], lessThan(999));
    expect(detail['hrr60'], 32);
    final full = (await LocalDb.session(id))!;
    expect(full['trace_samples'], 540);
    expect(full['avg_hr'], 150);
    expect(full['strain'], isNull);
    expect(full['vo2max_estimate'], partial['vo2max_estimate']);
    final trace = jsonDecode(full['trace_json'] as String);
    expect(trace['trace_seconds'], 540);
    expect(trace['recovery_curve'], [
      {'sec': 60, 'drop': 40},
    ]);
    final splits = await LocalDb.workoutSplits(id);

    // Replay the same window from the unscored row through the drain path.
    await LocalDb.putWorkoutSplits(id, []);
    await edSession(id: id, start: start, end: end);
    await db.update('sessions', banked);
    expect(await repo.rescoreRecentSessions(), 1);
    expect(await LocalDb.session(id), full);
    expect(await LocalDb.workoutSplits(id), splits);

    // A no-change pass can add a missing sensor without rewriting scores
    // or dropping the old wearable. Count UPDATEs even on identical values.
    await db.execute('CREATE TEMP TABLE score_writes (id TEXT)');
    await db.execute(
      """CREATE TEMP TRIGGER count_score AFTER UPDATE OF strain ON sessions
      BEGIN INSERT INTO score_writes VALUES (NEW.id); END""",
    );
    await LocalDb.setSessionSensor(id, ['garmin']);
    await db.update('decoded_onehz', {'source': 'ble_hrs'});
    await repo.getWorkout(id);
    expect(await LocalDb.sessionSensorsOf(id), {'garmin', 'ble_hrs'});
    await repo.getWorkout(id);
    expect(await LocalDb.session(id), full);
    expect(await db.query('score_writes'), isEmpty);
    expect(refreshes, 0);
    expect(await db.query('day_result'), isEmpty);
  });

  test('partial_rescore_keeps_the_stamp_of_retained_wearable_calories', () async {
    await edSession(id: id, start: start, end: end);
    await db.update('sessions', {'device_family': 'garmin', 'calories': 220.0});
    await LocalDb.setSessionSensor(id, ['garmin']);

    // The band supplies a real calorie estimate, but only for half the run.
    // No stored strain, zones or recovery data independently require a stamp.
    await edRows(start, start + 300, hr: 140);
    await repo.getWorkout(id);
    final partial = (await LocalDb.session(id))!;
    expect(partial['trace_samples'], 300);
    expect(partial['max_hr'], 140);
    expect(partial['calories'], 220);
    expect(await LocalDb.sessionSensorsOf(id), {'garmin'});

    LocalDb.sessionWearableSource = null;
    final masked = (await LocalDb.sessionsInRange(start, end)).single;
    expect(masked['calories'], isNull);

    // With the remaining band rows the same write can replace the total
    // and drop the stamp. Turning off the wearable now leaves calories visible.
    LocalDb.sessionWearableSource = 'garmin';
    await edRows(start + 300, end, hr: 140);
    await repo.getWorkout(id);
    final complete = (await LocalDb.session(id))!;
    expect(complete['trace_samples'], 600);
    expect(complete['calories'], allOf(greaterThan(0), lessThan(220)));
    expect(await LocalDb.sessionSensorsOf(id), isEmpty);
    LocalDb.sessionWearableSource = null;
    final visible = (await LocalDb.sessionsInRange(start, end)).single;
    expect(visible['calories'], complete['calories']);
  });

  test('rescore_uses_nightly_rhr_and_the_session_family_quiet_level', () async {
    final day = DateTime.fromMillisecondsSinceEpoch(start * 1000);
    for (var i = 1; i <= 6; i++) {
      final date = dayLabelOf(DateTime(day.year, day.month, day.day - i));
      final watch = i <= 3;
      await LocalDb.putMetricSeriesValue(date, 'rhr', 68);
      await LocalDb.putMetricSeriesValue(date, 'quiet_hrr', watch ? 0.22 : 0.08);
      await db.insert('metric_method', {
        'date': date,
        'key': 'quiet_hrr',
        'method': 'test',
        'family': watch ? 'hr_1min' : 'hr_1hz',
        'class': 'measured',
      });
    }

    // The saved watch session keeps its own quiet level even after the
    // band fills the window. The profile's manual RHR is only a fallback.
    await edSession(id: id, start: start, end: end);
    await db.update('sessions', {'device_family': 'garmin'});
    await edRows(start, end, hr: 130);
    double? score(double rhr, double quiet) => strainFromPerMinuteHr(
      List.filled(10, 130.0),
      profile: edProfile,
      restingHr: rhr,
      hrMax: 184, // Rounded age estimate for edProfile, age 35.
      quietHrr: quiet,
    );
    final expected = score(68, 0.22);
    expect(expected, isNotNull);
    expect(expected, isNot(score(68, 0.08)));
    expect(expected, isNot(score(edProfile.restingHrManual!.toDouble(), 0.22)));

    final detail = await repo.getWorkout(id);
    expect(detail['strain'], expected);
    expect((await LocalDb.session(id))!['strain'], expected);
  });

  test('stale_window_never_overwrites_and_partial_sweep_retries', () async {
    await edSession(id: id, start: start, end: end, status: 'live');
    await edRows(start, start + 120, hr: 120);
    expect(await repo.rescoreRecentSessions(), 0);
    await db.update('sessions', {'status': 'done'});
    expect(await repo.rescoreRecentSessions(), 1);
    expect((await LocalDb.session(id))!['trace_samples'], 120);
    await edRows(start + 120, end + 1);
    expect(await repo.rescoreRecentSessions(), 1);
    expect((await LocalDb.session(id))!['trace_samples'], 600);

    Future<int?> peak() async => (await LocalDb.session(id))?['max_hr'];
    // The finished band window is skipped, then evicted when absent.
    await db.update('sessions', {'max_hr': 88});
    expect(await repo.rescoreRecentSessions(), 0);
    expect(await peak(), 88);
    await db.delete('sessions');
    expect(await repo.rescoreRecentSessions(), 0);
    await edSession(id: id, start: start, end: end);
    expect(await repo.rescoreRecentSessions(), 1);
    expect(await peak(), 170);
    // 21ec76373 protects the banked trace even when the window changes.
    await db.update('sessions', {'end_ts': end - 60, 'max_hr': 88});
    expect(await repo.rescoreRecentSessions(), 0);
    expect(await peak(), 88);
    expect((await LocalDb.session(id))!['trace_samples'], 600);
    // Refusal must not mark the new window as settled. With no longer
    // trace to protect, retry that exact window on the next sweep.
    await db.update('sessions', {'trace_json': null, 'trace_samples': null});
    expect(await repo.rescoreRecentSessions(), 1);
    expect((await LocalDb.session(id))!['trace_samples'], 540);
    expect(await peak(), 170);

    // Move the frontier beyond an empty window, then mix two sources.
    await db.delete('sessions');
    await edSession(id: id, start: end + 100, end: end + 300);
    await edRows(end + 301, end + 302);
    expect(await repo.rescoreRecentSessions(), 0);
    await edRows(end + 100, end + 101, source: 'garmin');
    await edRows(end + 160, end + 200, source: 'ble_hrs');
    expect(await repo.rescoreRecentSessions(), 1);
    expect(await LocalDb.sessionSensorsOf(id), {'garmin', 'ble_hrs'});
    await edRows(end + 200, end + 300, hr: 180, source: 'ble_hrs');
    expect(await repo.rescoreRecentSessions(), 1);
    expect(await peak(), 180);

    // A failed input read must not mark a finished band window settled.
    var fail = true;
    final retry = createLocalRepository(
      getProfileMap: () {
        if (fail) throw StateError('profile unavailable');
        return profile;
      },
    );
    await db.delete('session_sensor');
    await edSession(id: id, start: start, end: end);
    expect(await retry.rescoreRecentSessions(), 0);
    expect(await peak(), isNull);
    fail = false;
    expect(await retry.rescoreRecentSessions(), 1);
    expect(await peak(), 170);

    // Queue an edit on the same handle after reading HR and before the
    // command reads the anchors and rechecks the session.
    Future<void> race(Future<int> Function() edit, int expected) async {
      await edSession(id: id, start: start, end: end);
      Future<int>? pending;
      final racing = createLocalRepository(
        getProfileMap: () {
          pending ??= edit();
          return profile;
        },
      );
      expect(await racing.rescoreRecentSessions(), expected);
      expect(await pending, 1);
    }

    await race(() => db.update('sessions', {'type': 'walk', 'hrr_bpm': 28}), 1);
    final updated = (await LocalDb.session(id))!;
    expect(updated['type'], 'walk');
    expect(updated['hrr_bpm'], 28);
    expect(updated['max_hr'], 170);
    await race(() => db.update('sessions', {'end_ts': end - 1}), 0);
    expect(await peak(), isNull);
    expect((await LocalDb.session(id))!['end_ts'], end - 1);
    await race(() => db.delete('sessions'), 0);
    expect(await LocalDb.session(id), isNull);
    expect(await LocalDb.sessionSensorsOf(id), isEmpty);
    expect(refreshes, 0);
    expect(await db.query('day_result'), isEmpty);
  });

  test('repeat_confirm_backfills_only_a_missing_sensor_stamp', () async {
    final suggestion = await suggest(start);
    final sessionId = 'suggestion:${suggestion.id}';
    await edRows(start, suggestion.endTs, source: 'ble_hrs');
    await rejectSensorStamp();
    await expectLater(
      repo.confirmActivity(suggestion),
      throwsA(predicate((e) => '$e'.contains('reject stamp'))),
    );
    final committed = await db.query('sessions');
    expect(committed.single['id'], sessionId);
    expect(
      (await store.get(suggestion.id))!.status,
      ActivityReviewStatus.confirmed,
    );
    expect(await db.query('session_sensor'), isEmpty);
    expect(refreshes, 0);

    await db.execute('DROP TRIGGER reject_stamp');
    await repo.confirmActivity(suggestion);
    expect(await LocalDb.sessionSensorsOf(sessionId), {'ble_hrs'});

    // On a later retry the rows available now need not be the ones that
    // supplied the saved score. Its existing stamp still owns that score.
    await db.update('session_sensor', {'source': 'garmin'});
    await repo.confirmActivity(suggestion);
    expect(await LocalDb.sessionSensorsOf(sessionId), {'garmin'});
    expect(await db.query('sessions'), committed);
  });

  test('overlap_is_refused_before_the_old_health_sample_is_deleted', () async {
    await edRows(start, end);
    await create();
    await edSession(id: 'other', start: end + 200, end: end + 800);
    SharedPreferences.setMockInitialValues({kHealthSyncPref: true});
    const channel = MethodChannel('flutter_health');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final deletes = <(Object?, Object?, Object?)>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method != 'delete') return null;
      final args = call.arguments as Map;
      deletes.add((args['dataTypeKey'], args['startTime'], args['endTime']));
      return true;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    await refuses(
      () => repo.setWorkoutWindow(id, startTs: start, endTs: end + 400),
      window(ManualWindowError.overlapsExisting),
    );
    expect(deletes, isEmpty);

    // A valid edit must reach the same channel and clear the original range.
    await repo.setWorkoutWindow(id, startTs: start, endTs: end - 60);
    expect(deletes, [('WORKOUT', start * 1000, end * 1000)]);
  });
}
