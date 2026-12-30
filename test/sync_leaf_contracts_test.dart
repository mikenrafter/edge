// The reset epoch, the band label, the log writer and the link policy moved
// from lib/sync/ to cores that Bluetooth, storage and compute can import. Each
// has one owner, and the old path must still show that same owner.
import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/app_owners.dart';
import 'package:openstrap_edge/band/core/link_policy.dart' as core;
import 'package:openstrap_edge/band/core/paired_metadata.dart' as core;
import 'package:openstrap_edge/compute/derivation_engine.dart';
import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/notify/charge_alert_policy.dart';
import 'package:openstrap_edge/store/core/log_file.dart';
import 'package:openstrap_edge/store/core/reset_gate.dart' as core;
import 'package:openstrap_edge/sync/file_log.dart';
import 'package:openstrap_edge/sync/paired_device.dart' as sync;
import 'package:openstrap_edge/sync/reset_gate.dart' as sync;
import 'package:openstrap_edge/sync/sync_policy.dart' as sync;
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Holds every lookup until the test releases it.
class _HeldPaths extends PathProviderPlatform {
  final directory = Completer<String>();
  int lookups = 0;

  @override
  Future<String?> getApplicationDocumentsPath() {
    lookups++;
    return directory.future;
  }
}

Future<Directory> _tempDir() async {
  final dir = await Directory.systemTemp.createTemp('openstrap_leaf_');
  addTearDown(() => dir.delete(recursive: true));
  return dir;
}

LogFile _logIn(Directory dir) => LogFile(() async => dir.path);

File _live(Directory dir) => File('${dir.path}/openstrap_sync.log');
File _old(Directory dir) => File('${dir.path}/openstrap_sync.log.1');

Future<String?> _unboundLogError() => Isolate.run(() {
  try {
    appLog;
    return null;
  } on StateError catch (error) {
    return error.message;
  }
});

