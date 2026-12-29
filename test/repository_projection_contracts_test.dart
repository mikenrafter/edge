import 'dart:convert';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/compute/derivation_engine.dart';
import 'package:openstrap_edge/compute/hr_max.dart';
import 'package:openstrap_edge/compute/inputs/canonical.dart'
    show withoutWearableEstimates;
import 'package:openstrap_edge/compute/onehz_pipeline.dart';
import 'package:openstrap_edge/compute/profile.dart';
import 'package:openstrap_edge/compute/staging_provenance.dart';
import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/data/local_repository_impl.dart';
import 'package:openstrap_edge/state/app_state.dart' show createLocalRepository;

import 'support/ed2a_recalc_fixture.dart';

Future<void> _put(String day, Map<String, Object?> fields) async {
  await LocalDb.putDayResult(
    dayId: day,
    algoVersion: kAlgoVersion,
    finalized: true,
    payloadJson: jsonEncode({'date': day, ...fields}),
    windowJson: '{}',
  );
}

String _date(int day) => '2020-02-${day.toString().padLeft(2, '0')}';

void main() {
  late LocalRepositoryImpl repo;
  setUpAll(edInit);
  setUp(() async {
    await edFresh('u09_projection');
    repo = createLocalRepository(getProfileMap: () => const {'age': 30});
  });
  tearDown(edDrop);

  test('thin_inputs_and_imported_note_precedence', () async {
    expect(Profile.fromMap(null).toMap(), isEmpty);
    expect(
      Profile.fromMap({
        'age': 30.6,
        'weight_kg': 70,
        'height_cm': 171.5,
        'sex': 'F',
        'resting_hr': 53.9,
        'hr_zone_bounds': [30, 100, 110, 120, 130],
        'ignored': 1,
      }).toMap(),
      {
        'age': 31,
        'weight_kg': 70.0,
        'height_cm': 171.5,
        'sex': 'f',
        'resting_hr': 54,
        'hr_zone_bounds': [30, 100, 110, 120, 130],
      },
    );
    expect([0.49, 0.5, 120.49, 120.5].map(plausibleAgeYears), [
      false,
      true,
      true,
      false,
    ]);
    expect([49, 50, 272, 273].map(plausibleHeightCm), [
      false,
      true,
      true,
      false,
    ]);
    expect([19, 20, 400, 401].map(plausibleWeightKg), [
      false,
      true,
      true,
      false,
    ]);
    expect(['M', 'female', 'other', null].map(workoutSex), [
      'male',
      'female',
      'nonbinary',
      'nonbinary',
    ]);
    expect(bmiOf(70, null), isNull);
    expect(bmiOf(70, 200), 17.5);
    expect(stagingProvenanceOf(null), isEmpty);
    expect(
      stagingProvenanceOf({
        'staging_method': false,
        'staging_fallback_sec': 30,
        'staging_wake_clamped_sec': double.nan,
      }),
      isEmpty,
    );
    expect(
      stagingProvenanceOf({
        'staging_method': 'future',
        'staging_fallback': 'new',
        'staging_fallback_sec': -1,
        'staging_wake_clamped_sec': 1.7,
      }),
      {
        'staging_method': 'future',
        'staging_fallback': 'new',
        'staging_wake_clamped_sec': 2,
      },
    );
    expect(
      needInputNote('beats', have: 2, need: 5),
      'need_input:name=beats,have=2,need=5',
    );
    expect(needInputNote('beats', have: 2), 'need_input:name=beats');
    expect(
      skinTempAbsentNote(have: 3, nightHasTemp: false),
      'need_input:name=skin_temp',
    );
    for (final has in [null, true]) {
      expect(skinTempAbsentNote(have: 3, nightHasTemp: has), 'unknown_cause');
    }
    await _put(edDay, {
      'imported': true,
      'absent_notes': {'strain': 'stored:original', 'trimp': ''},
    });
    final strain = await repo.getDayStrain(edDay);
    expect(strain['note'], 'stored:original');
    final absent = strain['absent'] as Map;
    expect(absent['strain']['note'], 'stored:original');
    for (final key in [
      'training_load',
      'calories',
      'calories_total',
      'max_hr_used',
      'zones',
    ]) {
      expect(absent[key]['note'], 'need_input:name=imported_day');
    }
    expect(strain['strain'], isNull);
    expect(await repo.getDayZoneMinutes(edDay), isNull);
  });

  test('temperature_count_uses_the_same_admitted_dates', () async {
    final db = await LocalDb.instance;
    final dates = List.generate(9, (i) => _date(i + 1));
    await _put(dates[1], {'imported': true});
    for (final d in dates) {
      await db.insert('metric_series', {
        'date': d,
        'key': 'skin_temp_adc',
        'value': 12.0,
      });
    }
    for (final (index, version, family) in [
      (1, 146, 'gen4'),
      (2, 145, 'gen5'),
      (3, 145, null),
      (4, 146, null),
      (5, 145, 'gen4'),
      (6, 146, 'gen4'),
      (7, 159, 'gen4'),
      (8, 159, 'garmin'),
    ]) {
      await db.insert('metric_series_version', {
        'date': dates[index],
        'algo_version': version,
        'device_family': family,
      });
    }
    final stamps = await LocalDb.metricSeriesVersions();
    final imported = await LocalDb.importedDates();
    final foreign = await LocalDb.foreignFamilyDates(ignore: {'garmin'});
    expect(imported, {dates[1]});
    expect(foreign, {dates[2]});
    expect(isLegacyGen4Temp(145, 'gen5'), isFalse);
    expect(skinTempAdmittedDates(dates, imported, foreign, stamps), {
      dates[4],
      dates[6],
      dates[7],
      dates[8],
    });
    expect(await skinTempBaselineNights(), 4);
    // A conflicting historical stamp vetoes the day in either order.
    final older = {
      'date': dates[6],
      'algo_version': 145,
      'device_family': 'gen4',
    };
    for (final mixed in [
      [older, ...stamps],
      [...stamps, older],
    ]) {
      expect(skinTempAdmittedDates(dates, imported, foreign, mixed), {
        dates[4],
        dates[7],
        dates[8],
      });
    }
  });

  test('zones_match_manual_observed_reserve_and_age', () {
    expect(validManualZoneBounds([30, 90, 120, 150, 220]), isTrue);
    for (final invalid in [
      [30, 90, 120, 150],
      [29, 90, 120, 150, 220],
      [30, 90, 90, 150, 220],
      [30, 100, 90, 150, 220],
      [30, 90, 120, 150, 221],
    ]) {
      expect(validManualZoneBounds(invalid), isFalse);
    }
    const legacy = [30, 90, 120, 150, 230];
    final bounds = manualZoneBoundsFromProfile({'hr_zone_bounds': legacy});
    expect(bounds, legacy);
    final manual = trainingZones(
      age: 30,
      observedCeilingBpm: 198,
      manualZoneLowerBpm: bounds,
    )!;
    expect(manual.source, 'manual');
    expect(manual.zones.map((z) => z.lower), legacy);
    expect(manual.zones.last.upper, 231);
    for (final family in [null, 'gen4', 'unknown']) {
      expect(estimatedMaxHr(30, family), 187);
      expect(estimatedMaxHr(1990, family), isNull);
    }
    expect(trainingZones(), isNull);
    expect(trainingZones(observedCeilingBpm: 0), isNull);
    expect(trainingZones(observedCeilingBpm: 152)!.source, 'observed');
    expect(trainingZones(age: 30, observedCeilingBpm: 186)!.source, 'tanaka');
    expect(trainingZones(age: 30, observedCeilingBpm: 187)!.source, 'observed');
    expect(
      trainingZones(
        age: 30,
        observedCeilingBpm: 190,
        restingHrHistory: List.filled(28, 50),
      )!.source,
      'karvonen',
    );
    expect(
      ['karvonen', 'manual', 'tanaka', 'observed', null].map(zonesAreMeasured),
      [true, false, false, false, false],
    );
  });

  test('mask_keeps_the_original_bundle_for_other_readers', () async {
    for (final family in [null, 'unknown', 'gen4', 'gen5']) {
      final b = <String, dynamic>{
        'device_family': family,
        'scalars': {'strain': 8, 'deep_min': 12},
      };
      expect(withoutWearableEstimates(b), same(b));
    }
    for (final thin in [
      <String, dynamic>{'device_family': 'ultrahuman'},
      <String, dynamic>{'device_family': 'ultrahuman', 'scalars': false},
    ]) {
      expect(withoutWearableEstimates(thin), same(thin));
    }
    final full = <String, dynamic>{
      'device_family': 'ultrahuman',
      'sleep_source': 'auto',
      'clinical': {
        'readiness_composite': {'provisional': true},
      },
      'scalars': {
        'readiness': 72,
        'strain': 8,
        'deep_min': 12,
        'calories': 200,
        'rhr': 54,
      },
      'zones': {'z1': 10, 'z2': 5, 'z3': 4, 'z4': 3, 'z5': 2},
      'series': {
        'hypnogram': [
          {'t': 1000, 'v': 2},
        ],
        'strain_curve': [
          {'t': 1000, 'v': 8},
        ],
        'zone_timeline': [
          {'t': 1000, 'z': 3},
        ],
        'hr_curve': [
          {'t': 1000, 'v': 80},
        ],
      },
      'sleep': {
        'accounting': {
          'value': {
            'tst_sec': 7200,
            'deep_sec': 720,
            'light_sec': 5280,
            'rem_sec': 1200,
            'nrem_sec': 6000,
          },
        },
      },
    };
    final snapshot = jsonEncode(full);
    for (var i = 0; i < 2; i++) {
      final masked = withoutWearableEstimates(full);
      expect(masked['scalars'], {'rhr': 54});
      expect(masked['zones'], isNull);
      expect((masked['series'] as Map).keys, ['hr_curve']);
      expect(masked['sleep']['accounting']['value'], {'tst_sec': 7200});
      expect(jsonEncode(full), snapshot);
    }
    for (final family in ['oura', 'colmi']) {
      // Oura's unavailable strain and Colmi's estimated calories (even
      // though its best capability is device) must both stay off native cards.
      final device = {...full, 'device_family': family, 'clinical': null};
      final shown = withoutWearableEstimates(device);
      expect(shown['scalars']['strain'], isNull);
      expect(shown['scalars']['calories'], isNull);
      expect(shown['scalars']['readiness'], 72);
      expect(shown['scalars']['deep_min'], 12);
      expect(shown['series']['hypnogram'], isNotNull);
      final fallback = withoutWearableEstimates({
        ...device,
        'sleep_source': 'auto_fallback',
      });
      expect(fallback['series']['hypnogram'], isNull);
      expect(fallback['sleep']['accounting']['value']['deep_sec'], 720);
    }

    await _put(edDay, full);
    final row = await LocalDb.dayResult(edDay);
    final before = LocalRepositoryImpl.bundleDecodes;
    await repo.sharingDayReads(() async {
      for (var i = 0; i < 2; i++) {
        final strain = await repo.getDayStrain(edDay);
        expect(strain['strain'], isNull);
        expect(strain['curve'], isEmpty);
        expect(strain['zone_timeline'], isEmpty);
        expect(await repo.getDayZoneMinutes(edDay), isNull);
        final sleep = await repo.getDaySleepV2(edDay);
        expect(sleep['deep_min'], isNull);
        expect(sleep['duration_min'], 120);
        expect(await LocalDb.dayResult(edDay), row);
      }
    });
    expect(LocalRepositoryImpl.bundleDecodes - before, 1);
    expect(jsonEncode(full), snapshot);
  });

  test('seeded day projections preserve the stored rows', () async {
    final random = Random(20261228);
    final days = List.generate(12, (i) => _date(i + 1));
    final steps = <int>[];
    for (final (i, day) in days.indexed) {
      steps.add(random.nextInt(12000));
      await _put(day, {
        if (i.isOdd) 'imported': true,
        if (i % 3 == 0) 'absent_notes': {'strain': 'stored:thin'},
        if (i.isEven) 'zones': {'z1': i, 'z2': 4, 'z3': 3, 'z4': 2, 'z5': 1},
        'scalars': {
          'steps': steps.last,
          if (i.isEven) 'strain': i + 0.5,
          if (i % 3 == 1) 'skin_temp_z': 0.75,
        },
        'sleep_source': 'auto',
        'sleep': {
          'accounting': {
            'value': {
              'tst_sec': 25200,
              'waso_sec': 600,
              'light_sec': 15000,
              'deep_sec': 4800,
              'rem_sec': 5400,
            },
          },
          'staging_method': 'hmm',
          if (i.isOdd) ...{
            'staging_effective_method': 'cardio',
            'staging_fallback': 'hmm_unavailable',
            'staging_fallback_sec': i + 0.6,
          },
        },
      });
    }
    final db = await LocalDb.instance;
    final before = await db.query('day_result', orderBy: 'day_id');
    expect(before, hasLength(days.length));
    final projections = <Object?>[];
    for (final (i, day) in days.indexed) {
      final strain = await repo.getDayStrain(day);
      final sleep = await repo.getDaySleepV2(day);
      final heart = await repo.getDayHeart(day);
      final zones = await repo.getDayZoneMinutes(day);
      projections.add([day, strain, sleep, heart, zones]);
      expect(strain['steps'], steps[i]);
      expect(strain['strain'], i.isEven ? i + 0.5 : null);
      expect(sleep['staging_method'], 'hmm');
      expect(sleep['staging_fallback_sec'], i.isOdd ? i + 1 : null);
      expect(zones, i.isEven ? [i, 4, 3, 2, 1] : null);
      final temp = heart['skin_temp'] as Map;
      if (i % 3 == 1) {
        expect(temp['value'], 0.75);
      } else {
        expect(temp['note'], 'need_baseline:have=0,need=3');
      }
    }
    expect(projections, hasLength(days.length));
    expect(await db.query('day_result', orderBy: 'day_id'), before);
  });
}
