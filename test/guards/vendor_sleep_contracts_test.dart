import 'dart:convert';
import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../tool/borders/check.dart';
import '../../tool/borders/engine.dart' show resolveTarget;

const _leaf = 'lib/days/core/vendor_sleep.dart';
const _selection = 'lib/compute/vendor_sleep.dart';
final _clients = [
  'lib/data/db.dart',
  'lib/data/local_repository_impl.dart',
  for (final adapter in [
    'adapter',
    'colmi',
    'garmin',
    'helio_strap',
    'miband234',
    'oura',
    'pebble',
    'polar_loop',
  ])
    'lib/ble/adapters/$adapter.dart',
];

bool _usesLeaf(String path, String source) {
  final targets = parseString(content: source).unit.directives.whereType<NamespaceDirective>().map(
    (d) => resolveTarget(path, d.uri.stringValue!),
  );
  return targets.contains(_leaf) && !targets.contains(_selection);
}

void main() {
  test('adapters_and_data_only_use_vendor_leaf', () {
    final inventory = Inventory.parse(jsonDecode(File(importInventoryPath).readAsStringSync()));
    for (final path in _clients) {
      final text = File(path).readAsStringSync();
      expect(_usesLeaf(path, text), isTrue, reason: path);
      final detour = text.replaceAll('days/core/vendor_sleep.dart', 'compute/vendor_sleep.dart');
      expect(_usesLeaf(path, detour), isFalse, reason: path);
      expect(inventory.pairs, isNot(contains('$path -> $_selection')));
      expect(inventory.retired, contains('$path -> $_selection'));
    }
    final input = File(_leaf);
    expect(input.existsSync(), isTrue);
    final leaf = parseString(content: input.readAsStringSync()).unit;
    expect(leaf.directives, isEmpty);
    final selection = parseString(content: File(_selection).readAsStringSync()).unit;
    for (final directives in [
      selection.directives.whereType<ImportDirective>(),
      selection.directives.whereType<ExportDirective>(),
    ]) {
      expect(directives.map((d) => resolveTarget(_selection, d.uri.stringValue!)), contains(_leaf));
    }
    // Pin the moved declarations to the pre-split implementation while
    // allowing subsequent retirements elsewhere in the dependency graph.
    final old = Process.runSync('git', [
      'show',
      'dff112b94d42ea556066321d345a5e297438fbc0:$_selection',
    ]);
    expect(old.exitCode, 0);
    final original = parseString(content: old.stdout as String).unit.declarations;
    final start = original.indexWhere(
      (n) => n is ClassDeclaration && n.namePart.typeName.lexeme == 'VendorEpoch',
    );
    final end = original.indexWhere(
      (n) => n is ClassDeclaration && n.namePart.typeName.lexeme == 'VendorNight',
    );
    expect(start, greaterThanOrEqualTo(0));
    expect(end, greaterThan(start));
    expect(
      leaf.declarations.map((n) => n.toSource()),
      original.sublist(start, end + 1).map((n) => n.toSource()),
    );
    final functions = selection.declarations.whereType<FunctionDeclaration>().map(
      (f) => f.name.lexeme,
    );
    expect(
      functions,
      containsAll([
        'ownedVendorNights',
        'vendorNightRejection',
        'vendorStagedSegmentation',
        'vendorOnlySegmentation',
      ]),
    );
    expect(
      selection.declarations.map((n) => n.toSource()),
      isNot(anyElement(isIn(leaf.declarations.map((n) => n.toSource())))),
    );
  });
}
