// What the athlete type is read from: the stored sessions, after the one-time
// clear of old VO2max estimates, with the sides that were last resolved.
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/compute/derivation_engine.dart';
import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/days/core/athlete_type.dart';
import 'package:openstrap_edge/platform/prefs.dart';
import 'package:openstrap_edge/state/app_state.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const _man20 = <String, dynamic>{'age': 20, 'sex': 'm'};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    LocalDb.dbName = 'openstrap_athlete_type_read_test.db';
    await databaseFactory.deleteDatabase(
        p.join(await databaseFactory.getDatabasesPath(), LocalDb.dbName));
    SharedPreferences.setMockInitialValues({kAthleteTypeSidesKey: 'LHH'});
    await Prefs.reload();
  });
  tearDown(() async {
    await LocalDb.close();
    await databaseFactory.deleteDatabase(
        p.join(await databaseFactory.getDatabasesPath(), LocalDb.dbName));
  });

  /// Ten runs, one a day, each with a VO2max estimate and a one-minute drop.
  Future<void> bankRuns() async {
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    for (var d = 1; d <= 10; d++) {
      final start = now - d * 86400;
      await LocalDb.putSession({
        'id': 'run$d',
        'type': 'running',
        'start_ts': start,
        'end_ts': start + 2400,
        'status': 'done',
        'created_at': start,
        'hrr_bpm': 20 + d,
        'vo2max_estimate': 60.0,
      });
    }
  }

  test('old estimates are cleared before the sessions are read, once',
      () async {
    await bankRuns();
    final first = await DerivationEngine.athleteReadings();
    expect(first.vo2max, isNull,
        reason: 'the estimates are from before the pace guard');
    expect(first.hrrCount, 10);
    expect(first.hrrBpm, 25.5);
    expect(first.previous, AthleteType.fromSides('LHH'));

    await bankRuns();
    expect((await DerivationEngine.athleteReadings()).vo2max, 60);
  });

  test('the app repository reads the same, and the type needs all three',
      () async {
    await LocalDb.clearPreGuardVo2maxEstimates();
    await bankRuns();
    final repo = createLocalRepository(getProfileMap: () => _man20);
    final r = await repo.getAthleteReadings();
    expect((r.vo2max, r.hrrBpm, r.hrrCount), (60, 25.5, 10));
    expect(await DerivationEngine.athleteType(_man20), isNull,
        reason: 'no steady workout, so no durability');
  });
}