Future<bool> _independentStartBindsLog() => Isolate.run(
  () => withStartupOwners(() async => identical(appLog, appLog)),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    LocalDb.dbName = 'openstrap_sync_leaf_test.db';
    await databaseFactory.deleteDatabase(
      p.join(await databaseFactory.getDatabasesPath(), LocalDb.dbName),
    );
  });
  tearDownAll(() async {
    await LocalDb.close();
    await databaseFactory.deleteDatabase(
      p.join(await databaseFactory.getDatabasesPath(), LocalDb.dbName),
    );
  });

  test('one_reset_epoch_survives_failure_and_nesting', () async {
    addTearDown(() {
      core.ResetGate.resetForTest();
      DerivationEngine.debugRunning = false;
    });
    Future<void> commit(int generation) => LocalDb.commitSyncBatch(
      const [],
      const [],
      resetGeneration: generation,
    );
    await LocalDb.instance;
    final started = core.ResetGate.generation;

    // A reset that never gets the derive lock leaves the epoch alone.
    DerivationEngine.debugRunning = true;
    expect(
      await DerivationEngine.acquireForReset(bound: Duration.zero),
      isFalse,
    );
    expect(sync.ResetGate.changedSince(started), isFalse);
    await commit(started);
    DerivationEngine.debugRunning = false;

    // Both paths raise and lower one count.
    expect(await DerivationEngine.acquireForReset(), isTrue);
    sync.ResetGate.enter();
    core.ResetGate.enter();
    expect(core.ResetGate.generation, started + 2);
    sync.ResetGate.leave();
    expect(core.ResetGate.active, isTrue, reason: 'one reset still runs');
    await expectLater(commit(core.ResetGate.generation), throwsStateError);
    core.ResetGate.leave();
    DerivationEngine.releaseForReset();
    expect(sync.ResetGate.active, isFalse);

    // The writer that was paused all along is still too late.
    await expectLater(commit(started), throwsStateError);

    // A reset that throws lowers the gate, and the next writer succeeds.
    await expectLater(() async {
      core.ResetGate.enter();
      try {
        throw const FileSystemException('wipe failed');
      } finally {
        core.ResetGate.leave();
      }
    }(), throwsA(isA<FileSystemException>()));
    final next = sync.ResetGate.generation;
    expect(next, started + 3);
    await commit(next);

    // An extra leave cannot swallow the next enter.
    core.ResetGate.leave();
    sync.ResetGate.enter();
    expect(core.ResetGate.active, isTrue);
    core.ResetGate.resetForTest();
    expect(sync.ResetGate.active, isFalse);
    expect(sync.ResetGate.generation, next + 1);
  });

  test('paired_metadata_matches_persisted_label', () async {
    SharedPreferences.setMockInitialValues({});
    await LocalDb.deleteDevice();
    for (final (given, label) in const [
      ("  Abdul's WHOOP ", "Abdul's WHOOP"),
      ('4C2248092', '4C2248092'),
      ('?*', null),
      ('4C22?*', null),
      ('._-', null),
      ('   ', null),
      (null, null),
    ]) {
      expect(core.cleanDeviceLabel(given), label);
      await sync.PairedDevice.clear();
      await sync.PairedDevice.save('AA:01', given, generation: 'gen5');
      final row = await LocalDb.deviceRow();
      expect(row!['label'], label, reason: 'stored for "$given"');
      expect(row['tier'], core.kBandSourceTier);
      final core.PairedMetadata paired = (await sync.PairedDevice.load())!;
      expect(
        (paired.remoteId, paired.serial, paired.generation),
        ('AA:01', label, 'gen5'),
      );
    }
    for (final (given, generation) in const [
      ('gen4', 'gen4'),
      ('gen5', 'gen5'),
      ('ble_hrs', null),
      ('', null),
      (null, null),
    ]) {
      expect(core.cleanBandGeneration(given), generation);
    }

    // A forgotten band stays forgotten when a queued heal lands after it.
    final forget = sync.PairedDevice.clear();
    await sync.PairedDevice.save('AA:01', 'Late', onlyIfPaired: true);
    await forget;
    expect(await sync.PairedDevice.load(), isNull);

    // An install from before the table migrates through the same rules.
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('paired_remote_id', 'AA:02');
    await prefs.setString('paired_serial', '?*');
    await prefs.setString('paired_generation', 'oura');
    final migrated = (await sync.PairedDevice.load())!;
    expect(
      (migrated.remoteId, migrated.serial, migrated.generation),
      ('AA:02', null, null),
    );
    final row = await LocalDb.deviceRow();
    expect(
      (row!['remote_id'], row['label'], row['adapter_id'], row['tier']),
      ('AA:02', null, null, core.kBandSourceTier),
    );

    // Building the value directly keeps what the caller passed.
    final built = sync.PairedDevice('AA:03', '?*', generation: 'other');
    expect((built.serial, built.generation), ('?*', 'other'));
  });

  test('clock_anchor_uses_original_wall_and_device', () {
    const now = 1800000000, day = 86400, floor = 1700000000;
    // Positive drift means the strap is behind.
    expect(const core.ClockRef(device: now - 90, wall: now).driftSec, 90);
    expect(const sync.ClockRef(device: now + 90, wall: now).driftSec, -90);

    // (strap clock, set it, trust the read, suspect the phone)
    for (final (device, set, trust, suspect) in const [
      (0, true, true, false),
      (floor - 1, true, true, false),
      (now - day - 1, true, true, false),
      (now - day, false, true, false),
      (now, false, true, false),
      (now + day, false, true, false),
      (now + day + 1, true, false, true),
    ]) {
      expect(
        (
          core.ClockPolicy.shouldSetClock(device, now),
          core.ClockPolicy.acceptsClockRead(device, now),
          core.ClockPolicy.phoneClockSuspect(device, now),
        ),
        (set, trust, suspect),
        reason: 'strap clock $device',
      );
    }
    // The floor alone: close to the phone, but never set.
    expect(core.ClockPolicy.shouldSetClock(floor - 1, floor), isTrue);
    expect(core.ClockPolicy.shouldSetClock(floor, floor), isFalse);
    expect(core.ClockPolicy.phoneClockSuspect(floor - 1, 0), isFalse);
    expect(core.ClockPolicy.phoneClockSuspect(floor, 0), isTrue);

    const grace = 12 * 3600.0;
    expect(core.ClockPolicy.suspectGraceExpired(null, grace), isFalse);
    expect(core.ClockPolicy.suspectGraceExpired(5, grace + 4), isFalse);
    expect(core.ClockPolicy.suspectGraceExpired(5, grace + 5), isTrue);

    // Suspended time counts, one clock stepping forward does not, and a step
    // back never undoes the stopwatch.
    for (final (strap, wall, mono, step) in const [
      (3600.0, 3600.0, 5.0, 3600.0),
      (60.0, 90000.0, 5.0, 60.0),
      (90000.0, 60.0, 5.0, 60.0),
      (60.0, -3600.0, 5.0, 5.0),
      (-3600.0, 60.0, 5.0, 5.0),
      (-1.0, -1.0, -1.0, 0.0),
    ]) {
      expect(
        core.ClockPolicy.suspectElapsedStep(
          strapDelta: strap,
          wallDelta: wall,
          monoDelta: mono,
        ),
        step,
        reason: '$strap $wall $mono',
      );
    }

    const interval = 6 * 3600.0;
    expect(core.rtcReverifyDue(100, null), isTrue);
    expect(core.rtcReverifyDue(100 + interval - 1, 100), isFalse);
    expect(core.rtcReverifyDue(100 + interval, 100), isTrue);
    expect(core.rtcReverifyDue(99, 100), isTrue, reason: 'the wall stepped back');
  });

  test('record_window_boundaries_keep_history_safe', () {
    const now = 1800000000, day = 86400, floor = 1700000000;
    const oldest = now - 30 * day, newest = now - 20 * day;
    for (final (ts, from, to, keeps) in const [
      (floor - 1, null, null, false),
      (floor, null, null, true),
      (now + day, null, null, true),
      (now + day + 1, null, null, false),
      (oldest - 7 * day - 1, oldest, newest, false),
      (oldest - 7 * day, oldest, newest, true),
      (newest + 7 * day, oldest, newest, true),
      (newest + 7 * day + 1, oldest, newest, false),
      // Half a range, an unset start or a reversed one is no range.
      (now, oldest, null, true),
      (now, null, newest, true),
      (now, floor - 1, newest, true),
      (now, newest, oldest, true),
    ]) {
      expect(
        core.isPlausibleUnix(
          ts,
          now,
          sessionOldestUnix: from,
          sessionNewestUnix: to,
        ),
        keeps,
        reason: '$ts in $from..$to',
      );
    }
    expect(core.isCorruptFutureRtc(now + day, now), isFalse);
    expect(core.isCorruptFutureRtc(now + day + 1, now), isTrue);
    expect(core.isCorruptFutureRtc(0, now), isFalse);

    for (final (ts, shown, untrusted) in const [
      (null, false, false),
      (0, false, false),
      (1, false, true),
      (floor - 1, false, true),
      (floor, true, false),
    ]) {
      expect(
        core.plausibleRecordInstant(ts),
        shown ? DateTime.fromMillisecondsSinceEpoch(ts! * 1000) : isNull,
      );
      expect(core.recordTimestampUntrusted(ts), untrusted, reason: '$ts');
      expect(
        ChargeAlertPolicy.timestampUsable(ts, wallNowSec: floor),
        shown,
        reason: 'charge event at $ts',
      );
    }
  });

  test('prompt_and_resume_parity', () {
    final now = DateTime.utc(2026, 12, 30, 9);
    core.BandPromptRequest? plan({
      core.BandPromptRequest? smartWake,
      bool background = true,
      String? reason = core.kIosBackgroundPromptReason,
      Duration? left,
    }) => core.BandPromptPolicy.plan(
      smartWake: smartWake,
      iosBackgrounded: background,
      currentReason: reason,
      currentUntil: left == null ? null : now.add(left),
      now: now,
    );
    core.BandPromptRequest lease(Duration left) => sync.BandPromptRequest(
      intervalSeconds: 900,
      duration: const Duration(hours: 2),
      until: now.add(left),
      reason: 'ios_background',
    );
    const hour = Duration(hours: 1), tick = Duration(microseconds: 1);
    final renewed = lease(hour * 2);
    expect(plan(reason: null), renewed);
    expect(plan(left: hour + tick), lease(hour + tick));
    expect(plan(left: hour), renewed);
    expect(plan(left: -tick), renewed);
    expect(plan(reason: 'smart_wake', left: hour * 5), renewed);
    expect(
      plan(left: hour * 5),
      lease(hour * 5),
      reason: 'the wall stepped back, and the band still holds its lease',
    );
    expect(plan(background: false, left: hour * 2), isNull);
    final wake = core.BandPromptRequest.smartWake(
      target: now.add(hour),
      lease: hour,
      source: 'smart_wake',
    );
    expect((wake.intervalSeconds, wake.until), (61, now.add(hour)));
    expect(plan(smartWake: wake, left: hour * 2), wake);
    expect(plan(smartWake: wake, background: false), wake);

    for (final (seconds, armed, action) in const [
      (29, true, core.ResumeLinkAction.trust),
      (30, true, core.ResumeLinkAction.reconnect),
      (89, false, core.ResumeLinkAction.trust),
      (90, false, core.ResumeLinkAction.probe),
    ]) {
      final silence = Duration(seconds: seconds);
      expect(core.resumeLinkAction(silence, liveStreamArmed: armed), action);
      expect(
        core.isLinkStale(silence, liveStreamArmed: armed),
        action != core.ResumeLinkAction.trust,
      );
    }
    Duration silence(Duration sinceTick) => core.livenessSilence(
      sinceLastRx: hour,
      sinceLastTick: sinceTick,
      tickPeriod: const Duration(seconds: 30),
    );
    expect(silence(const Duration(seconds: 60)), hour);
    expect(silence(const Duration(seconds: 60) + tick), Duration.zero);
  });

  group('one_log_sink_across_all_entries', () {
    test('both entries share one lookup, one queue and one file', () async {
      final dir = await _tempDir();
      final paths = _HeldPaths();
      PathProviderPlatform.instance = paths;
      final sink = appLog;
      expect(
        identical(bindAppLog(() async => '/nowhere'), sink),
        isTrue,
        reason: 'a second start keeps the first sink and its queue',
      );

      final writes = [
        for (var i = 0; i < 6; i++)
          i.isEven ? appLog.write('line $i') : FileLog.write('line $i'),
      ];
      final path = FileLog.path();
      await pumpEventQueue();
      expect(paths.lookups, 1);
      paths.directory.complete(dir.path);
      await Future.wait(writes);

      expect(_live(dir).readAsLinesSync(), [
        for (var i = 0; i < 6; i++) 'line $i',
      ]);
      expect((await path, await sink.path()), (_live(dir).path, _live(dir).path));
      expect(paths.lookups, 1);
      await FileLog.clear();
      expect(_live(dir).readAsStringSync(), isEmpty);
    });

    test('a start binds the log before its first line, an unbound use fails',
        () async {
      expect(await _independentStartBindsLog(), isTrue);
      expect(await _unboundLogError(), contains('bindAppLog'));
    });

    test('rotation keeps one old file and checks once every 128 lines',
        () async {
      final dir = await _tempDir();
      const limit = 2 * 1024 * 1024;
      final full = 'x' * limit;
      _live(dir).writeAsStringSync(full);
      _old(dir).writeAsStringSync('older');
      final log = _logIn(dir);

      await log.write('first');
      expect(_old(dir).lengthSync(), limit);
      expect(_live(dir).readAsStringSync(), 'first\n');

      _live(dir).writeAsStringSync(full);
      for (var i = 1; i < 128; i++) {
        await log.write('$i');
      }
      expect(_live(dir).lengthSync(), greaterThan(limit));
      await log.write('rotates');
      expect(_live(dir).readAsStringSync(), 'rotates\n');
      expect(_old(dir).lengthSync(), greaterThan(limit));

      final under = await _tempDir();
      _live(under).writeAsStringSync('x' * (limit - 1));
      await _logIn(under).write('');
      expect(_live(under).lengthSync(), limit, reason: 'one byte under stays');
      expect(_old(under).existsSync(), isFalse);
    });

    test('clear empties both files without waiting for queued lines', () async {
      final dir = await _tempDir();
      _old(dir).writeAsStringSync('older');
      final log = _logIn(dir);
      await log.path();
      var drained = false;
      final queued = Future.wait([
        for (var i = 0; i < 900; i++) log.write('$i'),
      ]).then((_) => drained = true);
      await log.clear();
      expect(drained, isFalse);
      expect(_old(dir).existsSync(), isFalse);
      await queued;
      expect(_live(dir).readAsLinesSync().last, '899');
    });

    test('a stalled disk drops lines past 1,000, then recovers', () async {
      final dir = await _tempDir();
      final directory = Completer<String>();
      final log = LogFile(() => directory.future);
      final writes = [for (var i = 0; i < 1003; i++) log.write('$i')];
      directory.complete(dir.path);
      await Future.wait(writes);
      expect(_live(dir).readAsLinesSync(), [
        for (var i = 0; i < 1000; i++) '$i',
      ]);
      await log.write('after');
      expect(_live(dir).readAsLinesSync().last, 'after');
    });

    test('failed storage never reaches the caller', () async {
      var lookups = 0;
      final none = LogFile(() {
        lookups++;
        throw const FileSystemException('no storage');
      });
      await none.write('lost');
      await none.clear();
      expect(await none.path(), isNull);
      expect(lookups, 1, reason: 'a failed lookup is not repeated');

      final dir = await _tempDir();
      final gone = Directory('${dir.path}/gone');
      final log = _logIn(gone);
      await log.write('lost');
      await log.clear();
      gone.createSync();
      await log.write('kept');
      expect(_live(gone).readAsStringSync(), 'kept\n');
    });
  });
}
