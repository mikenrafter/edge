import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/compute/derivation_engine.dart';
import 'package:openstrap_edge/data/auto_backup.dart';
import 'package:openstrap_edge/data/backup_storage.dart';
import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/data/storage_operation.dart';
import 'package:openstrap_edge/state/alarm_schedule.dart';
import 'package:openstrap_edge/state/app_state.dart';
import 'package:openstrap_edge/sync/reset_gate.dart';

import 'backup_support.dart';

class _App extends AppState {
  _App() : super.forTesting();
  bool due = false;
  @override
  List<AlarmItem> get alarms {
    if (!due) return const [];
    final then = DateTime.now().add(const Duration(minutes: 2));
    return [AlarmItem(id: 'daily', hour: then.hour, minute: then.minute,
        weekdaysMask: kAlarmEveryDayMask)];
  }
}

class _Destination extends LocalBackupStorage {
  _Destination(super.directory, this.after);
  final void Function(String) after;
  @override
  Future<BackupFile> write(File snapshot, String name) async {
    final file = await super.write(snapshot, name);
    after('write');
    return file;
  }

  @override
  Future<BackupFile> rename(BackupFile file, String name) async {
    final published = await super.rename(file, name);
    after('rename');
    return published;
  }

  @override
  Future<void> delete(BackupFile file) async {
    await super.delete(file);
    after('delete');
  }
}

void main() {
  late BackupEnv env;
  setUpAll(() async => env = await BackupEnv.create('d7_ring.sqlite'));
  tearDownAll(() => env.dispose());
  setUp(() async {
    await env.wipe();
    await LocalDb.instance;
  });

  for (final op in ['restore', 'reset', 'compact']) {
    for (final queued in [false, true]) {
      test('$op checks the cached schedule at start queued=$queued', () async {
        final app = _App()..due = !queued;
        addTearDown(app.dispose);
        final before = LocalDb.storeGeneration;
        final reset = ResetGate.generation;
        final release = Completer<void>();
        final hold = withStorageOperation(() => release.future);
        final steps = <CompactStep>[];
        final started = switch (op) {
          'reset' => app.resetAllData(),
          'restore' => app.importEdgeBackup('${env.root.path}/absent.sqlite'),
          _ => app.compactDatabase(onStep: steps.add),
        };
        final refused = expectLater(started,
            throwsA(predicate((e) => '$e'.contains('alarm'), 'alarm refusal')));
        // Let reset finish its sensor lookup and queue before changing time.
        await LocalDb.deviceRows();
        app.due = true;
        release.complete();
        await hold;
        await refused;
        expect(steps, isEmpty);
        expect(ResetGate.generation, reset);
        expect(ResetGate.active, isFalse);
        expect(LocalDb.storeGeneration, before);
        expect(DerivationEngine().running, isFalse);
        expect(await tryStorageOperation(0, () async => 1), 1);
      });
    }
  }

  test('ring_boundaries_pause_or_refuse_without_blocking_ring', () {
    const tick = Duration(microseconds: 1);
    const pause = Duration(minutes: 2);
    const refusal = Duration(minutes: 15);
    for (final (time, yieldWork, refuse) in [
      (refusal + tick, false, false),
      (refusal, false, true),
      (pause + tick, false, true),
      (pause, true, true),
      (Duration.zero, true, true),
    ]) {
      final window = StorageRingWindow(untilRing: time);
      expect(window.shouldYield, yieldWork);
      expect(window.shouldRefuse, refuse);
    }
    const active = StorageRingWindow(ringing: true);
    expect(active.shouldYield, isTrue);
    expect(active.shouldRefuse, isTrue);
    const ended = StorageRingWindow(ringing: false);
    expect(ended.shouldYield, isFalse);
    expect(ended.shouldRefuse, isFalse);
  });

  for (final boundary in ['queued', 'snapshot', 'write', 'rename', 'delete']) {
    test('automatic backup yields after $boundary then resumes', () async {
      var ring = const StorageRingWindow();
      var retried = false;
      var exports = 0, stamps = 0, deletes = 0;
      final destination = await env.root.createTemp('destination');
      final tmp = File('${env.root.path}/snapshot');
      void after(String stage) {
        if (stage == 'delete') deletes++;
        if (!retried && stage == boundary) ring = const StorageRingWindow(ringing: true);
      }
      final store = _Destination(destination, after);
      for (var day = 1; day <= 8; day++) {
        final name = backupFileName(DateTime(2026, 1, day));
        await File('${destination.path}/$name').writeAsString('older');
      }
      Future<BackupOutcome> run() => runBackupIfDue(
        cadence: () => BackupCadence.daily,
        lastRun: () => null,
        markRun: (_) async { stamps++; },
        storage: store,
        ringWindow: () => ring,
        exportSnapshot: () async {
          exports++;
          await tmp.writeAsString('snapshot');
          after('snapshot');
          return tmp.path;
        },
      );
      final release = Completer<void>();
      final hold = withStorageOperation(() => release.future);
      final pending = run();
      if (boundary == 'queued') {
        ring = const StorageRingWindow(untilRing: Duration(minutes: 2));
      }
      release.complete();
      await hold;
      final result = await pending;
      final published = ['rename', 'delete'].contains(boundary);
      expect(result.error, isNull);
      expect(result.skipped, !published);
      expect(result.succeeded, published);
      expect(exports, boundary == 'queued' ? 0 : 1);
      expect(stamps, published ? 1 : 0);
      expect(deletes, ['write', 'delete'].contains(boundary) ? 1 : 0);
      expect(await tmp.exists(), isFalse);
      expect((await store.list()).length,
          published && boundary == 'rename' ? 9 : 8);
      expect(await tryStorageOperation(0, () async => 1), 1);
      retried = true;
      ring = const StorageRingWindow(ringing: false);
      expect((await runBackupIfDue(
        cadence: () => BackupCadence.daily, lastRun: () => null,
        markRun: (_) async { stamps++; }, storage: store,
        ringWindow: () => ring,
        exportSnapshot: () async => (await tmp.writeAsString('retry')).path,
      )).succeeded, isTrue);
      expect(stamps, published ? 2 : 1);
      expect(await store.list(), hasLength(kBackupsKept));
    });
  }

  test('compact rechecks after waiting for the calculation lock', () async {
    var window = const StorageRingWindow();
    final steps = <CompactStep>[];
    final engine = DerivationEngine(ringWindow: () => window);
    DerivationEngine.debugRunning = true;
    try {
      final pending = engine.compactStorage(
          freeDiskBytes: () async => 0, onStep: steps.add);
      await Future<void>.delayed(Duration.zero);
      window = const StorageRingWindow(untilRing: Duration(minutes: 15));
      DerivationEngine.debugRunning = false;
      await expectLater(pending, throwsStateError);
      expect(steps, isEmpty);
      expect(engine.running, isFalse);
    } finally {
      DerivationEngine.debugRunning = false;
    }
  });
}
