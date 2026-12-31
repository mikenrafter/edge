import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/data/activity_store.dart';
import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/data/local_repository_impl.dart';
import 'package:openstrap_edge/days/core/manual_window.dart';
import 'package:openstrap_edge/health/health_export.dart';
import 'package:openstrap_edge/health/health_nap_export.dart';
import 'package:openstrap_edge/import/whoop_import.dart';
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
  final end = start + 1800;
  const channel = MethodChannel('flutter_health');
  final calls = <String>[];
  late Database db;
  late LocalRepositoryImpl repo;
  late ActivityStore store;
  late int refreshes;

  setUpAll(edInit);
  setUp(() async {
    await edFresh('u38_reactions');
    SharedPreferences.setMockInitialValues({kHealthSyncPref: true});
    db = await LocalDb.instance;
    await db.update('activity_review_meta', {'activated_at': start - 1});
    store = ActivityStore(db);
    refreshes = 0;
    repo = createLocalRepository(
      getProfileMap: () => edProfile.toMap(),
      onActivitiesChanged: () async {
        refreshes++;
      },
    );
    calls.clear();
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'delete') {
        final args = call.arguments as Map;
        expect(args['dataTypeKey'], 'WORKOUT');
        calls.add('delete ${args['startTime']} ${args['endTime']}');
      }
      if (call.method == 'writeWorkoutData') calls.add('write');
      return true;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
  });
  tearDown(edDrop);

  Future<void> drain() async {
    // Let the preference read enqueue the unawaited export, then join its lock.
    await Future<void>.delayed(Duration.zero);
    await HealthExporter.shared.debugRunLocked(() async {});
  }

  String deletion(int from, int until) =>
      'delete ${from * 1000} ${until * 1000}';

  Future<void> reject(String operation) => db.execute(
    "CREATE TRIGGER refuse BEFORE $operation BEGIN SELECT RAISE(ABORT,'refused'); END",
  );
  Future<void> rejected(Future<Object?> action) =>
      expectLater(action, throwsA(predicate((e) => '$e'.contains('refused'))));
  Future<void> allow() => db.execute('DROP TRIGGER refuse');

  test('offline_workout_exports_once_after_commit', () async {
    final suggestion = (await store.reconcile(ActivityKind.workout, [
      {'start_ts': start, 'end_ts': end},
    ])).single;
    final id = 'suggestion:${suggestion.id}';
    await reject('UPDATE ON activity_suggestions');
    await rejected(repo.confirmActivity(suggestion));
    await drain();
    expect(await LocalDb.session(id), isNull);
    expect(refreshes, 0);
    expect(calls, isEmpty);
    await allow();

    // A caller can complete with the exporter blocked. A queued export must
    // then use the committed row as it stands when the lock is granted.
    final release = Completer<void>();
    final hold = HealthExporter.shared.debugRunLocked(() => release.future);
    try {
      await repo
          .confirmActivity(suggestion)
          .timeout(const Duration(seconds: 5));
      expect((await LocalDb.session(id))!['end_ts'], end);
      expect(refreshes, 1);
      expect(calls, isEmpty);
      await LocalDb.setSessionWindow(id, start, end - 60);
    } finally {
      release.complete();
      await hold;
    }
    await drain();
    expect(calls, [deletion(start, end - 60), 'write']);

    calls.clear();
    await reject('UPDATE ON sessions');
    await rejected(repo.setWorkoutPrivate(id, true));
    await drain();
    expect(calls, isEmpty);
    await allow();
    await repo.setWorkoutPrivate(id, true);
    await drain();
    expect(calls, [deletion(start, end - 60)]);
    calls.clear();
    await repo.setWorkoutPrivate(id, false);
    await drain();
    expect(calls, [deletion(start, end - 60), 'write']);

    calls.clear();
    await edSession(id: 'live', status: 'live', start: end + 60);
    await reject('UPDATE ON sessions');
    await rejected(repo.endWorkout('live'));
    await drain();
    expect((await LocalDb.session('live'))!['status'], 'live');
    expect(calls, isEmpty);
    await allow();
    // 3a6102b1a distinguishes a real end from a replay or an unknown ID.
    expect(await repo.endWorkout('live'), {'workout_id': 'live', 'ended': true});
    await drain();
    final ended = (await LocalDb.session('live'))!;
    expect(ended['status'], 'done');
    expect(calls, [deletion(end + 60, ended['end_ts'] as int), 'write']);
    calls.clear();
    expect(await repo.endWorkout('live'), {'workout_id': 'live', 'ended': false});
    expect(await repo.endWorkout('missing'), {
      'workout_id': 'missing',
      'ended': false,
    });
    await drain();
    expect(await LocalDb.session('live'), ended);
    expect(calls, isEmpty);

    SharedPreferences.setMockInitialValues({kHealthSyncPref: false});
    await repo.setWorkoutPrivate(id, true);
    await drain();
    expect((await LocalDb.session(id))!['private'], 1);
    expect(calls, isEmpty);
    expect(refreshes, 1);
    expect(await db.query('day_result'), isEmpty);
  });

  test('nap_confirm_serializes_and_does_not_wait_for_export', () async {
    final nap = (await store.reconcile(ActivityKind.nap, [
      {'start': start, 'end': end, 'confidence': 0.6},
    ])).single;
    await reject('UPDATE ON activity_suggestions');
    await rejected(repo.confirmActivity(nap));
    expect(await db.query('sleep_nap'), isEmpty);
    expect(refreshes, 0);
    await allow();

    final exporter = HealthNapExporter.shared;
    final releaseDay = Completer<void>();
    final releaseEdit = Completer<void>();
    final day = exporter.synchronized(() async {
      await exporter.exportDayNaps(edLabel(start));
      await releaseDay.future;
    });
    final confirm = repo.confirmActivity(nap);
    // This edit queues after confirmation and before its platform export.
    // A confirm that awaited the export would deadlock behind this edit.
    final editing = Completer<void>();
    final edit = exporter.synchronized(() async {
      editing.complete();
      await releaseEdit.future;
      await db.delete('sleep_nap');
    });
    try {
      await Future<void>.delayed(Duration.zero);
      expect((await store.get(nap.id))!.status, ActivityReviewStatus.pending);
      expect(refreshes, 0);
      releaseDay.complete();
      await editing.future.timeout(const Duration(seconds: 5));
      await confirm.timeout(const Duration(seconds: 5));
      final row = (await db.query('sleep_nap')).single;
      expect(row['day_id'], edLabel(start));
      expect(row['source'], 'confirmed');
      expect(row['start_ts'], start);
      expect(row['end_ts'], end);
      expect(refreshes, 1);
    } finally {
      if (!releaseDay.isCompleted) releaseDay.complete();
      releaseEdit.complete();
      await day;
      await edit;
    }
    await exporter.synchronized(() async {});
    expect(await db.query('sleep_nap'), isEmpty);
    expect(refreshes, 1);
  });

  test('nap_confirm_exports_the_edited_window_once_on_apple', () async {
    const sleep = MethodChannel('openstrap/healthkit_sleep');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final writes = <(String, int, int)>[];
    messenger.setMockMethodCallHandler(sleep, (call) async {
      final args = call.arguments as Map;
      writes.add((
        call.method,
        args['startTime'] as int,
        args['endTime'] as int,
      ));
      return true;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(sleep, null));

    final nap = (await store.reconcile(ActivityKind.nap, [
      {'start': start, 'end': end, 'confidence': 0.6},
    ])).single;
    final editedEnd = end - 30;
    await repo.confirmActivity(nap, endTs: editedEnd);
    // Confirmation queues the write before returning. Join the same lock to
    // observe every platform call, including a duplicate, without a timer.
    await HealthNapExporter.shared.synchronized(() async {});
    expect(writes, [
      if (HealthExporter.isApple)
        ('replaceNap', start * 1000, editedEnd * 1000),
    ]);
  });

  test(
    'retime_refusal_keeps_old_sample_and_write_failure_releases_lock',
    () async {
      await repo.logManualWorkout(startTs: start, endTs: end, type: 'run');
      final id = 'manual:$start';
      final row = await LocalDb.session(id);
      await edSession(id: 'other', start: end + 60, end: end + 600);
      await expectLater(
        repo.setWorkoutWindow(id, startTs: start, endTs: end + 300),
        throwsA(isA<ManualWindowException>()),
      );
      expect(calls, isEmpty);
      await reject('INSERT ON sessions');
      await rejected(
        repo.setWorkoutWindow(id, startTs: start, endTs: end - 60),
      );
      expect(await LocalDb.session(id), row);
      // A local rollback does not put back the old platform sample.
      expect(calls, [deletion(start, end)]);
      await allow();
      expect(await HealthExporter.exportWorkoutId(id), isTrue);
      expect(calls, [deletion(start, end), deletion(start, end), 'write']);
      expect(refreshes, 0);
    },
  );

  test('deleted_whoop_workout_stays_suppressed', () async {
    final at = DateTime.utc(2024, 3, 12, 9).millisecondsSinceEpoch ~/ 1000;
    final id = 'whoop_${at - 3600}';
    await edSession(id: id, start: at, end: at + 3600);
    final row = await LocalDb.session(id);
    // A malformed preference makes the importer refuse to read its list.
    SharedPreferences.setMockInitialValues({
      'whoop_import_deleted_workouts': 7,
    });
    await expectLater(repo.deleteWorkout(id), throwsA(isA<TypeError>()));
    expect(await LocalDb.session(id), row);
    await edSession(id: 'ordinary');
    await repo.deleteWorkout('ordinary');
    expect(await LocalDb.session('ordinary'), isNull);

    SharedPreferences.setMockInitialValues({});
    await reject('DELETE ON sessions');
    await rejected(repo.deleteWorkout(id));
    expect(await LocalDb.session(id), row);
    final tombstones = {id, 'whoop_$at'};
    expect(await WhoopImporter.deletedWorkoutIds(), tombstones);
    await allow();
    await repo.deleteWorkout(id);
    expect(await LocalDb.session(id), isNull);
    final tmp = Directory.systemTemp.createTempSync('u38');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final csv = File('${tmp.path}/workouts.csv')
      ..writeAsStringSync(
        'Cycle start time,Cycle end time,Cycle timezone,Workout start time,'
        'Workout end time,Activity name,Activity Strain\n'
        '2024-03-12 07:00:00,2024-03-13 07:00:00,UTC,'
        '2024-03-12 09:00:00,2024-03-12 10:00:00,Running,11.2\n',
      );
    expect((await WhoopImporter.importFiles([csv.path])).workouts, 0);
    expect(await LocalDb.session('whoop_$at'), isNull);
    expect(await WhoopImporter.deletedWorkoutIds(), tombstones);
    expect(refreshes, 0);
    expect(calls, isEmpty);
  });
}
