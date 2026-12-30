import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/alarms/core/legacy_schedule.dart';
import 'package:openstrap_edge/compute/derivation_engine.dart';
import 'package:openstrap_edge/compute/profile.dart';
import 'package:openstrap_edge/data/auto_backup.dart';
import 'package:openstrap_edge/data/backup_storage.dart';
import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/data/storage_operation.dart';
import 'package:openstrap_edge/data/substrate_archive.dart';
import 'package:openstrap_edge/platform/prefs.dart';
import 'package:openstrap_edge/state/alarm_schedule.dart';
import 'package:openstrap_edge/state/app_state.dart';
import 'package:openstrap_edge/sync/background_sync.dart';
import 'package:openstrap_edge/sync/reset_gate.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'backup_support.dart';

class _App extends AppState {
  _App() : super.forTesting();
  bool due = false;
  @override
  List<AlarmItem> get alarms {
    if (!due) return const [];
    final then = DateTime.now().add(const Duration(minutes: 2));
    return [
      AlarmItem(
        id: 'daily',
        hour: then.hour,
        minute: then.minute,
        weekdaysMask: kAlarmEveryDayMask,
      ),
    ];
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

  for (final heavy in [false, true]) {
    test(
      'headless cleanup defers for a persisted alarm and resumes, heavy=$heavy',
      () async {
        final db = await LocalDb.instance;
        final app = _App()..due = true;
        addTearDown(app.dispose);
        await db.insert('alarms', app.alarms.single.toRow());
        final prefs = await SharedPreferences.getInstance();
        final known = await loadPersistedAlarms(prefs, ignoreMirrorError: true);
        expect(nextAlarmHit(known, DateTime.now()), isNotNull);
        const key = LocalDb.kReencodeCursorKey;
        await LocalDb.deleteComputeFreshness(key);

        final first = await createHeadlessDerivationEngine();
        await first.run(const Profile(), heavy: heavy);
        expect(await LocalDb.computeFreshness(key), isNull);
        expect(first.running, isFalse);

        await db.update('alarms', {'enabled': 0});
        final later = await createHeadlessDerivationEngine();
        await later.run(const Profile(), heavy: heavy);
        expect(await LocalDb.computeFreshness(key), isNotNull);
      },
    );
  }

  // Why: a deferred re-encode alone says nothing about the raw prune.
  // Catches: the heavy pass drops the alarm check before and inside pruning.
  test('a heavy pass defers the decoded prune until the alarm clears', () async {
    final db = await LocalDb.instance;
    const edge = 1790000000;
    final old = edge - const Duration(days: 20).inSeconds;
    final batch = db.batch();
    for (final start in [old, edge]) {
      for (var i = 0; i < 120; i++) {
        final ts = start + i;
        batch.insert('decoded_onehz', {
          'device_id': '',
          'rec_ts': ts,
          'counter': ts,
          'ts_ms': ts * 1000,
          'hr': 60,
        });
      }
    }
    await batch.commit(noResult: true);
    Future<int> rowsBeforeEdge() async => (await db.query(
      'decoded_onehz',
      columns: ['rec_ts'],
      where: 'rec_ts < ?',
      whereArgs: [edge],
    )).length;

    Future<int> pass(StorageRingWindow window) => DerivationEngine.scheduled(
      background: true,
      ringWindow: () => window,
    ).run(const Profile(), heavy: true);

    await pass(const StorageRingWindow(untilRing: Duration(minutes: 1)));
    expect(await rowsBeforeEdge(), 120);
    await pass(const StorageRingWindow());
    expect(await rowsBeforeEdge(), 0);
    expect(await db.query('decoded_onehz'), hasLength(120));
  });

  test(
    'headless cleanup sees a deadline beyond the first alarm page',
    () async {
      final db = await LocalDb.instance;
      final app = _App()..due = true;
      addTearDown(app.dispose);
      final late = DateTime.now().add(const Duration(hours: 2));
      final batch = db.batch();
      for (var i = 0; i < 400; i++) {
        batch.insert(
          'alarms',
          AlarmItem(
            id: 'a-$i',
            hour: late.hour,
            minute: late.minute,
            weekdaysMask: kAlarmEveryDayMask,
          ).toRow(),
        );
      }
      batch.insert('alarms', app.alarms.single.toRow());
      await batch.commit(noResult: true);
      final engine = await createHeadlessDerivationEngine();
      await engine.run(const Profile());
      expect(
        await LocalDb.computeFreshness(LocalDb.kReencodeCursorKey),
        isNull,
      );
    },
  );

  test(
    'headless cleanup respects a legacy one-time alarm before migration',
    () async {
      final at = DateTime.now().add(const Duration(seconds: 90));
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        kOnceAlarmsKey,
        '[${at.millisecondsSinceEpoch ~/ 1000}]',
      );
      final engine = await createHeadlessDerivationEngine();
      await engine.run(const Profile());
      expect(
        await LocalDb.computeFreshness(LocalDb.kReencodeCursorKey),
        isNull,
      );
      expect(await LocalDb.alarmRows(), isEmpty);
    },
  );

