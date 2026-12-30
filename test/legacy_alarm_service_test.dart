// The band alarm's pure values and calendar rules, on a zone that changes its
// clocks, then arming a fake band from them. test/alarm_schedule_test.dart
// covers the everyday calendar cases.
import 'dart:typed_data';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/alarms/core/legacy_schedule.dart';
import 'package:openstrap_edge/ble/ble_engine.dart';
import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/sync/background_sync.dart';
import 'package:openstrap_edge/sync/legacy_alarm_sync.dart'
    show LegacyAlarmMirrorException;
import 'package:openstrap_protocol/openstrap_protocol.dart' as proto;
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'support/failing_preferences_store.dart';
import 'support/process_tz.dart';

AlarmItem _daily(int hour, int minute, {int mask = kAlarmEveryDayMask}) =>
    AlarmItem(id: '$hour:$minute', hour: hour, minute: minute, weekdaysMask: mask);

AlarmItem _once(String date, int hour, int minute, {bool enabled = true}) =>
    AlarmItem(
      id: 'once $date',
      hour: hour,
      minute: minute,
      onceDate: date,
      enabled: enabled,
    );

int _sec(DateTime at) => at.millisecondsSinceEpoch ~/ 1000;

/// A WHOOP 4 with no radio. It keeps every wake time it was sent, in its own
/// clock, and answers with [echo] of that time (null: no answer).
class _Strap {
  _Strap({this.echo, this.onSet}) {
    engine.debugInstallFakeLink(
      onWrite: (frame) async {
        final inner = proto
            .parseFrame(frame, profile: proto.BandProfile.gen4)!
            .inner;
        if (inner[2] == proto.Cmd.disableAlarm) disables++;
        if (inner[2] != proto.Cmd.setAlarmTime) return delivered;
        final at = ByteData.sublistView(inner).getUint32(4, Endian.little);
        sets.add(at);
        onSet?.call();
        final answer = echo?.call(at);
        if (answer != null) {
          final reply = proto.buildFrame([
            ...[0x24, 0x94, inner[2], inner[1], 1, 1],
            ...[for (var bit = 0; bit < 32; bit += 8) (answer >> bit) & 0xff],
            ...[0, 0],
          ], profile: proto.BandProfile.gen4);
          engine.debugProcessImmediateFrame(
            proto.parseFrame(reply, profile: proto.BandProfile.gen4)!,
          );
        }
        return delivered;
      },
      listening: true,
    );
  }

