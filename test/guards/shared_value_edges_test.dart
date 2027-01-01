// Values that several folders read live in cores, and widgets take what they
// need from the caller. Each caller below once imported the file that owned a
// value, together with everything that file imports.
import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../tool/borders/engine.dart' show resolveTarget;

/// Former target -> the callers that must not import it, all under lib/.
const _removed = {
  'ble/band_status_l10n.dart': ['ui2/screens/home_screen.dart'],
  'ble/ble_state.dart': ['ui2/screens/home_screen.dart'],
  'ble/garmin_link.dart': ['app.dart', 'ui2/profile/wearable_numbers.dart'],
  'ble/helio_strap_link.dart': [
    'app.dart',
    'ui2/profile/wearable_numbers.dart',
  ],
  'ble/night_stream.dart': ['ui2/profile/wearable_numbers.dart'],
  'ble/polar_loop_link.dart': ['ui2/profile/wearable_numbers.dart'],
  'compute/air_nights.dart': ['ui2/screens/air_nights.dart'],
  'compute/athlete_type.dart': [
    'notify/athlete_type_watch.dart',
    'ui2/athlete/athlete_emblem.dart',
    'ui2/athlete/athlete_share.dart',
    'ui2/profile/gallery.dart',
    'ui2/screens/athlete_type.dart',
    'ui2/screens/health_screen.dart',
  ],
  'compute/hr_max.dart': ['ui2/profile/settings.dart'],
  'compute/inputs/canonical.dart': [
    'ble/night_stream.dart',
    'ui2/screens/home_screen.dart',
  ],
  'compute/inputs/garmin_inputs.dart': ['ui2/profile/wearable_numbers.dart'],
  'compute/inputs/raw_inputs.dart': ['ui2/profile/wearable_numbers.dart'],
  'compute/nap_edits.dart': ['models/activity_suggestion.dart'],
  'compute/profile.dart': ['health/health_export.dart'],
  'compute/quit_compare.dart': [
    'ui2/screens/quit_tracker.dart',
    'ui2/screens/wellness_screen.dart',
  ],
  'compute/rep_exercises.dart': ['state/app_state.dart'],
  'compute/substrate.dart': ['ble/adapters/polar_loop.dart'],
  'compute/vo2max_standing_read.dart': ['notify/athlete_type_watch.dart'],
  'data/db.dart': [
    'ble/night_stream.dart',
    'compute/inputs/raw_inputs.dart',
    'notify/athlete_type_watch.dart',
  ],
  'data/local_repository.dart': ['ui2/screens/athlete_type.dart'],
  'data/series_codec.dart': ['compute/athlete_type.dart'],
  'data/session_load.dart': ['compute/athlete_type.dart'],
  'data/step_calibration.dart': ['sync/paired_device.dart'],
  'data/year_wrap_rows.dart': ['ui2/yearwrap/wrap_year.dart'],
  'l10n/app_localizations.dart': [
    'ui2/athlete/athlete_share.dart',
    'ui2/discard_dialog.dart',
    'ui2/screens/athlete_type.dart',
  ],
  'l10n/athlete_type_text.dart': [
    'notify/athlete_type_watch.dart',
    'ui2/screens/athlete_type.dart',
  ],
  'models/activity_suggestion.dart': [
    'app.dart',
    'ui2/screens/log_sheet.dart',
    'ui2/screens/naps.dart',
    'ui2/screens/sleep_detail.dart',
    'ui2/screens/workout_screen.dart',
  ],
  'notify/athlete_type_watch.dart': [
    'state/app_state.dart',
    'ui2/screens/athlete_type.dart',
    'ui2/screens/health_screen.dart',
  ],
  'state/app_state.dart': ['ui2/activity/picker.dart'],
  'state/live_sleep_policy.dart': ['ui2/screens/sleep_detail.dart'],
  'state/sync_controller.dart': [
    'ui2/screens/home_load.dart',
    'ui2/screens/home_screen.dart',
  ],
  'sync/background_sync.dart': ['health/health_export.dart'],
  'sync/reset_gate.dart': [
    'notify/athlete_type_watch.dart',
    'notify/notification_relay.dart',
  ],
  'ui2/activity/catalogue.dart': [
    'coach/coach_actions.dart',
    'compute/athlete_type.dart',
  ],
  'ui2/activity/summary.dart': ['state/workout_controller.dart'],
  'ui2/screens/athlete_type.dart': ['app.dart'],
};

