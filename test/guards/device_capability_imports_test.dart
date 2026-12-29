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
}
