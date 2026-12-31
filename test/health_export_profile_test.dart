import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/health/health_export.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Health Connect gets the day's resting burn as a daily rate, which only the
/// stored profile can give.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('flutter_health');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final basal = <Object?>[];

  setUp(() async {
    basal.clear();
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    LocalDb.dbName = 'openstrap_health_profile_test.db';
    await databaseFactory.deleteDatabase(
        p.join(await databaseFactory.getDatabasesPath(), LocalDb.dbName));
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'delete') return true;
      if (call.method != 'writeData') return null;
      final args = call.arguments as Map;
      if (args['dataTypeKey'] == 'BASAL_ENERGY_BURNED') basal.add(args['value']);
      return true;
    });
    final now = DateTime.now();
    final y = DateTime(now.year, now.month, now.day - 1);
    await LocalDb.putDayResult(
      dayId: y.toIso8601String().substring(0, 10),
      algoVersion: 120,
      payloadJson: jsonEncode({
        'scalars': {'calories': 500, 'calories_total': 1400},
      }),
      windowJson: '{}',
      finalized: false,
    );
  });

  tearDown(() async {
    messenger.setMockMethodCallHandler(channel, null);
    await LocalDb.close();
    await databaseFactory.deleteDatabase(
        p.join(await databaseFactory.getDatabasesPath(), LocalDb.dbName));
  });

  test('the resting burn is billed at the stored profile', () async {
    SharedPreferences.setMockInitialValues({
      'local_profile_json':
          '{"age": 30, "weight_kg": 70, "height_cm": 180, "sex": "m"}',
    });
    await HealthExporter(isAppleOverride: false).exportAll();
    expect(basal, [1680]);
  });

  for (final (name, stored) in [
    ('no profile', const <String, Object>{}),
    ('an unreadable profile', {'local_profile_json': '{"age": 30'}),
    ('a profile stored as another type', {'local_profile_json': 7}),
  ]) {
    test('$name writes no resting burn and does not fail the export', () async {
      SharedPreferences.setMockInitialValues(stored);
      await HealthExporter(isAppleOverride: false).exportAll();
      expect(basal, isEmpty);
    });
  }
}