  for (final queued in [false, true]) {
    test(
      'retention saves but defers eviction near alarm, queued=$queued',
      () async {
        final app = _App()..due = !queued;
        addTearDown(app.dispose);
        final db = await LocalDb.instance;
        await LocalDb.setSubstrateArchivePolicy(
          const SubstrateArchivePolicy(-1),
        );
        const newest = 1790000000 ~/ 86400;
        for (final day in [newest - 100, newest]) {
          await db.insert('substrate_archive', {
            'device_id': '',
            'utc_day': day,
            'codec': 1,
            'from_ts': day * 86400,
            'to_ts': day * 86400 + 86399,
            'onehz_rows': 1,
            'rr_rows': 0,
            'raw_bytes': 1,
            'fingerprint': 0,
            'blob': Uint8List(1),
            'created_at': 1,
            'updated_at': 1,
          });
        }
        const policy = SubstrateArchivePolicy(30);
        DerivationEngine.debugRunning = true;
        var waited = false;
        try {
          await runZoned(
            () => app.setSubstrateArchiveWindow(policy),
            zoneSpecification: ZoneSpecification(
              createTimer: (self, parent, zone, duration, callback) {
                // Change the schedule only once whileIdle has begun waiting.
                if (duration == const Duration(milliseconds: 250)) {
                  waited = true;
                  app.due = true;
                  DerivationEngine.debugRunning = false;
                }
                return parent.createTimer(zone, duration, callback);
              },
            ),
          ).timeout(const Duration(seconds: 5));
        } finally {
          DerivationEngine.debugRunning = false;
        }
        expect(waited, queued);
        expect(await LocalDb.substrateArchivePolicy(), policy);
        expect(await db.query('substrate_archive'), hasLength(2));
        app.due = false;
        final engine = await createHeadlessDerivationEngine();
        await engine.run(const Profile());
        expect((await db.query('substrate_archive')).single['utc_day'], newest);
      },
    );
  }

  test(
    'compact refuses before vacuum when the free-space check crosses 15 minutes',
    () async {
      var window = const StorageRingWindow(untilRing: Duration(minutes: 16));
      final steps = <CompactStep>[];
      final engine = DerivationEngine(ringWindow: () => window);
      await expectLater(
        engine.compactStorage(
          freeDiskBytes: () async {
            window = const StorageRingWindow(untilRing: Duration(minutes: 15));
            return 1 << 40;
          },
          onStep: steps.add,
        ),
        throwsA(isA<StorageRingRefusal>()),
      );
      expect(steps, [CompactStep.prune]);
      expect(engine.running, isFalse);
      window = const StorageRingWindow();
      final retry = await engine.compactStorage(
        freeDiskBytes: () async => 1 << 40,
      );
      expect(retry.vacuumed, isTrue);
    },
  );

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
        final refused = expectLater(
          started,
          throwsA(predicate((e) => '$e'.contains('alarm'), 'alarm refusal')),
        );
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

