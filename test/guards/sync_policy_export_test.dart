// lib/sync/sync_policy.dart may re-export one pure core, with a pinned list.
// Every other export that crosses a folder is an older one listed below.
import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../tool/borders/engine.dart' show normalizeSource, resolveTarget;
import '../support/resolved_fixture.dart';

const _policy = 'lib/sync/sync_policy.dart';
const _core = 'lib/band/core/link_policy.dart';

const _shown = {
  'BandPromptPolicy',
  'BandPromptRequest',
  'ClockPolicy',
  'ClockRef',
  'isCorruptFutureRtc',
  'isLinkStale',
  'isPlausibleUnix',
  'kBackfillIdleTimeoutSeconds',
  'kBackfillIntervalSeconds',
  'kForeignHistoryQuietSeconds',
  'kForeignHistoryStallSeconds',
  'kFutureMargin',
  'kHistoricalAbortRetryDelaySeconds',
  'kHistoryFirstStartTimeoutSeconds',
  'kHistoryNoStartRetriesPerSession',
  'kIosBackgroundPromptIntervalSeconds',
  'kIosBackgroundPromptLease',
  'kIosBackgroundPromptReason',
  'kKeepAliveIntervalSeconds',
  'kLinkFreshnessNoStreamSeconds',
  'kLinkFreshnessSeconds',
  'kLivenessFuseSeconds',
  'kMinPlausibleUnix',
  'kNoStreamPollSilenceSeconds',
  'kRtcReverifyIntervalSeconds',
  'kSessionRangeMargin',
  'kSmartWakePromptIntervalSeconds',
  'kStuckOfflineResetSeconds',
  'livenessSilence',
  'plausibleRecordInstant',
  'recordTimestampUntrusted',
  'ResumeLinkAction',
  'resumeLinkAction',
  'rtcReverifyDue',
};

/// Do not add to this list. New code imports the core directly.
const _crossFolderExports = {
  'lib/ble/adapters/_registry.dart -> lib/band/core/device_catalogue.dart',
  'lib/ble/adapters/_registry.dart -> lib/band/core/neutral_sample.dart',
  'lib/ble/adapters/adapter.dart -> lib/band/core/neutral_sample.dart',
  'lib/ble/adapters/colmi.dart -> lib/band/core/colmi_history.dart',
  'lib/ble/adapters/signals.dart -> lib/band/core/signals.dart',
  'lib/coach/coach_config.dart -> lib/platform/coach_defaults.dart',
  'lib/compute/accepted_naps.dart -> lib/days/core/accepted_naps.dart',
  'lib/compute/derivation_engine.dart -> lib/days/core/recovery_policy.dart',
  'lib/compute/derivation_engine.dart -> lib/days/core/skin_temp_policy.dart',
  'lib/compute/derivation_engine.dart -> lib/store/core/derivation_identity.dart',
  'lib/compute/findings.dart -> lib/days/core/recovery_policy.dart',
  'lib/compute/hr_max.dart -> lib/days/core/hr_max.dart',
  'lib/compute/hr_max.dart -> lib/days/core/manual_zones.dart',
  'lib/compute/inputs/canonical.dart -> lib/band/core/device_catalogue.dart',
  'lib/compute/inputs/canonical.dart -> lib/band/core/metric_class.dart',
  'lib/compute/inputs/garmin_inputs.dart -> lib/store/core/sampling.dart',
  'lib/compute/manual_session.dart -> lib/days/core/manual_window.dart',
  'lib/compute/manual_session.dart -> lib/store/core/sampling.dart',
  'lib/compute/nap_edits.dart -> lib/days/core/nap_edits.dart',
  'lib/compute/onehz_pipeline.dart -> lib/days/core/absence_notes.dart',
  'lib/compute/profile.dart -> lib/days/core/profile.dart',
  'lib/compute/sleep_profile_policy.dart -> lib/days/core/sleep_profile_policy.dart',
  'lib/compute/staging_provenance.dart -> lib/days/core/staging_provenance.dart',
  'lib/compute/step_calibration_fit.dart -> lib/days/core/step_calibration_fit.dart',
  'lib/compute/substrate.dart -> lib/store/core/sampling.dart',
  'lib/compute/vendor_sleep.dart -> lib/days/core/vendor_sleep.dart',
  'lib/data/backup_extras.dart -> lib/store/core/settings.dart',
  'lib/import/import_container.dart -> lib/data/transfer_container.dart',
  'lib/import/import_container.dart -> lib/data/transfer_types.dart',
  'lib/import/journal_csv_import.dart -> lib/data/csv_parser.dart',
  'lib/state/triathlon_reconciler.dart -> lib/data/triathlon_store.dart',
  'lib/sync/paired_device.dart -> lib/band/core/paired_metadata.dart',
  'lib/sync/reset_gate.dart -> lib/store/core/reset_gate.dart',
  'lib/sync/sync_policy.dart -> lib/band/core/link_policy.dart',
  'lib/ui2/activity/catalogue.dart -> lib/days/core/activity_catalogue.dart',
  'lib/ui2/activity/catalogue.dart -> lib/days/core/exercises.dart',
  'lib/ui2/activity/favorites.dart -> lib/days/core/favorite_activities.dart',
};

