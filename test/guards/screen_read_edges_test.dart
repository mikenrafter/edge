import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../tool/borders/engine.dart' show resolveTarget;

const _removed = {
  'lib/ui2/activity/exercise_figure.dart': [
    'lib/exercise3d/clip_player.dart',
    'lib/exercise3d/clip_store.dart',
    'lib/exercise3d/exercise_clips.dart',
  ],
  'lib/ui2/yearwrap/wrap_entry.dart': [
    'lib/data/local_repository.dart',
    'lib/l10n/app_localizations.dart',
  ],
  'lib/ui2/yearwrap/wrap_screen.dart': [
    'lib/data/local_repository.dart',
    'lib/gps/route_models.dart',
    'lib/l10n/app_localizations.dart',
    'lib/state/app_state.dart',
  ],
  'lib/ui2/yearwrap/wrap_story.dart': [
    'lib/l10n/app_localizations.dart',
    'lib/l10n/date_text.dart',
    'lib/state/units_controller.dart',
  ],
  'lib/integrations/doctor_report.dart': ['lib/ecg/ecg_models.dart'],
  'lib/platform/activity_relaunch.dart': [
    'lib/notify/notification_service.dart',
  ],
  'lib/ui2/activity/critical_speed_read.dart': [
    'lib/data/db.dart',
    'lib/data/local_repository.dart',
    'lib/gps/route_math.dart',
    'lib/gps/route_models.dart',
  ],
  'lib/ui2/activity/routine_sheet.dart': [
    'lib/l10n/app_localizations.dart',
    'lib/l10n/display_text.dart',
  ],
  'lib/ui2/activity/summary.dart': [
    'lib/gps/route_models.dart',
    'lib/health/health_export.dart',
  ],
  'lib/ui2/onboarding/welcome.dart': ['lib/import/noop_import.dart'],
  'lib/ui2/profile/gallery.dart': ['lib/state/app_state.dart'],
  'lib/ui2/screens/air_nights.dart': [
    'lib/data/db.dart',
    'lib/integrations/weather.dart',
    'lib/l10n/app_localizations.dart',
    'lib/l10n/decimal_text.dart',
  ],
  'lib/ui2/screens/coach.dart': [
    'lib/coach/coach_actions.dart',
    'lib/theme/theme_switcher.dart',
  ],
  'lib/ui2/screens/coach_figures.dart': ['lib/coach/coach_engine.dart'],
  'lib/ui2/screens/day_timeline.dart': ['lib/state/units_controller.dart'],
  'lib/ui2/screens/investigate.dart': ['lib/state/app_state.dart'],
  'lib/ui2/screens/log_sheet.dart': [
    'lib/data/journal_fields.dart',
    'lib/l10n/app_localizations.dart',
    'lib/state/app_state.dart',
  ],
  'lib/ui2/screens/nutrition_screen.dart': ['lib/data/local_repository.dart'],
  'lib/ui2/screens/quit_tracker.dart': [
    'lib/data/db.dart',
    'lib/data/local_repository.dart',
    'lib/l10n/app_localizations.dart',
    'lib/l10n/display_text.dart',
  ],
  'lib/state/app_state.dart': [
    'lib/exercise3d/clip_store.dart',
    'lib/exercise3d/exercise_clips.dart',
    'lib/compute/rep_session.dart',
    'lib/health/health_nap_export.dart',
    'lib/ui2/activity/live.dart',
  ],
};

Set<String> _targets(String path, String text) => {
  for (final d in parseString(
    content: text,
  ).unit.directives.whereType<NamespaceDirective>())
    for (final uri in [d.uri, ...d.configurations.map((c) => c.uri)])
      resolveTarget(path, uri.stringValue!),
};

void main() {
  test('screen reads and platform callbacks use their owners', () {
    final violations = <String>[];
    for (final entry in _removed.entries) {
      final path = entry.key;
      final targets = _targets(path, File(path).readAsStringSync());
      for (final retired in entry.value) {
        if (targets.contains(retired)) violations.add('$path -> $retired');
      }
    }
    expect(violations, isEmpty);
  });

  test('the decimal parser no longer exports the display formatter', () {
    final source = File('lib/l10n/decimal_text.dart').readAsStringSync();
    expect(
      parseString(content: source).unit.directives.whereType<ExportDirective>(),
      isEmpty,
    );
  });
}
