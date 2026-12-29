import 'dart:convert';
import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../tool/borders/engine.dart' show resolveTarget;

const _canonical = 'lib/compute/inputs/canonical.dart';
const _repo = 'lib/data/local_repository_impl.dart';
const _db = 'lib/data/db.dart';
const _links = [
  'colmi',
  'coros',
  'garmin',
  'helio_strap',
  'hrs',
  'miband',
  'oura',
  'pebble',
  'polar_loop',
  'polar_pmd',
  'session',
  'ultrahuman',
];

final _selection = RegExp(
  r'\b(pairedRowOf|wearableEnabled(Cursor)?|activeWearable(Id)?|deviceFlagOn|'
  r'adoptPairedWearable|setActiveWearable|useDevice|setWearableEnabled|'
  r'refreshSessionSensorSources|rederiveAroundWearableChange|isWearableRow)\b',
);

String _compact(AstNode node) => node.toSource().replaceAll(RegExp(r'\s+'), '');

// An export can forward policy without naming it. A helper that returns a
// selection call also forwards it. A derive pass that merely consults its own
// active wearable is not itself a selection API.
class _Forwarding extends RecursiveAstVisitor<void> {
  bool found = false;
  void inspect(Expression? expr) {
    if (expr == null) return;
    final expression = expr.unParenthesized;
    if (expression is AwaitExpression) {
      inspect(expression.expression);
    } else if (expression is MethodInvocation) {
      found |= _selection.hasMatch(expression.methodName.name);
    } else if (expression is Identifier || expression is PropertyAccess) {
      found |= _selection.hasMatch(expression.toSource());
    }
  }

  @override
  void visitExpressionFunctionBody(ExpressionFunctionBody node) {
    inspect(node.expression);
    super.visitExpressionFunctionBody(node);
  }

  @override
  void visitReturnStatement(ReturnStatement node) {
    inspect(node.expression);
    super.visitReturnStatement(node);
  }
}

Set<String> _violations(Map<String, String> files) {
  final next = <String, Set<String>>{};
  for (final MapEntry(key: path, value: text) in files.entries) {
    final unit = parseString(content: text).unit;
    final forward = _Forwarding();
    unit.accept(forward);
    final targets = next[path] = {};
    for (final d in unit.directives.whereType<NamespaceDirective>()) {
      for (final uri in [d.uri, ...d.configurations.map((c) => c.uri)]) {
        final target = resolveTarget(path, uri.stringValue!);
        if (path == _repo &&
            target == _canonical &&
            d is ImportDirective &&
            d.combinators.singleOrNull?.toSource() ==
                'show withoutWearableEstimates') {
          continue;
        }
        if (d is ExportDirective ||
            forward.found ||
            path.startsWith('lib/ble/') ||
            path.startsWith('lib/data/')) {
          targets.add(target);
        }
      }
    }
  }
  final reach = {_canonical};
  while (true) {
    final size = reach.length;
    for (final entry in next.entries) {
      if (entry.value.any(reach.contains)) reach.add(entry.key);
    }
    if (reach.length == size) break;
  }
  return {
    for (final path in reach)
      if (path.startsWith('lib/ble/') || path.startsWith('lib/data/')) path,
  };
}

class _Calls extends RecursiveAstVisitor<void> {
  final calls = <MethodInvocation>[];
  @override
  void visitMethodInvocation(MethodInvocation node) {
    calls.add(node);
    super.visitMethodInvocation(node);
  }
}