/// Where each moved name is declared, and declared only once.
const _homes = {
  'ActivityKind': 'lib/days/core/activity_kind.dart',
  'AthleteReadings': 'lib/days/core/athlete_type.dart',
  'AthleteType': 'lib/days/core/athlete_type.dart',
  'BandCondition': 'lib/band/core/band_status.dart',
  'BandStatus': 'lib/band/core/band_status.dart',
  'DeriveSaveTimeout': 'lib/store/core/derive_timeout.dart',
  'LiveSleepResult': 'lib/days/core/live_sleep_policy.dart',
  'LoggedSet': 'lib/days/core/logged_set.dart',
  'Wearing': 'lib/band/core/paired_metadata.dart',
  'YearWrapRows': 'lib/days/core/year_wrap_rows.dart',
  'athleteTypeChangeBody': 'lib/days/core/athlete_type.dart',
  'athleteTypeOf': 'lib/days/core/athlete_type.dart',
  'detailedRecordingCursor': 'lib/store/core/sampling.dart',
  'kAthleteTypeSidesKey': 'lib/days/core/athlete_type.dart',
  'kOwnBeatsReadinessMethod': 'lib/store/core/sampling.dart',
  'kRawStagesMethod': 'lib/store/core/sampling.dart',
  'kRepCountExercises': 'lib/days/core/rep_exercises.dart',
  'quitDayNumber': 'lib/days/core/quit_compare.dart',
  'sessionCarriedLoad': 'lib/days/core/activity_catalogue.dart',
  'strengthSetsToRows': 'lib/days/core/logged_set.dart',
};

Set<String> _targets(String path, String source) => {
  for (final d in parseString(content: source).unit.directives)
    if (d is NamespaceDirective)
      for (final uri in [d.uri, ...d.configurations.map((c) => c.uri)])
        resolveTarget(path, uri.stringValue!),
};

Iterable<String> _declared(String source) => [
  for (final d in parseString(content: source).unit.declarations)
    ...switch (d) {
      ClassDeclaration() => [d.namePart.typeName.lexeme],
      EnumDeclaration() => [d.namePart.typeName.lexeme],
      TypeAlias() => [d.name.lexeme],
      FunctionDeclaration() => [d.name.lexeme],
      TopLevelVariableDeclaration() => [
        for (final v in d.variables.variables) v.name.lexeme,
      ],
      _ => const <String>[],
    },
];

void main() {
  test('callers read shared values without their old owners', () {
    final kept = [
      for (final MapEntry(key: to, value: callers) in _removed.entries)
        for (final from in callers)
          if (_targets('lib/$from', File('lib/$from').readAsStringSync())
              .contains('lib/$to'))
            '$from -> $to',
    ];
    expect(kept, isEmpty);
  });

  test('each shared value has one home, in a core', () {
    final names = RegExp('\\b(${_homes.keys.join('|')})\\b');
    final found = <String, List<String>>{};
    for (final file in Directory('lib').listSync(recursive: true)) {
      if (file is! File || !file.path.endsWith('.dart')) continue;
      final source = file.readAsStringSync();
      if (!names.hasMatch(source)) continue;
      for (final name in _declared(source).where(_homes.containsKey)) {
        (found[name] ??= []).add(file.path);
      }
    }
    expect(found, {for (final e in _homes.entries) e.key: [e.value]});
  });
}
