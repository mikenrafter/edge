import 'dart:async';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/app_owners.dart';
import 'package:openstrap_edge/band/core/band_board.dart';
import 'package:openstrap_edge/data/transaction_hooks.dart';
import 'package:openstrap_edge/sync/band_ownership.dart';
import 'package:openstrap_edge/sync/background_sync.dart';
import 'package:openstrap_edge/sync/headless_gate.dart';

void main() {
  // why: only the app's own start watches the zone, and never before the first
  //      frame can ship. A wake borrows owners without starting that work.
  test('D8 main starts the foreground owners once, after runApp', () {
    String code(String path) => File(path).readAsStringSync();
    final main = code('lib/main.dart');
    expect('.startForeground()'.allMatches(main), hasLength(1));
    expect(main.indexOf('.startForeground()'), greaterThan(main.indexOf('runApp(')));
    expect(code('lib/sync/background_sync.dart'), isNot(contains('startForeground')));
  });
  test('R9 repeated skipped wakes retain the app startup lifetime', () async {
    final app = buildOwners();
    bandBoard.mainAlarmOn = true;
    BandOwnership.markForegroundIntent(true);
    try {
      expect(await runHeadlessSync(), isTrue);
      expect(await runHeadlessSync(), isTrue);
      await app.close();
      expect(MainTransactionHooks.registered, isFalse);
      expect(bandBoard.mainAlarmOn, isNull);
    } finally {
      BandOwnership.resetForTest();
    }
  });
  test(
    'R9 independent startup remains alive until underlying failure completes',
    () async {
      final previous = buildOwners();
      await previous.close();
      final finish = Completer<void>();
      final work = withStartupOwners(() async {
        expect(MainTransactionHooks.registered, isTrue);
        await finish.future;
        throw StateError('derive failed');
      });
      expect(MainTransactionHooks.registered, isTrue);
      finish.complete();
      await expectLater(work, throwsStateError);
      expect(MainTransactionHooks.registered, isFalse);
    },
  );
  test('R15 timed-out orphan cannot clear a replacement gate borrower', () async {
    final previous = buildOwners(); await previous.close();
    HeadlessSyncGate.resetForTest();
    final oldFinish = Completer<void>();
    final oldBodyDone = Completer<void>();
    final nextEntered = Completer<void>();
    final nextFinish = Completer<void>();
    final first = HeadlessSyncGate.tryRun<void>('old', () => withStartupOwners(() async {
      try { await oldFinish.future; } finally { oldBodyDone.complete(); }
    }), ceiling: const Duration(milliseconds: 1));
    await first;
    final second = HeadlessSyncGate.tryRun<void>('next', () => withStartupOwners(() async {
      nextEntered.complete();
      await nextFinish.future;
      MainTransactionHooks.require(MainTransactionHooks.syncCommitted, 'syncCommitted');
    }));
    await nextEntered.future;
    oldFinish.complete();
    await oldBodyDone.future;
    await Future<void>.delayed(Duration.zero);
    try {
      expect(HeadlessSyncGate.busy, isTrue);
      expect(MainTransactionHooks.registered, isTrue);
    } finally {
      nextFinish.complete();
      await second;
    }
    expect(MainTransactionHooks.registered, isFalse);
    HeadlessSyncGate.resetForTest();
  });
}