  final engine = BleEngine(onRecord: (_, _) async {}, onState: (_) {});
  final int? Function(int at)? echo;
  final void Function()? onSet;
  final sets = <int>[];
  var disables = 0;
  var delivered = true;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => setProcessTz('America/Denver'));
  tearDown(() => setProcessTz(null));

  group('legacy_calendar_keeps_dst_noon_and_masks', () {
    test('spring gap and autumn overlap', () {
      // 02:30 does not exist on 8 March 2026; the alarm rings at 03:30.
      final sunday = _daily(2, 30, mask: alarmMaskFromDays([DateTime.sunday]));
      final gap = sunday.nextOccurrence(DateTime(2026, 3, 8))!;
      expect(gap.toUtc(), DateTime.utc(2026, 3, 8, 9, 30));
      expect((gap.hour, gap.minute), (3, 30));
      expect(sunday.matchesInstant(gap), isTrue);
      expect(_once('2026-03-08', 2, 30).matchesInstant(gap), isTrue);
      expect(_once('2026-03-08', 2, 31).matchesInstant(gap), isFalse);
      expect(
        sunday.nextOccurrence(gap)!.toUtc(),
        DateTime.utc(2026, 3, 15, 8, 30),
        reason: 'back at 02:30, now on summer time',
      );

      // Seven in the morning stays seven on both sides of each change.
      final seven = _daily(7, 0);
      for (final (from, utc) in [
        (DateTime(2026, 3, 7, 7), DateTime.utc(2026, 3, 8, 13)),
        (DateTime(2026, 10, 31, 7), DateTime.utc(2026, 11, 1, 14)),
      ]) {
        expect(seven.nextOccurrence(from)!.toUtc(), utc);
      }

      // 01:30 happens twice on 1 November; both are this alarm, once each.
      final twice = _once('2026-11-01', 1, 30);
      final first = DateTime.utc(2026, 11, 1, 7, 30).toLocal();
      final second = DateTime.utc(2026, 11, 1, 8, 30).toLocal();
      expect(twice.matchesInstant(first), isTrue);
      expect(twice.matchesInstant(second), isTrue);
      final rings = twice.nextOccurrence(DateTime(2026, 11, 1))!;
      expect([first, second], contains(rings));
      expect(twice.nextOccurrence(rings), isNull);
    });

    test('masks and weekday columns', () {
      expect(alarmMaskFromDays([1, 7, 0, 8]), 0x41);
      expect(alarmDaysFromMask(0x41), [DateTime.monday, DateTime.sunday]);
      expect(alarmMaskFromDays([1, 2, 3, 4, 5]), kAlarmWeekdaysMask);
      expect(alarmDaysFromMask(kAlarmWeekendsMask), [6, 7]);
      expect(kAlarmWeekdaysMask | kAlarmWeekendsMask, kAlarmEveryDayMask);

      // The weekly rows count Monday as 0, `DateTime.weekday` as 1.
      final monday = DateTime(2026, 12, 28, 7);
      List<AlarmScheduleEntry> rows(int weekday) => [
        AlarmScheduleEntry(
          weekday: weekday,
          hour: 7,
          minute: 0,
          smartWindowMinutes: 30,
        ),
      ];
      ({DateTime windowEnd, int minutes})? window(
        int weekday, {
        List<int> once = const [],
      }) => armedSmartWakeWindow(
        epoch: _sec(monday),
        schedule: rows(weekday),
        once: once,
      );
      expect(window(0), (windowEnd: monday, minutes: 30));
      expect(window(1), isNull);
      expect(window(0, once: [_sec(monday)]), isNull);
      expect(
        armedSmartWakeWindowForAlarms(
          epoch: _sec(monday),
          alarms: [
            _daily(7, 0, mask: 1).copyWith(smartWindowMinutes: 15),
            _daily(7, 0, mask: 1).copyWith(smartWindowMinutes: 30),
            _daily(7, 0, mask: 2).copyWith(smartWindowMinutes: 45),
            _once('2026-12-28', 7, 0).copyWith(smartWindowMinutes: 45),
          ],
        ),
        (windowEnd: monday, minutes: 30),
      );
    });

    test('noon, smart window and skew bounds', () {
      final early = DateTime(2026, 12, 30, 6, 30);
      for (final (at, tonight) in [
        (early, false),
        (DateTime(2026, 12, 30, 11, 59), false),
        (DateTime(2026, 12, 30, 12), true),
        (DateTime(2026, 12, 31, 11, 59), true),
        (DateTime(2026, 12, 31, 12), false),
      ]) {
        expect(alarmArmsTonight(_sec(at), early), tonight, reason: '$at');
      }
      expect(alarmArmsTonight(null, early), isFalse);
      expect(alarmsExpectTonight([_daily(7, 0)], early), isTrue);
      expect(alarmsExpectTonight([_once('2026-12-30', 7, 0)], early), isFalse);

      final end = DateTime(2026, 12, 30, 7);
      bool inside(Duration before, {int minutes = 30}) => inSmartWakeWindow(
        windowEnd: end,
        minutes: minutes,
        now: end.subtract(before),
      );
      expect(inside(const Duration(minutes: 30)), isTrue);
      expect(inside(const Duration(minutes: 30, seconds: 1)), isFalse);
      expect(inside(const Duration(seconds: 1)), isTrue);
      expect(inside(Duration.zero), isFalse);
      expect(inside(const Duration(seconds: 1), minutes: 0), isFalse);

      int? kept(int late, {bool connected = true}) => armedEpochWithinSkewGrace(
        connected: connected,
        armedEpoch: _sec(end),
        now: end.add(Duration(seconds: late)),
      );
      expect([kept(-1), kept(0), kept(59), kept(60)], [
        null, _sec(end), _sec(end), null, //
      ]);
      expect(kept(0, connected: false), isNull);
      expect(alarmExpiryRetryDelay(3), const Duration(seconds: 15));
    });

    test('dates, ties and the one-alarm note', () {
      expect(parseLocalDateLabel('2026-02-28'), DateTime(2026, 2, 28));
      for (final bad in [null, '', '2026-02-29', '2026-13-01', '2026-2-1']) {
        expect(parseLocalDateLabel(bad), isNull, reason: '$bad');
      }
      final now = DateTime(2026, 12, 31, 7);
      expect(nextOnceDateForTime(7, 1, now), '2026-12-31');
      expect(nextOnceDateForTime(7, 0, now), '2027-01-01');

      final plain = _daily(8, 0);
      final named = plain.copyWith(id: 'named', label: 'Run');
      final smart = plain.copyWith(id: 'smart', smartWindowMinutes: 15);
      expect(nextAlarmHit([plain, named], now)!.alarmId, 'named');
      expect(nextAlarmHit([named, smart], now)!.alarmId, 'smart');
      expect(nextAlarmHit([smart, named], now)!.alarmId, 'smart');
      expect(nextAlarmHit([smart, _daily(7, 30)], now)!.alarmId, '7:30');
      expect(nextAlarmHit([plain.copyWith(enabled: false)], now), isNull);

      expect(hasMultipleAlarmsSameDay([plain, named], now), isFalse);
      expect(hasMultipleAlarmsSameDay([plain, _daily(9, 0)], now), isTrue);
      final last = _once('2027-01-06', 9, 0);
      expect(hasMultipleAlarmsSameDay([plain, last], now), isTrue);
      expect(
        hasMultipleAlarmsSameDay([plain, _once('2027-01-07', 9, 0)], now),
        isFalse,
        reason: 'a week out',
      );
    });
  });

  group('legacy_migration_keeps_spent_slots_and_labels', () {
    late DateTime now;
    setUp(() => now = DateTime(2026, 12, 30, 6));

    test('weekly rows group, and each future one-time alarm moves once', () {
      final soon = now.add(const Duration(minutes: 5));
      AlarmScheduleEntry row(int day, int hour, int minute, bool on, [int smart = 0]) =>
          AlarmScheduleEntry(
            weekday: day,
            hour: hour,
            minute: minute,
            enabled: on,
            smartWindowMinutes: smart,
          );
      final moved = migrateLegacyAlarms(
        [
          for (var day = 0; day < 5; day++) row(day, 6, 30, true, 30),
          row(5, defaultAlarmHour, defaultAlarmMinute, false),
          row(6, 9, 5, false),
          row(7, 5, 0, true),
          row(-1, 5, 0, true),
        ],
        [_sec(now) - 60, _sec(now), _sec(soon), _sec(soon)],
        now,
        updatedAtMs: 42,
      );
      expect(moved, [
        AlarmItem(
          id: 'migrated_once_${_sec(soon)}',
          hour: 6,
          minute: 5,
          onceDate: '2026-12-30',
          updatedAtMs: 42,
        ),
        const AlarmItem(
          id: 'migrated_rec_31_0630_s30',
          hour: 6,
          minute: 30,
          weekdaysMask: kAlarmWeekdaysMask,
          smartWindowMinutes: 30,
          updatedAtMs: 42,
        ),
        const AlarmItem(
          id: 'migrated_rec_64_0905_s0',
          hour: 9,
          minute: 5,
          weekdaysMask: 64,
          enabled: false,
          updatedAtMs: 42,
        ),
      ]);
      expect(
        migrateLegacyAlarms([row(5, 7, 0, true), row(6, 7, 0, false, 15)], [], now),
        hasLength(2),
        reason: 'only an untouched default row is skipped',
      );
    });

    test('spent alarms, labels and stored rows', () {
      expect(
        spentOneTimeAlarmIds([
          _once('2026-12-30', 6, 0),
          _once('2026-12-31', 6, 0),
          _once('2026-12-29', 6, 0, enabled: false),
          _once('not a date', 6, 0),
          _daily(5, 0),
        ], now),
        ['once 2026-12-30', 'once not a date'],
      );

      final armed = DateTime(2026, 12, 30, 7);
      final alarms = [
        _daily(7, 0).copyWith(label: 'Off', enabled: false),
        _daily(7, 0).copyWith(label: '  '),
        _daily(7, 1).copyWith(label: 'Later'),
        _daily(7, 0).copyWith(label: ' Run '),
      ];
      expect(labelForArmedAlarm(armed, alarms), 'Run');
      expect(labelForArmedAlarm(null, alarms), isNull);
      expect(labelForArmedAlarm(armed, alarms.take(3).toList()), isNull);

      final once = _once('2026-12-31', 6, 5).copyWith(
        label: 'Flight',
        smartWindowMinutes: 15,
        updatedAtMs: 7,
      );
      expect(AlarmItem.fromRow(once.toRow()), once);
      final repeating = once.copyWith(weekdaysMask: 3);
      expect(repeating.toRow()['once_date'], isNull);
      expect(
        AlarmItem.fromRow({...repeating.toRow(), 'once_date': '2026-12-31'}),
        repeating.copyWith(clearOnceDate: true),
      );
      expect(
        AlarmItem.fromRow(const {'hour': 30, 'smart_window_minutes': 500}),
        const AlarmItem(
          id: '',
          hour: 23,
          minute: defaultAlarmMinute,
          smartWindowMinutes: 120,
          enabled: false,
        ),
      );
      expect(
        AlarmScheduleEntry.fromRow(const {
          'weekday': 2,
          'hour': 6,
          'minute': 5,
          'enabled': 1,
          'smart_window_minutes': null,
        }),
        const AlarmScheduleEntry(weekday: 2, hour: 6, minute: 5),
      );
    });

    test('a Siri request for tomorrow', () {
      final today = DateTime(2026, 12, 30), tomorrow = DateTime(2026, 12, 31);
      DateTime day(List<AlarmItem> alarms, int hour, [int minute = 0]) =>
          siriTomorrowDateForAlarms(
            alarms,
            DateTime(2026, 12, 30, hour, minute),
          );
      expect(day([], 6, 59), today);
      expect(day([], 7), tomorrow);
      expect(day([_daily(11, 0)], 10, 59), today);
      expect(day([_daily(11, 0)], 11), tomorrow);
      expect(day([_daily(6, 0), _daily(22, 0)], 9), tomorrow);
      expect(day([_daily(22, 0)], 13), tomorrow);

      final asked = DateTime(2026, 12, 30, 6, 30);
      final seven = _daily(7, 0), eight = _daily(8, 0);
      final offSeven = seven.copyWith(enabled: false);
      final offEight = eight.copyWith(enabled: false);
      expect(
        siriAlarmPlanForRequest([seven, offEight], requestedAt: asked),
        (alreadyEnabled: true, toEnable: null),
      );
      expect(
        siriAlarmPlanForRequest([offEight, offSeven], requestedAt: asked),
        (alreadyEnabled: false, toEnable: seven.copyWith(weekdaysMask: 4)),
        reason: 'the earlier one, for Wednesday only',
      );
      expect(
        siriAlarmPlanForRequest(
          [offEight, offSeven],
          requestedAt: asked,
          now: DateTime(2026, 12, 30, 7),
        ),
        (alreadyEnabled: false, toEnable: eight.copyWith(weekdaysMask: 4)),
        reason: 'seven has passed by the time this runs',
      );
      expect(
        siriAlarmPlanForRequest([], requestedAt: asked),
        (
          alreadyEnabled: false,
          toEnable: const AlarmItem(id: '', hour: 7, minute: 0, weekdaysMask: 4),
        ),
      );
      expect(
        siriAlarmPlanForRequest(
          [],
          requestedAt: asked,
          now: DateTime(2026, 12, 30, 7),
        ),
        (alreadyEnabled: false, toEnable: null),
      );
      expect(
        siriAlarmPlanForRequest([offSeven], fallbackWeekdayZeroBased: 6),
        (alreadyEnabled: false, toEnable: seven.copyWith(weekdaysMask: 64)),
      );
    });
  });

  group('echo_confirms_the_exact_epoch_once', () {
    for (final (what, echo, event, confirmed, polls) in [
      ('the reply names the wake time', 0, null, true, 0),
      ('the reply names another wake time', 60, null, false, 30),
      ('the event arrives before the reply', null, 0, true, 1),
      ('an event from an earlier arm', null, -1, false, 30),
      ('no reply and no event', null, null, false, 30),
    ]) {
      test(what, () {
        final now = DateTime(2026, 3, 7, 22);
        final ring = _sec(DateTime(2026, 3, 8, 7));
        SharedPreferences.setMockInitialValues({'alarm_fired_for_epoch': 1});
        fakeAsync((time) {
          var asked = 0;
          int? eventAt;
          final strap = _Strap(
            echo: echo == null ? null : (at) => at + echo,
            onSet: () => eventAt = event == null
                ? null
                : DateTime.now().millisecondsSinceEpoch,
          );
          late SharedPreferences prefs;
          SharedPreferences.getInstance().then((value) => prefs = value);
          time.flushMicrotasks();
          void arm() {
            headlessArmAndConfirm(
              () => armNextAlarm(
                engine: strap.engine,
                alarms: [_daily(7, 0)],
                currentArmedEpoch: persistedAlarmEpoch(prefs, 'A'),
                now: now,
              ),
              (since) async {
                asked++;
                final at = eventAt;
                // An event from before this arm started is an earlier arm's.
                return at != null && (event! < 0 ? since - 1 : at) >= since;
              },
              remoteId: 'A',
            );
            time.elapse(const Duration(seconds: 40));
          }

          arm();
          expect(strap.sets, [ring]);
          expect(asked, polls);
          expect(persistedAlarmEpoch(prefs, 'A'), ring);
          expect(persistedAlarmEpoch(prefs, 'B'), isNull);
          expect(prefs.getBool('alarm_epoch_confirmed'), confirmed);
          expect(prefs.getInt('alarm_fired_for_epoch'), isNull);

          arm();
          expect(strap.sets, [ring], reason: 'already armed: nothing to send');
          expect(asked, polls);
          expect(prefs.getBool('alarm_epoch_confirmed'), confirmed);
        });
      });
    }
  });

  group('alarm_uses_strap_frame_once', () {
    // Seconds the strap's clock is behind the phone's; null: never read.
    for (final behind in [null, 90, -90]) {
      test('strap clock behind by $behind', () async {
        final strap = _Strap(echo: (at) => at);
        if (behind != null) {
          strap.engine.debugAbsorbDecoded(
            proto.Decoded('cmd_response', {
              'clock_epoch': _sec(DateTime.now()) - behind,
            }),
          );
        }
        final drift = strap.engine.clockRef?.driftSec;
        expect(drift, behind == null ? isNull : closeTo(behind, 1));
        int wire(DateTime at) => _sec(at) - (drift ?? 0);

        // The clocks go forward during this night.
        final ring = DateTime(2026, 3, 8, 7), next = DateTime(2026, 3, 9, 7);
        Future<AlarmArmResult> arm(DateTime now, {int? armed, int? fired}) =>
            armNextAlarm(
              engine: strap.engine,
              alarms: [_daily(7, 0)],
              currentArmedEpoch: armed,
              now: alarmRearmFrom(now, fired),
              allowSkewGrace: fired == null,
            );
        const unchanged = (
          epoch: null,
          disabled: false,
          failed: false,
          echoed: false,
        );
        AlarmArmResult armed(DateTime at) =>
            (epoch: _sec(at), disabled: false, failed: false, echoed: true);

        final evening = DateTime(2026, 3, 7, 22);
        expect(await arm(evening), armed(ring));
        expect(strap.sets, [wire(ring)]);

        // Armed, about to ring, and up to a minute late: leave the band alone.
        for (final now in [
          evening,
          ring.subtract(const Duration(seconds: 2)),
          ring.add(const Duration(seconds: 59)),
        ]) {
          expect(await arm(now, armed: _sec(ring)), unchanged, reason: '$now');
        }
        expect(strap.sets, hasLength(1));

        // It rang two seconds early by the phone: tomorrow, not today again.
        expect(
          await arm(
            ring.subtract(const Duration(seconds: 2)),
            armed: _sec(ring),
            fired: _sec(ring),
          ),
          armed(next),
        );
        expect(
          await arm(ring.add(kAlarmSkewGrace), armed: _sec(ring)),
          armed(next),
        );
        expect(strap.sets, [wire(ring), wire(next), wire(next)]);

        // Moved to 06:45 within that minute: the old time is not kept.
        final moved = await armNextAlarm(
          engine: strap.engine,
          alarms: [_daily(6, 45)],
          currentArmedEpoch: _sec(ring),
          now: ring.add(const Duration(seconds: 20)),
        );
        expect(moved, armed(DateTime(2026, 3, 9, 6, 45)));

        // One weekly row, from its own ring a week before: 167 hours on.
        final weekly = await armNextScheduledOccurrence(
          engine: strap.engine,
          schedule: const [AlarmScheduleEntry(weekday: 6, hour: 7, minute: 0)],
          currentArmedEpoch: null,
          now: DateTime(2026, 3, 1, 7),
        );
        expect(weekly, armed(ring));
        expect(strap.sets.last, wire(ring));
      });
    }
  });

  group('disabled_schedule_clears_only_on_delivery', () {
    test('the saved alarm goes only when the band took the cancel', () async {
      final ring = DateTime(2026, 3, 8, 7);
      const keys = [
        'alarm_epoch',
        'alarm_epoch_confirmed',
        'alarm_fired_for_epoch',
      ];
      SharedPreferences.setMockInitialValues({
        kAlarmRemoteId: 'A',
        'alarm_epoch': _sec(ring),
        'alarm_epoch_confirmed': true,
        'alarm_fired_for_epoch': 1,
      });
      final prefs = await SharedPreferences.getInstance();
      final strap = _Strap()..delivered = false;
      Future<List<Object?>> arm({required bool enabled}) async {
        await headlessArmAndConfirm(
          () => armNextAlarm(
            engine: strap.engine,
            alarms: [_daily(7, 0).copyWith(enabled: enabled)],
            currentArmedEpoch: persistedAlarmEpoch(prefs, 'A'),
            now: DateTime(2026, 3, 7, 22),
          ),
          (_) async => fail('nothing was armed'),
          remoteId: 'A',
        );
        return [for (final key in keys) prefs.get(key)];
      }

      final saved = [_sec(ring), true, 1];
      expect(await arm(enabled: true), saved, reason: 'already armed');
      expect(strap.disables, 0);

      expect(await arm(enabled: false), saved, reason: 'the cancel was lost');
      final lost = strap.disables;
      expect(lost, greaterThan(0));

      strap.delivered = true;
      expect(await arm(enabled: false), [null, null, null]);
      expect(strap.disables, lost + 1, reason: 'tried again');

      expect(await arm(enabled: false), [null, null, null]);
      expect(strap.disables, lost + 1, reason: 'nothing armed to cancel');
      expect(strap.sets, isEmpty);
    });

    test('a failed copy for older builds is finished on the next load', () async {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
      LocalDb.dbName = 'legacy_alarm_service_test.db';
      final path = p.join(
        await databaseFactory.getDatabasesPath(),
        LocalDb.dbName,
      );
      await databaseFactory.deleteDatabase(path);
      addTearDown(() async {
        await LocalDb.close();
        await databaseFactory.deleteDatabase(path);
      });
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final store = SharedPreferencesStorePlatform.instance;
      addTearDown(() => SharedPreferencesStorePlatform.instance = store);

      final now = DateTime(2026, 3, 7, 22);
      final once = _sec(DateTime(2026, 3, 9, 6, 15));
      expect(await saveOnceAlarms(prefs, [once]), isTrue);
      final first = await loadPersistedAlarms(prefs, now: now);
      expect(first.single.onceDateTime(), DateTime(2026, 3, 9, 6, 15));

      final later = _sec(DateTime(2026, 3, 9, 6, 45));
      await LocalDb.upsertAlarm(first.single.copyWith(minute: 45).toRow());
      SharedPreferencesStorePlatform.instance = FailingPreferencesStore(
        store,
        key: kOnceAlarmsKey,
        throws: false,
      );
      await expectLater(
        loadPersistedAlarms(prefs, now: now),
        throwsA(isA<LegacyAlarmMirrorException>()),
      );
      expect(await LocalDb.getCursor(LocalDb.alarmPendingMirror), isNotNull);

      await prefs.setString(kOnceAlarmsKey, '[$once]');
      final loaded = await loadPersistedAlarms(prefs, now: now);
      expect(loaded.single.minute, 45, reason: 'the old copy is not an edit');
      expect(parseOnceAlarms(prefs.getString(kOnceAlarmsKey), now), [later]);
      expect(await LocalDb.getCursor(LocalDb.alarmPendingMirror), isNull);
    });
  });
}
