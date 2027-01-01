import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/days/core/exercises.dart' as core;
import 'package:openstrap_edge/ui2/activity/catalogue.dart';

void main() {
  test('UI and CSV can use the very same core exercise lookup', () {
    expect(exerciseLibrary, same(core.exerciseLibrary));
    expect(coreExerciseCount, core.coreExerciseCount);
    expect(wgerExerciseCount, core.wgerExerciseCount);
    expect(exerciseByKey, equals(core.exerciseByKey));
    for (final row in exerciseLibrary) {
      expect(core.exerciseByKey(row.key), same(row), reason: row.key);
    }
    expect(core.exerciseByKey('retired_lift'), isNull);
  });

  test('exercise_values_are_pure_and_credits_survive', () {
    const keys = [
      'bench_press',
      'incline_db_press',
      'cable_fly',
      'push_up',
      'overhead_press',
      'triceps_pushdown',
      'overhead_extension',
      'barbell_row',
      'lat_pulldown',
      'pull_up',
      'barbell_curl',
      'back_squat',
      'front_squat',
      'deadlift',
      'romanian_deadlift',
      'hip_thrust',
      'leg_press',
      'plank',
      'hanging_leg_raise',
      'dip',
    ];
    expect(core.edgeExerciseLibrary.map((e) => e.key), keys);
    expect(coreExerciseCount, keys.length);
    expect(wgerExerciseCount, 195);
    expect(core.calisthenicsExerciseCount, 52);
    expect(exerciseLibrary.length,
        coreExerciseCount + core.calisthenicsExerciseCount + wgerExerciseCount);
    expect(exerciseByKey('unknown'), isNull);
    for (final (i, row) in core.edgeExerciseLibrary.indexed) {
      expect(exerciseLibrary[i], same(row));
      expect(row.fromWger, isFalse);
      expect(row.sourceUrl, isNull);
      expect(row.sourceCredits, isEmpty);
      final unweighted = {'plank', 'hanging_leg_raise'}.contains(row.key);
      expect(row.bodyweight, unweighted || {'pull_up', 'push_up', 'dip'}.contains(row.key),
          reason: row.key);
      expect(row.step, unweighted ? 0 : row.key == 'incline_db_press' ? 2 : 2.5,
          reason: row.key);
    }
    for (final core.ExerciseDef row in exerciseLibrary) {
      expect(exerciseByKey(row.key), same(row));
      if (!row.key.startsWith('wger:')) continue;
      expect(row.fromWger, isTrue);
      expect(row.sourceId, row.key.substring(5));
      expect(row.sourceUrl,
          'https://wger.de/api/v2/exerciseinfo/?uuid=${row.key.substring(5)}');
      expect(row.sourceUpdatedAt, isNotEmpty);
      expect(row.sourceCredits, isNotEmpty);
    }
    const id = 'eb9476ac-2c00-4f49-a40f-f81682161a75';
    final curl = exerciseByKey('wger:$id')!;
    expect(curl.sourceUpdatedAt, '2026-06-19T18:47:09.433435+02:00');
    final List<core.ExerciseCredit> credits = curl.sourceCredits;
    expect(credits.map((c) => c.author), ['Mariano_O', 'admin', 'wger.de']);
    for (final credit in credits) {
      expect(credit.licenseName, 'CC-BY-SA 4');
      expect(credit.licenseUrl,
          'https://creativecommons.org/licenses/by-sa/4.0/deed.en');
    }
  });

  test('localized_search_stays_on_the_ui_side', () {
    // Deliberately conflict with the ARB in both languages.
    const bench = core.ExerciseDef(
      'bench_press',
      'Bench press',
      ['chest'],
      localizedLabels: {'ru': 'wrong', 'it': 'wrong', 'fr': 'Développé couché'},
      aliases: ['dell’anca'],
      secondaryMuscles: ['Triceps'],
      equipment: ['Barbell'],
      category: 'Strength',
    );
    expect(bench.labelFor('ru'), 'Жим лёжа');
    expect(bench.labelFor('it'), 'Panca piana');
    expect(bench.labelFor('fr'), 'Développé couché');
    expect(bench.labelFor('de'), bench.label);
    expect(bench.matches('  ЖИМ ЛЁЖА ', 'ru'), isTrue);
    expect(bench.matches('panca', 'it'), isTrue);
    for (final q in [
      'bench', 'de\u0301veloppe couche', "dell'anca", 'triceps',
      'barbell', 'strength', 'chest', '  ',
    ]) {
      expect(bench.matches(q, 'it'), isTrue, reason: q);
    }
    expect(bench.matches('squat', 'it'), isFalse);
    const unknown = core.ExerciseDef('unlisted', 'Base', []);
    expect(unknown.labelFor('ru'), 'Base');
    expect(unknown.labelFor('it'), 'Base');
    expect(unknown.matches('base', 'ru'), isTrue);
  });
}
