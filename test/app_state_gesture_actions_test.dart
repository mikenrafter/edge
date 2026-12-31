// The in-app double-tap actions AppState owns: log a glass of water and mark a
// moment. The tap travels the real engine path. The dispatcher clock is faked
// so back-to-back taps get past the debounce without sleeping.

import 'dart:async';
import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/state/app_state.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/ble/ble_engine.dart';
import 'package:openstrap_edge/data/day_label.dart';
import 'package:openstrap_edge/data/journal_fields.dart';
import 'package:openstrap_edge/gestures/device_action.dart';

import 'support/app_state_gesture_harness.dart';

const _db = 'app_state_gesture_actions.db';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late ActionChannel channel;
  late HapticSpy haptics;
  setUpAll(() => gestureDbSetUp(_db));
  tearDownAll(() => gestureDbTearDown(_db));
  setUp(() {
    BleEngine.resetBandClaimForTest();
    channel = ActionChannel();
    haptics = HapticSpy();
  });
  tearDown(() {
    channel.dispose();
    haptics.dispose();
    BleEngine.resetBandClaimForTest();
  });

  Future<(GestureRig, FakeJournalRepo)> newRig(DeviceAction a) async {
    final rig = GestureRig();
    addTearDown(rig.dispose);
    final repo = FakeJournalRepo();
    rig.app.repo = repo;
    await rig.map(a);
    return (rig, repo);
  }

  /// One tap, past the debounce of the one before it.
  Future<void> tap(GestureRig rig) async {
    rig.advance(const Duration(seconds: 3));
    rig.doubleTap();
  }

  /// Let a finished action release its latch (it clears in a `finally` right
  /// after the haptic), so a following tap is judged on the latch alone.
  Future<void> latchSettles() => settleMs(30);

  final water = kJournalFieldsByKey['water_ml']!;
  double? waterOf(FakeJournalRepo r) =>
      r.metrics[todayLabel()]?['water_ml']?.value;

  group('log water', () {
    test('a tap adds one step of the journal field spec to today, keeps the '
        'day\'s other fields, and plays a haptic', () async {
      final (rig, repo) = await newRig(DeviceAction.logWater);
      repo.metrics[todayLabel()] = {
        'caffeine_mg': JournalMetricValue(95),
        'water_ml': JournalMetricValue(500),
      };
      final before = rig.app.insightsRevision.value;
      await tap(rig);
      await until(() => repo.metricPosts.isNotEmpty, what: 'water write');
      await until(() => haptics.calls.isNotEmpty, what: 'haptic');
      expect(repo.metricPosts.single.date, todayLabel());
      expect(rig.app.insightsRevision.value, greaterThan(before),
          reason: 'open screens re-read the day');
      expect(repo.metricPosts.single.fields['water_ml']!.value,
          500 + water.step);
      expect(repo.metricPosts.single.fields['caffeine_mg']!.value, 95,
          reason: 'postJournalMetrics replaces the whole day');
      expect(haptics.calls, ['HapticFeedbackType.mediumImpact']);
      expect(channel.performed, isEmpty);
    });

    test('an empty day starts from zero; repeated taps accumulate', () async {
      final (rig, repo) = await newRig(DeviceAction.logWater);
      for (var i = 1; i <= 3; i++) {
        await tap(rig);
        await until(() => repo.metricPosts.length == i, what: 'write $i');
        await latchSettles();
      }
      expect(waterOf(repo), 3 * water.step);
    });

    test('the total is clamped at the spec maximum', () async {
      final (rig, repo) = await newRig(DeviceAction.logWater);
      repo.metrics[todayLabel()] = {'water_ml': JournalMetricValue(water.max - 100)};
      await tap(rig);
      await until(() => repo.metricPosts.isNotEmpty);
      expect(waterOf(repo), water.max);
    });

    test('without a repository the tap does nothing', () async {
      final rig = GestureRig();
      addTearDown(rig.dispose);
      await rig.map(DeviceAction.logWater);
      rig.app.repo = null;
      await tap(rig);
      await settleMs(100);
      expect(haptics.calls, isEmpty);
    });

    test('a failing read clears the write latch: the next tap still logs, '
        'with no haptic for the failed one', () async {
      final (rig, repo) = await newRig(DeviceAction.logWater);
      repo.getMetricsThrows = StateError('read blew up');
      await tap(rig);
      await until(() => rig.app.logLines
          .any((l) => l.startsWith('[gesture] log water failed')));
      expect(repo.metricPosts, isEmpty);
      expect(haptics.calls, isEmpty);
      await latchSettles();
      repo.getMetricsThrows = null;
      await tap(rig);
      await until(() => repo.metricPosts.length == 1, what: 'recovered write');
      expect(waterOf(repo), water.step);
    });

    test('a failing write clears the write latch the same way', () async {
      final (rig, repo) = await newRig(DeviceAction.logWater);
      repo.postMetricsThrows = StateError('write blew up');
      await tap(rig);
      await until(() => rig.app.logLines
          .any((l) => l.startsWith('[gesture] log water failed')));
      expect(haptics.calls, isEmpty);
      await latchSettles();
      repo.postMetricsThrows = null;
      await tap(rig);
      await until(() => repo.metricPosts.length == 1);
      expect(waterOf(repo), water.step,
          reason: 'the failed write stored nothing, so no glass is counted');
    });

    test('a tap that lands while the previous write is still in flight is '
        'dropped by the latch, so no glass is lost or double-counted',
        () async {
      final (rig, repo) = await newRig(DeviceAction.logWater);
      repo.metricsReadGate = Completer<void>();
      await tap(rig);
      await until(() => repo.calls.contains('getJournalMetrics'));
      await tap(rig); // past the debounce, first write still blocked
      await tap(rig);
      await settleMs(100);
      expect(repo.calls.where((c) => c == 'getJournalMetrics'), hasLength(1));
      repo.metricsReadGate!.complete();
      await until(() => repo.metricPosts.length == 1);
      await settleMs(100);
      expect(repo.metricPosts, hasLength(1));
      expect(waterOf(repo), water.step);
      repo.metricsReadGate = null;
      await tap(rig); // the latch is back down
      await until(() => repo.metricPosts.length == 2);
      expect(waterOf(repo), 2 * water.step);
    });
  });

  group('mark moment', () {
    setUp(() async {
      final db = await LocalDb.instance;
      await db.delete('moment');
      await db.delete('journal');
    });

    test('a double-tap records a moment and adds no journal tag', () async {
      final (rig, repo) = await newRig(DeviceAction.markMoment);
      final db = await LocalDb.instance;
      await tap(rig);
      await until(() => haptics.calls.isNotEmpty);
      expect(repo.journalPosts, isEmpty);
      expect(repo.calls, isEmpty);
      expect(await db.query('journal'), isEmpty);
      final row = (await db.query('moment')).single;
      expect(row['at_ms'], rig.nowSec * 1000 + 137 * 1000 ~/ 32768);
      expect(row['day_id'], dayLabelOf(rig.now));
      expect(row['offset_min'], rig.now.timeZoneOffset.inMinutes);
      expect(row['source'], 'tap');
      expect(row['source_key'], matches(r'^v1\.[a-f0-9-]{36}$'));
      expect(haptics.calls, ['HapticFeedbackType.mediumImpact']);
    });

    test('two taps two seconds apart survive and a later replay is silent', () async {
      final (rig, repo) = await newRig(DeviceAction.markMoment);
      final db = await LocalDb.instance;
      await LocalDb.putJournal(dayLabelOf(rig.now), ' ["moment 12:00","moment 12:00"] ', 'old');
      final before = await db.query('journal');
      rig.doubleTap();
      final first = rig.nowSec;
      await until(() => haptics.calls.length == 1);
      rig.advance(const Duration(seconds: 2));
      rig.doubleTap();
      await until(() => haptics.calls.length == 2);
      final written = await db.query('moment', orderBy: 'at_ms');
      expect(written.map((r) => r['at_ms']), [first * 1000 + 4, (first + 2) * 1000 + 5]);
      rig.advance(const Duration(seconds: 2));
      rig.repeatTap(first + 2, sequence: 8);
      await latchSettles();
      expect(await db.query('moment', orderBy: 'at_ms'), written);
      expect(await db.query('journal'), before);
      expect(repo.calls, isEmpty);
      expect(haptics.calls, hasLength(2));
    });

    test('invalid time cannot make a moment and a failed journal read is irrelevant', () async {
      final (rig, repo) = await newRig(DeviceAction.markMoment);
      repo.getJournalThrows = StateError('no journal');
      rig.doubleTap(atSec: 0);
      rig.advance(const Duration(seconds: 2));
      rig.doubleTapAged(const Duration(seconds: 7));
      await tap(rig);
      await until(() => haptics.calls.isNotEmpty);
      final db = await LocalDb.instance;
      expect((await db.query('moment')).single['at_ms'], rig.nowSec * 1000 + 211 * 1000 ~/ 32768);
      expect(repo.calls, isEmpty);
    });

    test('a tap 400 ms ahead uses receipt time and the same retry key', () async {
      final (rig, repo) = await newRig(DeviceAction.markMoment);
      final db = await LocalDb.instance;
      final received = DateTime(2026, 10, 5, 23, 59, 59, 604);
      rig.now = received;
      // The first frame adds 4 ms to the next whole second.
      final strap = rig.nowSec + 1;
      rig.doubleTap(atSec: strap);
      await until(() => haptics.calls.isNotEmpty ||
          rig.app.logLines.any((line) => line.startsWith('[gesture] mark moment failed')));
      final saved = await db.query('moment');
      expect(saved, hasLength(1));
      expect(saved.single['at_ms'], received.millisecondsSinceEpoch);
      expect(saved.single['day_id'], dayLabelOf(received));
      expect(saved.single['offset_min'], received.timeZoneOffset.inMinutes);
      rig.advance(const Duration(seconds: 2));
      rig.repeatTap(strap, sequence: 8);
      await latchSettles();
      expect(await db.query('moment'), saved);
      expect(haptics.calls, hasLength(1));

      // Even with equal whole seconds the fractional ticks can be ahead.
      rig.now = DateTime(2026, 10, 6, 0, 0, 4);
      rig.doubleTap(atSec: rig.nowSec + 3600);
      rig.doubleTap();
      await until(() => haptics.calls.length == 2);
      final all = await db.query('moment', orderBy: 'at_ms');
      expect(all, hasLength(2));
      expect(all.last['at_ms'], rig.now.millisecondsSinceEpoch);
      expect(all.last['day_id'], dayLabelOf(rig.now));
      expect(repo.calls, isEmpty);
      expect(await db.query('journal'), isEmpty);
    });

    test('a failed commit is silent, the identical tap can retry', () async {
      final (rig, _) = await newRig(DeviceAction.markMoment);
      final db = await LocalDb.instance;
      await db.execute("""CREATE TRIGGER reject_mark BEFORE INSERT ON moment
          BEGIN SELECT RAISE(ABORT, 'rejected'); END""");
      await tap(rig);
      final at = rig.nowSec;
      await until(() => rig.app.logLines.any((l) => l.startsWith('[gesture] mark moment failed')));
      expect(haptics.calls, isEmpty);
      expect(await db.query('moment'), isEmpty);
      await db.execute('DROP TRIGGER reject_mark');
      rig.advance(const Duration(seconds: 2));
      rig.repeatTap(at);
      await until(() => haptics.calls.isNotEmpty);
      expect((await db.query('moment')).single['at_ms'], at * 1000 + 4);
    });

    test('an unavailable owner never confirms a save', () async {
      final rig = GestureRig(state: AppState.forTesting());
      addTearDown(rig.dispose);
      await rig.map(DeviceAction.markMoment);
      await tap(rig);
      await until(() => rig.app.logLines.any((l) => l.contains('store unavailable')));
      expect(haptics.calls, isEmpty);
    });
  });
}
