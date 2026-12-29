import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/compute/manual_session.dart';
import 'package:openstrap_edge/data/activity_store.dart';
import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/data/local_repository_impl.dart';
import 'package:openstrap_edge/gps/route_models.dart';
import 'package:openstrap_edge/models/activity_suggestion.dart';
import 'package:openstrap_edge/state/app_state.dart' show createLocalRepository;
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

  Matcher window(ManualWindowError error) =>
      isA<ManualWindowException>().having((e) => e.error, 'error', error);

  test('create_confirm_and_retime_keep_session_rows', () async {
    final old = await suggest(start);
    await edRows(start, end);
    await edRows(end, end + 1, hr: 212);
    final logged = await create();
    expect(logged, {'workout_id': id, 'unscored': false, 'hr_samples': 600});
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
    expect(edited, {'workout_id': id, 'unscored': false, 'hr_samples': 481});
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
    await db.execute(
      """CREATE TRIGGER reject_stamp BEFORE INSERT ON session_sensor
        BEGIN SELECT RAISE(ABORT,'reject stamp'); END""",
    );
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
}
