import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/band/core/signals.dart' as core;
import 'package:openstrap_edge/ble/adapters/colmi.dart' show kColmiHistoryDays;
import 'package:openstrap_edge/ble/adapters/signals.dart';

import '../../tool/borders/engine.dart' show resolveTarget;

Set<String> _targets(String path, [String? source]) => {
  for (final directive in parseString(
    content: source ?? File(path).readAsStringSync(),
  ).unit.directives.whereType<NamespaceDirective>())
    for (final uri in [
      directive.uri,
      ...directive.configurations.map((c) => c.uri),
    ])
      resolveTarget(path, uri.stringValue!),
};

void main() {
  test('signal_keys_ranks_and_colmi_window_match_existing_readers', () {
    expect(InputSignal.values.map((s) => s.name), [
      'rrIntervals',
      'hr1Hz',
      'hrSparse',
      'accel1Hz',
      'accelHighRate',
      'ppgGreen',
      'ppgRedIr',
      'skinTempRaw',
      'steps',
      'skinTempC',
      'activityLevel',
      'deviceHrv',
      'deviceStages',
      'deviceResp',
      'deviceSpo2',
      'deviceStress',
      'vendorScalars',
    ]);
    expect(kRankedSignals.map((s) => s.name).toSet(), {
      'hr1Hz',
      'rrIntervals',
      'accel1Hz',
      'ppgRedIr',
      'skinTempRaw',
      'hrSparse',
    });
    expect(identical(core.InputSignal.hr1Hz, InputSignal.hr1Hz), isTrue);
    expect(kColmiHistoryDays, 7);
    const colmi = 'lib/compute/inputs/colmi_inputs.dart';
    const history = 'lib/band/core/colmi_history.dart';
    const signals = 'lib/band/core/signals.dart';
    final query = File(colmi).readAsStringSync();
    expect(query, contains('(from - 86400) * 1000'));
    expect(query, contains('(to + (kColmiHistoryDays + 1) * 86400) * 1000'));
    expect(
      File('lib/ble/adapters/colmi.dart').readAsStringSync(),
      contains('for (var d = 0; d < kColmiHistoryDays; d++)'),
    );
    for (final client in [
      'data/coverage_resolver',
      'data/db',
      'compute/derivation_engine',
      'compute/derive_prepare',
      'compute/inputs/canonical',
      'compute/inputs/sparse_inputs',
      'compute/staged_sleep_cache',
      'compute/substrate_retention',
      'compute/substrate_union',
    ]) {
      expect(_targets('lib/$client.dart'), contains(signals), reason: client);
    }
    expect(_targets(colmi), contains(history));
    expect(
      _targets(
        colmi,
        query.replaceAll('band/core/colmi_history', 'ble/adapters/colmi'),
      ),
      isNot(contains(history)),
    );
    expect(_targets('lib/ble/adapters/signals.dart'), {signals});
    expect(_targets('lib/ble/adapters/colmi.dart'), contains(history));
    expect(_targets(signals), isEmpty);
    expect(_targets(history), isEmpty);
  });

  test('data_and_compute_have_no_direct_ble_dependencies', () {
    const db = 'lib/data/db.dart';
    const canonical = 'lib/compute/inputs/canonical.dart';
    const catalogue = 'lib/band/core/device_catalogue.dart';
    const samples = 'lib/band/core/neutral_sample.dart';
    Set<String> forbidden(String path, [String? text]) => {
      for (final target in _targets(path, text))
        if (target.startsWith('lib/ble/') ||
            (path == db && target == canonical))
          '$path -> $target',
    };
    for (final (path, source, target) in [
      (
        db,
        "import '../ble/adapters/signals.dart';",
        'lib/ble/adapters/signals.dart',
      ),
      (
        canonical,
        "import 'package:openstrap_edge/ble/adapters/adapter.dart';",
        'lib/ble/adapters/adapter.dart',
      ),
      (
        db,
        "export '../ble/adapters/_registry.dart';",
        'lib/ble/adapters/_registry.dart',
      ),
      (
        db,
        "import '../compute/inputs/canonical.dart' show kWorkoutArmedSensors;",
        canonical,
      ),
    ]) {
      expect(forbidden(path, source), {'$path -> $target'});
    }
    final violations = <String>{};
    for (final folder in ['lib/data', 'lib/compute']) {
      for (final f in Directory(
        folder,
      ).listSync(recursive: true, followLinks: false).whereType<File>()) {
        if (f.path.endsWith('.dart')) violations.addAll(forbidden(f.path));
      }
    }
    expect(violations, isEmpty);
    expect(_targets(db), containsAll([catalogue, samples]));
    for (final path in [
      'data/local_repository_impl',
      'compute/derivation_engine',
      'compute/inputs/canonical',
      'compute/inputs/device_night_samples',
      'compute/inputs/measurement_inputs',
      'compute/inputs/sparse_inputs',
      'ble/slot_comparison',
      'ble/adapters/_registry',
    ]) {
      expect(_targets('lib/$path.dart'), contains(catalogue), reason: path);
    }
    expect(_targets(catalogue), {'lib/band/core/signals.dart'});
    expect(_targets(samples), isEmpty);
    for (final path in [
      'lib/ble/adapters/adapter.dart',
      'lib/ble/adapters/_registry.dart',
    ]) {
      expect(_targets(path), contains(samples));
    }
  });
}
