// The claim and zone owners over the real store, reopened from disk where a
// restart matters. Expected times are written out from the injected clock.
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/app_owners.dart';
import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/data/transaction_hooks.dart';
import 'package:openstrap_edge/notify/fired_keys.dart';
import 'package:openstrap_edge/store/claims.dart';
import 'package:openstrap_edge/store/core/small_stores.dart';
import 'package:openstrap_edge/store/core/store_state.dart';
import 'package:openstrap_edge/store/store_gate.dart';
import 'package:openstrap_edge/store/zone_log.dart';
import 'package:openstrap_edge/sync/reset_gate.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'backup/backup_support.dart';

Matcher failed<T>() =>
    isA<StepFailed>().having((step) => step.error, 'error', isA<T>());

const day = 86400000;

void main() {
  late BackupEnv env;
  final gate = StoreGate();
  var now = 0;
  final claims = ClaimStore(gate, nowMs: () => now);
  final zones = ZoneSpanLog(gate);

  setUpAll(() async => env = await BackupEnv.create('small_stores.sqlite'));
  tearDownAll(() async => env.dispose());
  setUp(() async {
    await env.wipe();
    now = 1790000000000;
  });

  Future<List<Map<String, Object?>>> rows(String table, String order) async =>
      (await LocalDb.instance).query(table, orderBy: order);
  Future<List<Object?>> held() async =>
      [for (final row in await rows('feature_claim', 'feature,key')) row['key']];
  Future<List<List<Object?>>> spans() async =>
      [for (final row in await rows('zone_span', 'start_ms')) [...row.values]];

  // why: two callers must not both do a once-only thing, and a write that did
  //      not happen must not read as "already done" (data spec, D8 test 1).
  // catches: check-then-insert outside one transaction; INSERT OR IGNORE
  //      reported as a duplicate; a claim that outlives its rolled-back action.
  test('one_claim_wins_under_contention', () async {
    final raced = await Future.wait([
      for (var i = 0; i < 4; i++)
        claims.take('journal', 'tap-1', keep: const Duration(hours: 1)),
      claims.take('sounds', 'tap-1', keep: const Duration(hours: 1)),
    ]);
    expect(raced.take(4).whereType<Done>(), hasLength(1));
    expect(raced.take(4).whereType<AlreadyDone>(), hasLength(3));
    expect(raced.last, isA<Done>());
    expect(await rows('feature_claim', 'feature,key'), [
      for (final feature in ['journal', 'sounds'])
        {
          'feature': feature, 'key': 'tap-1',
          'at_ms': 1790000000000, 'forget_after_ms': 1790003600000,
        },
    ]);

    final db = await LocalDb.instance;
    for (final action in ["ABORT, 'full'", 'IGNORE']) {
      await db.execute('CREATE TRIGGER reject BEFORE INSERT ON feature_claim '
          'BEGIN SELECT RAISE($action); END');
      expect(await claims.take('journal', 'tap-2', keep: const Duration(hours: 1)),
          isA<StepFailed>(), reason: action);
      await db.execute('DROP TRIGGER reject');
    }
    await expectLater(
      gate.write((txn) async {
        expect(await claims.takeIn(txn, 'journal', 'tap-2',
            keep: const Duration(hours: 1)), isTrue);
        // A stand-alone call may not open a second transaction in here.
        expect(await claims.take('journal', 'tap-3',
            keep: const Duration(hours: 1)), failed<StateError>());
        throw const FormatException('the action failed');
      }, generation: LocalDb.storeGeneration),
      throwsFormatException,
    );
    expect(await held(), ['tap-1', 'tap-1']);
    expect(await claims.take('journal', 'tap-2', keep: const Duration(hours: 1)),
        isA<Done>());
  });

  // why: every claim ends at its own instant, whatever the local date, and
  //      none piles up (data spec, D8 test 2; owner, S10-D8-CLAIM-EXPIRY).
  // catches: > for >=; a duplicate that extends the lease; expired rows that
  //      stay until the same key returns; a silently shortened keep.
  test('expiry_releases_at_the_exact_instant', () async {
    const keep = Duration(milliseconds: 1500);
    expect(await claims.take('journal', 'a', keep: keep), isA<Done>());
    now += 1499;
    expect(await claims.take('journal', 'a', keep: keep), isA<AlreadyDone>());
    await LocalDb.close();
    now += 1; // Exactly 1,500 ms after the first take, not after the repeat.
    expect(await claims.take('journal', 'a', keep: keep), isA<Done>());

    expect(await claims.giveBack('journal', 'a'), isA<Done>());
    expect(await claims.giveBack('journal', 'a'), isA<AlreadyDone>());
    expect(await claims.take('journal', 'a', keep: keep), isA<Done>());
    now += 1500;
    expect(await claims.giveBack('journal', 'a'), isA<AlreadyDone>());

    expect(longestClaim.inDays, FiredKeyStore.retentionDays);
    expect(await claims.take('journal', 'long', keep: longestClaim), isA<Done>());
    for (final refused in [
      longestClaim + const Duration(microseconds: 1),
      const Duration(microseconds: 999),
      Duration.zero,
      const Duration(days: -1),
    ]) {
      expect(await claims.take('journal', 'bad', keep: refused),
          failed<ArgumentError>(), reason: '$refused');
    }
    for (final name in ['', ' ', 'a\u0000b']) {
      expect(await claims.take(name, 'k', keep: keep), failed<ArgumentError>());
      expect(await claims.take('journal', name, keep: keep), failed<ArgumentError>());
      expect(await claims.giveBack('journal', name), failed<ArgumentError>());
    }

    // 901 idle keys need three pages. Nobody takes any of them again.
    final batch = (await LocalDb.instance).batch();
    for (var i = 0; i < 901; i++) {
      batch.insert('feature_claim', {
        'feature': 'idle', 'key': '$i', 'at_ms': 1, 'forget_after_ms': now,
      });
    }
    await batch.commit(noResult: true);
    await LocalDb.close();
    expect(await claims.sweep(), isA<Done>());
    expect(await held(), ['long']);
    expect(await claims.sweep(), isA<AlreadyDone>());
    // Ordinary use sweeps other keys too.
    now += 14 * day;
    expect(await claims.take('sounds', 'b', keep: keep), isA<Done>());
    expect(await held(), ['b']);
  });

  // why: a night is dated by the zone recorded at the time, so the log must
  //      hold each change once and never rewrite one (data spec, D8 test 3).
  // catches: comparing only the id or only the offset; REPLACE on the start
  //      time; accepting a sample older than the last change.
  test('zone_log_records_only_transitions', () async {
    const t = 1790000000000;
    expect(await zones.saw('Europe/Berlin', 120, t), isA<Done>());
    expect(await zones.saw('Europe/Berlin', 120, t), isA<AlreadyDone>());
    expect(await zones.saw('Europe/Berlin', 120, t + day), isA<AlreadyDone>());
    expect(await zones.saw('Europe/Berlin', 60, t + 2 * day), isA<Done>());
    expect(await zones.saw('Africa/Lagos', 60, t + 3 * day), isA<Done>());
    await LocalDb.close();
    expect(await zones.saw('Europe/Berlin', 60, t + 4 * day), isA<Done>());
    final history = [
      [t, 'Europe/Berlin', 120],
      [t + 2 * day, 'Europe/Berlin', 60],
      [t + 3 * day, 'Africa/Lagos', 60],
      [t + 4 * day, 'Europe/Berlin', 60],
    ];
    expect(await spans(), history);

    // A taken start, and a clock set back.
    expect(await zones.saw('Asia/Tokyo', 540, t + 4 * day), failed<StateError>());
    expect(await zones.saw('Asia/Tokyo', 540, t + day), failed<StateError>());
    for (final (zone, offset, at) in [
      ('', 60, t + 5 * day),
      ('Asia/Tokyo\u0000', 540, t + 5 * day),
      ('Asia/Tokyo', 19 * 60, t + 5 * day),
      ('Asia/Tokyo', 540, 0),
    ]) {
      expect(await zones.saw(zone, offset, at), failed<ArgumentError>());
    }
    expect(
      await zones.observe(() async => throw PlatformException(code: 'zone')),
      failed<PlatformException>(),
    );
    expect(await spans(), history);
    expect(await zones.saw('Asia/Tokyo', 540, t + 5 * day), isA<Done>());
  });

  // why: the zone is caught while the app runs and at the next open, with
  //      one listener that ends with its owner (owner, S10-D8-ZONE-DELIVERY).
  // catches: capture only with an alarm; a mixed id and offset; a retry that
  //      never comes; a second listener; a write after teardown.
  testWidgets('zone_sources_start_resume_change_and_dispose', (tester) async {
    final messenger = tester.binding.defaultBinaryMessenger;
    const plugin = MethodChannel('flutter_timezone');
    const changes = EventChannel('openstrap/zone_changes');
    final answers = <Future<String> Function()>[];
    var phone = 'Europe/Berlin', reads = 0, listens = 0, cancels = 0;
    MockStreamHandlerEventSink? sink;
    addTearDown(() {
      messenger.setMockMethodCallHandler(plugin, null);
      messenger.setMockStreamHandler(changes, null);
    });
    Future<void> settle() async {
      for (var i = 0; i < 20; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
    }
    Future<void> spansReach(int count) async {
      for (var i = 0; i < 1000 && (await spans()).length < count; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
    }
    void resume() {
      for (final state in [AppLifecycleState.inactive, AppLifecycleState.resumed]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
    }

    await tester.runAsync(() async {
      // Set here, so that events arrive in real time and not in the test's.
      messenger.setMockMethodCallHandler(plugin, (call) {
        reads++;
        return answers.isEmpty ? Future.value(phone) : answers.removeAt(0)();
      });
      messenger.setMockStreamHandler(changes, MockStreamHandler.inline(
        onListen: (_, events) { listens++; sink = events; },
        onCancel: (_) => cancels++,
      ));
      final owners = buildOwners();
      await settle();
      expect((reads, listens), (0, 0), reason: 'construction starts no work');

      final before = DateTime.now().millisecondsSinceEpoch;
      void start() => owners.startForeground(claims: claims, zones: zones);
      now = 1790000000000;
      await claims.take('journal', 'old', keep: const Duration(seconds: 1));
      now += 1000;
      start();
      start();
      await spansReach(1);
      await settle();
      expect(await held(), isEmpty, reason: 'the start sweeps expired claims');
      final first = (await spans()).single;
      expect(first[1], 'Europe/Berlin');
      expect(first[0], inInclusiveRange(before, DateTime.now().millisecondsSinceEpoch));
      expect(first[2], DateTime.fromMillisecondsSinceEpoch(first[0] as int)
          .timeZoneOffset.inMinutes);
      expect(listens, 1);

      // The phone's own event carries all three facts. A resume that sees the
      // same zone adds no second row.
      phone = 'Asia/Tokyo';
      final at = DateTime.now().millisecondsSinceEpoch + 1;
      final offset = DateTime.now().timeZoneOffset.inMinutes;
      sink!.success({'zone': phone, 'offsetMin': offset, 'atMs': at});
      await spansReach(2);
      resume();
      await settle();
      expect((await spans()).skip(1), [[at, 'Asia/Tokyo', offset]]);
      // Both at once, in either order.
      phone = 'Australia/Perth';
      sink!.success({'zone': phone, 'offsetMin': offset,
          'atMs': DateTime.now().millisecondsSinceEpoch});
      resume();
      await spansReach(3);
      await settle();
      expect([for (final span in (await spans()).skip(2)) span[1]], [phone]);

      // The id changed between the two reads: which offset is it? Not known.
      answers.addAll([
        () async => 'Asia/Dubai', () async => 'Asia/Seoul',
      ]);
      phone = 'Asia/Seoul';
      resume();
      await settle();
      expect(await spans(), hasLength(3));
      sink!.success({'zone': 'Asia/Seoul'});
      answers.add(() async => throw PlatformException(code: 'zone'));
      resume();
      await settle();
      expect(await spans(), hasLength(3));
      resume();
      await spansReach(4);
      expect((await spans()).last[1], 'Asia/Seoul');

      final late = Completer<String>();
      answers.add(() => late.future);
      resume();
      await owners.close();
      late.complete('Asia/Dubai');
      final readsAtClose = reads;
      phone = 'Asia/Dubai';
      resume();
      await settle();
      expect((listens, cancels), (1, 1));
      expect(reads - readsAtClose, lessThanOrEqualTo(1));
      expect(await spans(), hasLength(4));
      expect(start, throwsStateError);
    });
    // The suite's own hooks stay registered for the next test.
    expect(MainTransactionHooks.registered, isFalse);
    buildOwners();
  });

  // why: something learned before a reset must not appear in the new store
  //      (S09i: generation moves with the first committed page).
  // catches: reading the generation after the sample; a refusal shown as done.
  test('small_stores_refuse_stale_generations', () async {
    await LocalDb.instance;
    final sample = Completer<ZoneSample>();
    final entered = Completer<void>();
    final held = zones.observe(() {
      entered.complete();
      return sample.future;
    });
    await entered.future;
    await LocalDb.wipeAll();
    sample.complete((zoneId: 'Europe/Berlin', offsetMin: 120, atMs: now));
    expect(await held, failed<StateError>());
    expect(await spans(), isEmpty);
    expect(await zones.saw('Europe/Berlin', 120, now), isA<Done>());

    ResetGate.enter();
    try {
      expect(await claims.take('journal', 'a', keep: longestClaim),
          failed<StateError>());
      expect(await claims.sweep(), failed<StateError>());
    } finally {
      ResetGate.leave();
    }
    expect(await claims.take('journal', 'a', keep: longestClaim), isA<Done>());

    // A file from another build is refused as itself, not as a duplicate.
    final db = await LocalDb.instance;
    await db.setVersion(LocalDb.schemaVersion + 1);
    await LocalDb.close();
    expect(await claims.take('journal', 'b', keep: longestClaim),
        failed<StoreRefused>());
    expect(await zones.saw('Asia/Tokyo', 540, now + 1), failed<StoreRefused>());
  });
}