CompilationUnit _parse(String path) => parseString(
  content: File(path).readAsStringSync(),
  throwIfDiagnostics: false,
).unit;

Set<String> _declared(CompilationUnit unit) => {
  for (final declaration in unit.declarations)
    ...switch (declaration) {
      ClassDeclaration(:final namePart) => [namePart.typeName.lexeme],
      EnumDeclaration(:final namePart) => [namePart.typeName.lexeme],
      FunctionDeclaration(:final name) => [name.lexeme],
      TopLevelVariableDeclaration(:final variables) => [
        for (final variable in variables.variables) variable.name.lexeme,
      ],
      _ => const <String>[],
    },
};

void main() {
  test('sync_policy re-exports exactly the pinned names from one core', () {
    final unit = _parse(_policy);
    final local = [
      for (final directive in unit.directives.whereType<UriBasedDirective>())
        if (resolveTarget(_policy, directive.uri.stringValue!) case final to
            when to.startsWith('lib/'))
          (directive, to),
    ];
    expect(local.map((d) => d.$2), [_core]);
    final export = local.single.$1 as ExportDirective;
    expect(export.configurations, isEmpty);
    final show = export.combinators.single as ShowCombinator;
    final names = [for (final name in show.shownNames) name.name];
    expect(names, hasLength(_shown.length));
    expect(names.toSet(), _shown);
    // A local declaration would win over the export and split the value.
    expect(_declared(unit).intersection(_shown), isEmpty);
  });

  test('no other export crosses a folder', () {
    final found = {
      for (final file in Directory('lib').listSync(recursive: true))
        if (file is File && file.path.endsWith('.dart'))
          for (final export
              in _parse(file.path).directives.whereType<ExportDirective>())
            for (final uri in [
              export.uri.stringValue!,
              for (final arm in export.configurations) arm.uri.stringValue!,
            ])
              if (resolveTarget(normalizeSource(file.path), uri) case final to
                  when to.startsWith('lib/') &&
                      to.split('/')[1] !=
                          normalizeSource(file.path).split('/')[1])
                '${normalizeSource(file.path)} -> $to',
    };
    expect(found, _crossFolderExports);
  });

  const link = {'band/core/link_policy.dart': 'class Link {} class Other {}'};
  test('the border admits the one re-export', () async {
    await checkResolvedFixture({
      ...link,
      'sync/sync_policy.dart':
          "export '../band/core/link_policy.dart' show Link;",
      'gestures/core/caller.dart':
          "import '../../sync/sync_policy.dart'; Link? link;",
    }, false);
  });

  for (final (name, from, source) in const [
    ('no list', 'sync/sync_policy.dart', "export '../band/core/link_policy.dart';"),
    (
      'a hide list',
      'sync/sync_policy.dart',
      "export '../band/core/link_policy.dart' hide Other;",
    ),
    (
      'an import',
      'sync/sync_policy.dart',
      "import '../band/core/link_policy.dart' show Link; Link? link;",
    ),
    (
      'another core',
      'sync/sync_policy.dart',
      "export '../band/core/other.dart' show Else;",
    ),
    (
      'a conditional arm',
      'sync/sync_policy.dart',
      "export 'dart:math' if (dart.library.io) '../band/core/link_policy.dart' show Link;",
    ),
    (
      'the other core helper',
      'data/day_label.dart',
      "export '../band/core/link_policy.dart' show Link;",
    ),
  ]) {
    test('the border refuses $name', () async {
      await checkResolvedFixture(
        {...link, 'band/core/other.dart': 'class Else {}', from: source},
        true,
        from: 'lib/$from',
        reason: 'core helper imports app',
      );
    });
  }
}