void main() {
  test('selection_has_no_ble_canonical_or_reverse_policy_path', () {
    const link = 'lib/ble/hrs_link.dart';
    const via = 'lib/bridge/forward.dart';
    for (final path in [link, _db]) {
      for (final route in [
        "export '../compute/inputs/canonical.dart';",
        "import 'package:openstrap_edge/compute/inputs/canonical.dart' as c; dynamic read()=>c.pairedRowOf('a');",
        "import '../compute/inputs/canonical.dart' as c; Future<bool> flag() async { return await c.deviceFlagOn('a'); }",
        "export 'safe.dart' if (dart.library.io) '../compute/inputs/canonical.dart';",
      ]) {
        expect(
          _violations({path: "import '../bridge/forward.dart';", via: route}),
          contains(path),
        );
      }
      expect(
        _violations({path: "import '../compute/inputs/canonical.dart';"}),
        contains(path),
      );
    }
    expect(
      _violations({
        _repo: "import '../compute/derivation_engine.dart';",
        'lib/compute/derivation_engine.dart':
            "import 'inputs/canonical.dart'; Future<void> run() async { final w = await activeWearable(); print(w); }",
      }),
      isEmpty,
    );
    final sources = {
      for (final f in Directory(
        'lib',
      ).listSync(recursive: true).whereType<File>())
        if (f.path.endsWith('.dart') &&
            !f.path.startsWith('lib/l10n/') &&
            (f.path.startsWith('lib/ble/') ||
                f.path.startsWith('lib/data/') ||
                f.readAsStringSync().contains('export ') ||
                _selection.hasMatch(f.readAsStringSync())))
          f.path: f.readAsStringSync(),
    };
    expect(_violations(sources), isEmpty);
    final edges =
        jsonDecode(
              File('test/guards/import_baseline.json').readAsStringSync(),
            )['edges']
            as Map;
    for (final file in [..._links.map((l) => '${l}_link'), 'slot_comparison']) {
      final path = 'lib/ble/$file.dart';
      expect(edges[path], isNot(contains(_canonical)), reason: path);
      if (file != 'slot_comparison') {
        expect(sources[path], contains('LocalDb.pairedRowOf('), reason: path);
      }
    }
    final repo = parseString(content: sources[_repo]!).unit;
    expect(_compact(repo), contains('LocalDb.deviceFlagOn(n.deviceId)'));
    expect(
      repo.directives
          .whereType<ImportDirective>()
          .where((d) => resolveTarget(_repo, d.uri.stringValue!) == _canonical)
          .single
          .combinators
          .single
          .toSource(),
      'show withoutWearableEstimates',
    );
    expect(File('lib/data/device_selection.dart').existsSync(), isFalse);
  });

  test('each_pairing_path_passes_the_change_coordinator', () {
    final paths = <String, List<String>>{
      'ui2/pairing/device_picker': [
        'pairRegisteredEntry',
        'pairOuraRingWithTypedKey',
        'pairHelioStrapWithTypedKey',
      ],
      'ui2/profile/pair_sensor': [
        'pairNotifySensor',
        'pairRegisteredEntry',
        'pairOuraRingWithTypedKey',
        'pairHelioStrapWithTypedKey',
      ],
      'ui2/profile/devices': ['pairOuraRing', 'pairMiBand234'],
      'ui2/pairing/pair_dispatch': ['pairNotifySensor', 'plain'],
      'ble/hrs_link': ['_DevicePairingIo', 'adoptPairedWearable'],
      'ble/helio_strap_link': [
        'persistHelioPairing',
        '_persistHeld',
        'adoptPairedWearable',
      ],
      'ble/miband_link': ['adoptPairedWearable'],
      'ble/oura_link': [
        '_pairOuraRing',
        'pairOuraRingWithKeys',
        '_pairOuraRing',
        '_pairOuraRing',
        'adoptPairedWearable',
      ],
    };
    for (final MapEntry(key: file, value: names) in paths.entries) {
      final unit = parseString(
        content: File('lib/$file.dart').readAsStringSync(),
      ).unit;
      final visitor = _Calls();
      unit.accept(visitor);
      final calls = visitor.calls
          .where((n) => names.contains(n.methodName.name))
          .toList();
      expect(
        calls.map((n) => n.methodName.name),
        unorderedEquals(names),
        reason: file,
      );
      final coordinator =
          file.startsWith('ui2/') && !file.endsWith('pair_dispatch')
          ? 'rederiveAroundWearableChange'
          : 'aroundChange';
      for (final call in calls) {
        expect(
          call.argumentList.arguments.map(_compact),
          contains('aroundChange:$coordinator'),
          reason: '$file: ${call.methodName}',
        );
        if (call.methodName.name == 'adoptPairedWearable') {
          expect(call.target?.toSource(), 'LocalDb');
          expect(call.parent, isA<AwaitExpression>());
        }
      }
    }
  });
}
