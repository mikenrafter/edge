import 'dart:convert';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:openstrap_edge/compute/derivation_engine.dart' show kAlgoVersion;
import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/data/local_repository_impl.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/data/local_repository.dart';
import 'package:openstrap_edge/models/sleep_headline.dart';
import 'package:openstrap_edge/ui2/screens/home_screen.dart';

class _Repo extends LocalRepository {
  _Repo(this.today);
  final Map<String, dynamic> today;
  @override
  Future<Map<String, dynamic>> getToday() async => today;
  @override
  Future<Map<String, dynamic>> getTodayStored() async => today;
  @override
  Future<Map<String, dynamic>> getInsights() async => {};
  @override
  Future<Map<String, dynamic>> getProfile() async => {};
  @override
  Future<Map<String, dynamic>> getDaySleepV2(String day) async => {};
  @override
  Future<int> pendingActivityCount() async => 0;
}

void main() {
  // Why: all Home entry points must honor accepted and unassessed naps.
  // Catches: fixing historical Home while today's loaders retain main TST.
  // Reaches: real Home loaders consume the getToday metric-envelope shape.
  for (final c in [
    (name: 'known nap', nap: true, total: 360, omit: false, expected: 360),
    (name: 'unknown nap duration', nap: true, total: null, omit: false, expected: null),
    (name: 'no nap unassessed total', nap: false, total: null, omit: false, expected: 300),
    (name: 'legacy main only', nap: false, total: null, omit: true, expected: 300),
  ]) {
    for (final provisional in [false, true]) {
      test('Today ${c.name}, provisional=$provisional', () async {
        final summary = <String, dynamic>{
          'duration_min': {'value': 300, 'confidence': .8, 'tier': 'ESTIMATE'},
          if (!c.omit) 'total_asleep_min': c.total,
          if (c.nap) 'periods': [
            {'is_main': true, 'duration_min': 300},
            {'is_main': false, 'duration_min': c.total == null ? null : 60},
          ],
          if (provisional) 'provisional': true,
        };
        final today = <String, dynamic>{
          'sleep': provisional ? <String, dynamic>{} : summary,
          if (provisional) 'sleep_provisional': summary,
          'daily': <String, dynamic>{},
          'status': {
            'today_day': '2026-10-26', 'overnight_day': '2026-10-26',
            'overnight_state': provisional ? 'building' : 'ready',
            'recovery_state': provisional ? 'provisional' : 'final',
          },
        };
        final repo = _Repo(today);
        final loaded = await HomeData.load(repo);
        expect(loaded.sleepMin.value, c.expected);
        if (c.expected != null) expect(loaded.sleepMin.confidence, .8);
        expect((await HomeData.load(repo, null, true)).sleepMin.value, c.expected);
        if (!provisional) {
          expect(HomeData.fromPublishedToday(today).sleepMin.value, c.expected);
        } else {
          expect(provisionalSleepOf(today).value, c.expected);
        }
      });
    }
  }
  // Why: timeline-only and period naps must block main-only fallback; no-nap
  // mornings with null aggregate still show measured main duration.
  test('headline refuses unknown aggregates when naps exist and preserves no-nap main', () {
    expect(combinedSleepAsleepMin({'duration_min': 300}, timelineNaps: [{}]), isNull);
    expect(combinedSleepAsleepMin({'duration_min': 300, 'periods': [{'is_main': false}]}), isNull);
    expect(combinedSleepAsleepMin({'duration_min': 300, 'total_asleep_min': null}), 300);
    expect(combinedSleepAsleepMin({'duration_min': 300}), 300);
  });
  group('Today repository aggregate projection', () {
    const day = '2026-10-26';
    setUp(() async {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
      LocalDb.dbName = 'home_combined_sleep_test.db';
      await LocalDb.close();
      await databaseFactory.deleteDatabase(p.join(await databaseFactory.getDatabasesPath(), LocalDb.dbName));
    });
    tearDown(() async {
      await LocalDb.close();
      await databaseFactory.deleteDatabase(p.join(await databaseFactory.getDatabasesPath(), LocalDb.dbName));
    });
    // Why: fake payloads alone cannot prove getToday serves the aggregate.
    // Catches: Home is fixed but the repository only sends main duration.
    // Reaches: stored prior-night read runs the real shared summary projection.
    for (final total in <int?>[360, null]) {
      test('stored Today payload carries aggregate $total', () async {
        await LocalDb.putDayResult(dayId: day, algoVersion: kAlgoVersion,
          payloadJson: jsonEncode({
            'date': day,
            'sleep': {'accounting': {'value': {'tst_sec': 18000}}},
            'sleep_periods': {
              'total_asleep_min': total,
              'periods': [
                {'is_main': true, 'duration_min': 300},
                {'is_main': false, 'duration_min': total == null ? null : 60},
              ],
            },
          }), windowJson: '{}');
        await LocalDb.putComputeFreshness('today', jsonEncode({
          'today_day': day, 'overnight_day': day,
          'overnight_state': 'ready', 'activity_state': 'ready',
        }));
        final today = await LocalRepositoryImpl(getProfileMap: () => {}).getTodayStored();
        final sleep = (today['sleep'] as Map).cast<String, dynamic>();
        expect(sleep.containsKey('total_asleep_min'), true);
        expect(sleep['total_asleep_min'], total);
        expect(combinedSleepAsleepMin(sleep), total);
        expect((sleep['duration_min'] as Map)['value'], 300);
      });
    }
  });

}