  // Why: a deferred scheduled backup must still be due after the alarm.
  // Catches: AppState stops forwarding the alarm window to the exporter.
  test('AppState defers a due backup until the alarm clears', () async {
    await Prefs.reload();
    Prefs.setString(Prefs.backupCadence, BackupCadence.daily.name);
    final app = _App()..due = true;
    addTearDown(app.dispose);
    final folder = await backupDirectory();
    expect(app.backupCadence, BackupCadence.daily);
    await app.runBackupIfDue();
    expect(folder.listSync(), isEmpty);
    expect(app.lastBackupAt, isNull);

    app.due = false;
    await app.runBackupIfDue();
    expect(app.lastBackupError, isNull);
    expect(folder.listSync().whereType<File>(), hasLength(1));
    expect(app.lastBackupAt, isNotNull);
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
        if (!retried && stage == boundary) {
          ring = const StorageRingWindow(ringing: true);
        }
      }

      final store = _Destination(destination, after);
      for (var day = 1; day <= 8; day++) {
        final name = backupFileName(DateTime(2026, 1, day));
        await File('${destination.path}/$name').writeAsString('older');
      }
      Future<BackupOutcome> run() => runBackupIfDue(
        cadence: () => BackupCadence.daily,
        lastRun: () => null,
        markRun: (_) async {
          stamps++;
        },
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
      expect(
        (await store.list()).length,
        published && boundary == 'rename' ? 9 : 8,
      );
      expect(await tryStorageOperation(0, () async => 1), 1);
      retried = true;
      ring = const StorageRingWindow(ringing: false);
      expect(
        (await runBackupIfDue(
          cadence: () => BackupCadence.daily,
          lastRun: () => null,
          markRun: (_) async {
            stamps++;
          },
          storage: store,
          ringWindow: () => ring,
          exportSnapshot: () async => (await tmp.writeAsString('retry')).path,
        )).succeeded,
        isTrue,
      );
      expect(stamps, published ? 2 : 1);
      expect(await store.list(), hasLength(kBackupsKept));
    });
  }

  test(
    'cleanup waits between archive buckets and before the final purge',
    () async {
      final db = await LocalDb.instance;
      const at = 1790000000;
      await db.insert('samples', {'ts': at, 'ts_ms': at * 1000});
      for (final ts in [at, at + 90000]) {
        await db.insert('decoded_onehz', {
          'device_id': '',
          'rec_ts': ts,
          'counter': ts,
          'ts_ms': ts * 1000,
          'hr': 60,
        });
      }
      var paused = false, buckets = 0;
      StorageRingWindow window() => StorageRingWindow(ringing: paused);
      Future<int> prune() => LocalDb.pruneDecodedBeforeRecTs(
        at + 200000,
        archive: const SubstrateArchivePolicy(-1),
        ringWindow: window,
      );
      SubstrateArchive.debugBeforeBucket = () async {
        paused = ++buckets == 2;
      };
      try {
        await prune();
      } finally {
        SubstrateArchive.debugBeforeBucket = null;
      }
      expect(buckets, 2);
      expect(await db.query('substrate_archive'), hasLength(1));
      expect(await db.query('decoded_onehz'), hasLength(1));
      expect(await db.query('samples'), hasLength(1));
      paused = false;
      await prune();
      expect(await db.query('substrate_archive'), hasLength(2));
      expect(await db.query('decoded_onehz'), isEmpty);
      expect(await db.query('samples'), isEmpty);
    },
  );

  test(
    'a ring after compact starts defers housekeeping until the next pass',
    () async {
      final db = await LocalDb.instance;
      Future<bool> hasIndex() async => (await db.rawQuery(
        "SELECT 1 FROM sqlite_master WHERE name = 'idx_raw_archive_reason_ts'",
      )).isNotEmpty;
      var window = const StorageRingWindow();
      final engine = DerivationEngine(ringWindow: () => window);
      await db.execute('DROP INDEX IF EXISTS idx_raw_archive_reason_ts');
      await engine.compactStorage(
        freeDiskBytes: () async => 0,
        onStep: (step) {
          if (step == CompactStep.prune) {
            window = const StorageRingWindow(untilRing: Duration(minutes: 2));
          }
        },
      );
      expect(await hasIndex(), isFalse);
      window = const StorageRingWindow();
      await engine.compactStorage(freeDiskBytes: () async => 0);
      expect(await hasIndex(), isTrue);
    },
  );

  test('compact rechecks after waiting for the calculation lock', () async {
    var window = const StorageRingWindow();
    final steps = <CompactStep>[];
    final engine = DerivationEngine(ringWindow: () => window);
    DerivationEngine.debugRunning = true;
    try {
      final pending = engine.compactStorage(
        freeDiskBytes: () async => 0,
        onStep: steps.add,
      );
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
