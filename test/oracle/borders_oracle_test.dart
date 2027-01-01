// Independent oracle, derived from plan.md §1, data.md §6A D0 and
// untangle/scope.md §4A. No implementation helpers are used.
//
// Contract gaps (cases requiring an answer are skipped, not guessed):
// * The CLI is absent at this base. The orchestrator supplied provisional rule
//   ids; exact mapping, violation multiplicity and attribution/via for
//   overlapping direct and transitive paths remain unspecified. We check the
//   allow/deny verdict and valid metadata without inventing an id mapping.
// * Owner visibility through exports that selectively hide symbols, and the
//   semantics of `part` crossing library boundaries, are not defined well
//   enough to assert symbol-level visibility. Cases here use an unambiguous
//   edge to a forbidden file rather than infer which names are visible.
// * The full legacy main-to-main direction table is not enumerated in the
//   supplied spec; the ratchet cases use its named data/compute boundary.
// * Later modules' exact boundaries and the location of kFeatureStores are not
//   specified; no invented path or policy is tested for those exceptions.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';

const _seed = 20261228;
const _modules = <String>{
  'store', 'permits', 'band', 'haptics', 'journal', 'days', 'gestures', 'alarms',
};
const _allowed = <String, Set<String>>{
  'store': {'data'},
  'permits': {},
  'band': {'store', 'ble', 'data', 'platform'},
  'haptics': {'band'},
  'journal': {'store', 'data'},
  'days': {'store', 'notify'},
  'gestures': {'band', 'haptics', 'journal', 'store', 'platform'},
  'alarms': {'store', 'band', 'haptics', 'days', 'notify', 'platform'},
};

// This model describes only the direct edges with explicit rules in the map.
bool _ownerMayRead(String owner, String target) =>
    target == 'permits' || owner == target || _allowed[owner]!.contains(target);

class _Case {
  const _Case(this.name, this.files, this.violation, {this.rule, this.reportedFrom, this.allowUnsupported = false});
  final String name;
  final Map<String, String> files;
  final bool violation;
  final String? rule;
  final String? reportedFrom;
  final bool allowUnsupported;
}

String _directive(String kind, String uri) => "$kind '$uri';\n";

List<_Case> _cases() {
  final random = Random(_seed);
  final cases = <_Case>[];
  final targets = <String>{..._modules, 'ble', 'data', 'platform', 'notify'};
  // Every listed owner-to-owner/main permission and refusal. Files are public
  // owner entry points so this does not conflate access with visibility.
  for (final owner in _modules) {
    for (final target in targets) {
      if (owner == target) continue;
      final source = '$owner/caller.dart';
      final dest = _modules.contains(target) ? '$target/$target.dart' : '$target/leaf.dart';
      cases.add(_Case('$owner -> $target', {
        source: _directive('import', 'package:openstrap_edge/$dest'),
        dest: 'class Leaf {}\n',
      }, !_ownerMayRead(owner, target)));
    }
  }
  for (final module in _modules) {
    cases.addAll([
      _Case('$module core -> other core', {
        '$module/core/a.dart': _directive('import', 'package:openstrap_edge/band/core/b.dart'),
        'band/core/b.dart': 'class B {}\n',
      }, false),
      _Case('$module core -> owner', {
        '$module/core/a.dart': _directive('import', 'package:openstrap_edge/haptics/haptics.dart'),
        'haptics/haptics.dart': 'class H {}\n',
      }, true),
      _Case('$module core -> main', {
        '$module/core/a.dart': _directive('import', 'package:openstrap_edge/data/other.dart'),
        'data/other.dart': 'class D {}\n',
      }, true),
      for (final leaf in ['data/day_label.dart', 'sync/sync_policy.dart'])
        _Case('$module core -> $leaf', {
          '$module/core/a.dart': _directive('import', 'package:openstrap_edge/$leaf'),
          leaf: 'class D {}\n',
        }, false),
      _Case('main -> $module core', {
        'data/caller.dart': _directive('import', 'package:openstrap_edge/$module/core/a.dart'),
        '$module/core/a.dart': 'class A {}\n',
      }, false),
      _Case('main -> $module owner', {
        'data/oracle_owner.dart': _directive('import', 'package:openstrap_edge/$module/$module.dart'),
        '$module/$module.dart': 'class A {}\n',
      }, module != 'permits', rule: module == 'permits' ? null : 'owner-visibility'),
      _Case('state -> $module public', {
        'state/oracle_public.dart': _directive('import', 'package:openstrap_edge/$module/$module.dart'),
        '$module/$module.dart': 'class A {}\n',
      }, module != 'permits', rule: module == 'permits' ? null : 'owner-visibility'),
      _Case('state -> $module private', {
        'state/oracle_private.dart': _directive('import', 'package:openstrap_edge/$module/private.dart'),
        '$module/private.dart': 'class A {}\n',
      }, module != 'permits'),
      _Case('ui -> $module public', {
        'ui2/oracle_public.dart': _directive('import', 'package:openstrap_edge/$module/$module.dart'),
        '$module/$module.dart': 'class A {}\n',
      }, module != 'permits', rule: module == 'permits' ? null : 'owner-visibility'),
    ]);
  }
  cases.addAll([
    _Case('core -> permits root', {
      'days/core/a.dart': _directive('import', 'package:openstrap_edge/permits/permits.dart'),
      'permits/permits.dart': 'class P {}\n',
    }, false),
    _Case('permits root -> other core', {
      'permits/permits.dart': _directive('import', 'package:openstrap_edge/band/core/b.dart'),
      'band/core/b.dart': 'class B {}\n',
    }, false),
    _Case('permits root -> owner', {
      'permits/permits.dart': _directive('import', 'package:openstrap_edge/haptics/haptics.dart'),
      'haptics/haptics.dart': 'class H {}\n',
    }, true),
  ]);
  // All conditional directives are forbidden, including within an owner.
  for (final kind in ['import', 'export']) {
    cases.addAll([
      _Case('conditional $kind outside owner', {
        'ui2/oracle_conditional.dart': "$kind 'one.dart' if (dart.library.io) 'two.dart';\n",
        'ui2/one.dart': 'class One {}\n',
        'ui2/two.dart': 'class Two {}\n',
      }, true, rule: 'conditional'),
      _Case('conditional $kind within owner and core', {
        'days/oracle_conditional.dart': "$kind 'local.dart' if (dart.library.io) 'package:openstrap_edge/band/core/b.dart';\n",
        'days/local.dart': 'class Local {}\n',
        'band/core/b.dart': 'class B {}\n',
      }, true, rule: 'conditional'),
      _Case('non-conditional $kind within owner', {
        'days/oracle_plain.dart': "$kind 'local.dart';\n",
        'days/local.dart': 'class Local {}\n',
      }, false),
      for (final target in ['haptics/haptics.dart', 'data/oracle.dart'])
        _Case('conditional $kind from owner to $target', {
          'days/oracle_conditional.dart': "$kind 'local.dart' if (dart.library.io) 'package:openstrap_edge/$target';\n",
          'days/local.dart': 'class Local {}\n',
          target: 'class Target {}\n',
        }, true, rule: 'conditional'),
    ]);
  }
  // Canonicalization must not change the verdict for a forbidden core edge.
  for (final uri in [
    '../../haptics/haptics.dart',
    './../../haptics/./haptics.dart',
    'package:openstrap_edge/haptics/haptics.dart',
    'package:openstrap_edge/haptics/../haptics/haptics.dart',
    'package:openstrap_edge/haptics/%68aptics.dart',
  ]) {
    for (final kind in ['import', 'export', 'part']) {
      cases.add(_Case('$kind $uri', {
        'days/core/a.dart': _directive(kind, uri),
        'haptics/haptics.dart': 'class H {}\n',
      }, true));
    }
  }
  // Forwarders in arbitrary directories, including unlisted main folders.
  for (final middle in ['data', 'unlisted', 'haptics/core']) {
    for (final length in [2, 3, 4]) {
      final files = <String, String>{};
      final path = <String>['days/core/start.dart'];
      for (var i = 0; i < length - 1; i++) {
        path.add('$middle/forward$i.dart');
      }
      path.add('haptics/haptics.dart');
      for (var i = 0; i < path.length - 1; i++) {
        files[path[i]] = _directive(i == 0 ? 'import' : 'export',
            'package:openstrap_edge/${path[i + 1]}');
      }
      files[path.last] = 'class H {}\n';
      cases.add(_Case('detour $middle $length', files, true));
    }
  }
  cases.addAll([
    _Case('owner reached through show export', {
      'data/caller.dart': _directive('import', 'package:openstrap_edge/data/forward.dart'),
      'data/forward.dart': "export 'package:openstrap_edge/haptics/haptics.dart' show H;\n",
      'haptics/haptics.dart': 'class H {}\n',
    }, true),
    _Case('nested core is not module core', {
      'data/caller.dart': _directive('import', 'package:openstrap_edge/haptics/private/core/x.dart'),
      'haptics/private/core/x.dart': 'class X {}\n',
    }, true),
    _Case('conditional forbidden target', {
      'days/core/a.dart': "import 'package:openstrap_edge/band/core/b.dart' if (dart.library.io) 'package:openstrap_edge/haptics/haptics.dart';\n",
      'band/core/b.dart': 'class B {}\n',
      'haptics/haptics.dart': 'class H {}\n',
    }, true, rule: 'conditional'),
  ]);
  cases.shuffle(random);
  return cases;
}

// Keep the one seeded order. Each test gets the normal timeout even on a
// worker where starting all 208 analyzer processes takes more than two minutes.
List<List<_Case>> _partition(List<_Case> cases) => [
  for (var start = 0; start < cases.length; start += 52)
    cases.sublist(start, min(start + 52, cases.length)),
];

String _dartExecutable() {
  var dir = File(Platform.resolvedExecutable).parent;
  while (true) {
    final dart = File('${dir.path}/bin/cache/dart-sdk/bin/dart');
    if (dart.existsSync()) return dart.path;
    final parent = dir.parent;
    if (parent.path == dir.path) return 'dart';
    dir = parent;
  }
}

late Directory _binaryDir;
String? _compiledCli;

const _budget = Duration(minutes: 2);

// A test timeout alone leaves its async loop running during the next group.
class _GroupDeadline {
  final clock = Stopwatch()..start();
  Process? active;
  bool cancelled = false;

  void cancel() {
    cancelled = true;
    active?.kill();
  }

  void check() {
    if (cancelled || clock.elapsed >= _budget) {
      throw TimeoutException('Border oracle group exceeded its deadline', _budget);
    }
  }
}

Future<ProcessResult> _runCli(List<String> args, [_GroupDeadline? group]) async {
  final exe = _compiledCli ?? _dartExecutable();
  final command = _compiledCli == null
      ? ['run', 'tool/check_borders.dart', ...args]
      : args;
  if (group == null) return Process.run(exe, command);

  group.check();
  final child = await Process.start(exe, command);
  group.active = child;
  final output = systemEncoding.decoder.bind(child.stdout).join();
  final errors = systemEncoding.decoder.bind(child.stderr).join();
  try {
    group.check();
    final code = await child.exitCode.timeout(_budget - group.clock.elapsed);
    return ProcessResult(child.pid, code, await output, await errors);
  } on TimeoutException {
    group.cancel();
    await child.exitCode;
    rethrow;
  } finally {
    group.active = null;
  }
}

Object? _lastJson(String stdout) {
  // Build hooks may print a preamble; scan from the end for a JSON object.
  for (var i = stdout.length - 1; i >= 0; i--) {
    if (stdout[i] != '{') continue;
    try {
      final value = jsonDecode(stdout.substring(i).trim());
      if (value is Map && value.containsKey('violations')) return value;
    } on FormatException {
      // This may be a nested object rather than the envelope.
    }
  }
  return stdout;
}

Future<void> _check(_Case c, [_GroupDeadline? group]) async {
  final root = await Directory.systemTemp.createTemp('borders-oracle-');
  try {
    final lib = Directory('${root.path}/lib')..createSync();
    for (final entry in c.files.entries) {
      final file = File('${lib.path}/${entry.key}');
      file.parent.createSync(recursive: true);
      file.writeAsStringSync(entry.value);
    }
    final baseline = File('${root.path}/baseline.json')..writeAsStringSync('[]\n');
    final result = await _runCli([
      '--lib', lib.path,
      '--baseline', baseline.path, '--json',
    ], group);
    group?.check();
    Object? actual;
    actual = _lastJson(result.stdout as String);
    final expected = c.violation ? 1 : 0;
    final validEnvelope = actual is Map && actual['violations'] is List;
    final matchingList = validEnvelope &&
        ((actual['violations'] as List).isNotEmpty == c.violation);
    const ids = {
      'store', 'permits', 'band', 'haptics', 'journal', 'days', 'gestures',
      'alarms', 'notify', 'main', 'state', 'app_owners', 'later',
      'baseline-addition', 'owner-visibility', 'conditional',
    };
    final validMetadata = validEnvelope && actual['violations']
        .every((v) => v is Map && ids.contains(v['rule']) &&
            v['from'] is String && v['to'] is String && v['via'] is List);
    final paths = c.files.keys.toList();
    final directEdgeFound = !c.violation || paths.length != 2 ||
        (validEnvelope && actual['violations'].any((v) =>
            v is Map && v['from'] == 'lib/${paths.first}' &&
            v['to'] == 'lib/${paths.last}'));
    final ruleFound = c.rule == null || (validEnvelope &&
        actual['violations'].any((v) => v is Map && v['rule'] == c.rule));
    final sourceFound = c.reportedFrom == null || (validEnvelope &&
        actual['violations'].any((v) => v is Map && v['from'] == c.reportedFrom));
    final unsupported = c.allowUnsupported && result.exitCode == 2;
    expect(unsupported || (result.exitCode == expected && matchingList && validMetadata &&
        directEdgeFound && ruleFound && sourceFound), isTrue,
        reason: 'seed=$_seed case=${c.name}\n'
            'small fixture tree=${const JsonEncoder.withIndent('  ').convert(c.files)}\n'
            'expected violations=${c.violation ? 'at least one' : 'none'}; exit=$expected\n'
            'actual JSON=$actual; exit=${result.exitCode}; stderr=${result.stderr}');
  } finally {
    await root.delete(recursive: true);
  }
}

void main() {
  setUpAll(() async {
    _binaryDir = await Directory.systemTemp.createTemp('borders-oracle-cli-');
    final binary = '${_binaryDir.path}/check_borders';
    final result = await Process.run(_dartExecutable(), [
      'compile', 'exe', 'tool/check_borders.dart', '-o', binary,
    ]);
    if (result.exitCode == 0 && File(binary).existsSync()) {
      _compiledCli = binary;
    } else {
      stdout.writeln('CLI compilation failed; falling back to dart run: ${result.stderr}');
    }
  });
  tearDownAll(() async => _binaryDir.delete(recursive: true));

  final cases = _cases();
  final groups = _partition(cases);
  test('seeded oracle covers each generated case exactly once', () {
    final ordered = groups.expand((group) => group).toList();
    expect(cases, hasLength(208));
    expect(ordered, orderedEquals(cases));
    expect(ordered.map((c) => c.name).toSet(), hasLength(cases.length));
    expect(groups, hasLength(4));
    expect(groups, everyElement(hasLength(52)));
  });

  var timingsValid = true;
  for (final (index, group) in groups.indexed) {
    test('seeded independent module-border oracle group ${index + 1}', () async {
      final deadline = _GroupDeadline();
      var checked = 0;
      addTearDown(() {
        if (checked < group.length) {
          timingsValid = false;
          deadline.cancel();
        }
      });
      try {
        for (final c in group) {
          deadline.check();
          await _check(c, deadline);
          deadline.check();
          checked++;
        }
      } finally {
        deadline.clock.stop();
        if (checked < group.length) timingsValid = false;
        final timing = timingsValid
            ? 'elapsed_ms=${deadline.clock.elapsedMilliseconds}'
            : 'timing discarded';
        stdout.writeln('seed=$_seed group=${index + 1} checked=$checked/${group.length} $timing');
      }
    }, timeout: const Timeout(_budget));
  }

  // The single-instance BandBoard rule is not assigned to the border CLI;
  // only its field list is assigned to the import test in plan.md §1.
  for (final c in <_Case>[
    for (final kind in ['import', 'export'])
      for (final (file, refused) in [
        ('app_localizations.dart', false),
        ('clock_format.dart', true),
        ('locale_controller.dart', true),
      ])
        _Case('owner $kind of l10n/$file', {
          'days/oracle.dart': _directive(kind, 'package:openstrap_edge/l10n/$file'),
          'l10n/$file': 'class Leaf {}\n',
        }, refused, rule: refused ? 'days' : null),
    for (final named in [false, true])
      _Case('part owner use ${named ? 'named' : 'uri'}', {
        'ui2/oracle_library.dart': "library oracle_library;\nimport 'package:openstrap_edge/gestures/gestures.dart';\npart 'oracle_part.dart';\n",
        'ui2/oracle_part.dart': named
            ? 'part of oracle_library;\nGesture? used;\n'
            : "part of 'oracle_library.dart';\nGesture? used;\n",
        'gestures/gestures.dart': 'class Gesture {}\n',
      }, true, rule: 'owner-visibility', reportedFrom: 'lib/ui2/oracle_part.dart'),
    _Case('part with no owner use', {
      'ui2/oracle_library.dart': "library oracle_library;\npart 'oracle_part.dart';\n",
      'ui2/oracle_part.dart': "part of 'oracle_library.dart';\nclass X {}\n",
    }, false),
    _Case('non-dart forwarding source', {
      'days/core/a.dart': "import 'bridge.inc';\n",
      'days/core/bridge.inc': "export 'package:openstrap_edge/haptics/haptics.dart';\n",
      'haptics/haptics.dart': 'class H {}\n',
    }, true, allowUnsupported: true),
    for (final conditional in [false, true])
      _Case('owner export into forbidden main conditional=$conditional', {
        'days/oracle.dart': "import 'package:openstrap_edge/store/store.dart';\n",
        'store/store.dart': conditional
            ? "export 'package:openstrap_edge/store/core/ok.dart' if (dart.library.io) 'package:openstrap_edge/data/oracle.dart';\n"
            : "export 'package:openstrap_edge/data/oracle.dart';\n",
        if (conditional) 'store/core/ok.dart': 'class Ok {}\n',
        'data/oracle.dart': 'class D {}\n',
      }, true, rule: conditional ? 'conditional' : null),
    _Case('owner public exports same-module private', {
      'days/oracle.dart': "import 'package:openstrap_edge/store/store.dart';\n",
      'store/store.dart': "export 'private.dart';\n",
      'store/private.dart': 'class Private {}\n',
    }, false),
  ]) {
    test(c.name, () => _check(c));
  }

  test('baseline shrinks, additions and revived pairs are rejected', () async {
    const from = 'lib/data/a.dart';
    const to = 'lib/compute/b.dart';
    Map<String, Object> inventory({bool active = false, bool retired = false,
        bool typed = false}) => {
      'base': 'anchor-id',
      'edges': active ? {from: [to]} : <String, Object>{},
      if (retired) 'retired': [{'from': from, 'to': to}],
      if (typed) 'directives': [
        {'from': from, 'to': to, 'kind': 'import'}
      ],
    };
    Future<void> run(String name, String? directive,
        Map<String, Object> baseline, Map<String, Object> pinned,
        {required bool violation, String? rule}) async {
      final root = await Directory.systemTemp.createTemp('border-ratchet-');
      try {
        final lib = Directory('${root.path}/lib')..createSync();
        for (final path in [from, to]) {
          final file = File('${root.path}/$path');
          file.parent.createSync(recursive: true);
          file.writeAsStringSync(path == from && directive != null
              ? "$directive 'package:openstrap_edge/compute/b.dart';\n"
              : 'class Leaf {}\n');
        }
        final baseFile = File('${root.path}/baseline.json')
          ..writeAsStringSync(jsonEncode(baseline));
        final pinnedFile = File('${root.path}/pinned.json')
          ..writeAsStringSync(jsonEncode(pinned));
        final result = await _runCli([
          '--lib', lib.path,
          '--baseline', baseFile.path, '--pinned', pinnedFile.path, '--json',
        ]);
        final actual = _lastJson(result.stdout as String);
        final violations = actual is Map && actual['violations'] is List
            ? actual['violations'] as List : const [];
        final matches = result.exitCode == (violation ? 1 : 0) &&
            (violations.isNotEmpty == violation) &&
            (rule == null || violations.any((v) => v is Map && v['rule'] == rule));
        expect(matches, isTrue, reason: 'seed=$_seed case=$name\n'
            'tree=$from: $directive -> $to\nbaseline=$baseline\npinned=$pinned\n'
            'expected violation=$violation rule=$rule; actual=$actual '
            'exit=${result.exitCode} stderr=${result.stderr}');
      } finally {
        await root.delete(recursive: true);
      }
    }
    await run('new edge', 'import', inventory(), inventory(), violation: true);
    await run('removed edge', null, inventory(), inventory(active: true), violation: false);
    await run('stale active credit', null, inventory(active: true),
        inventory(active: true), violation: true);
    await run('added baseline and code', 'import', inventory(active: true),
        inventory(), violation: true, rule: 'baseline-addition');
    await run('retired pair revived', 'import', inventory(active: true),
        inventory(active: true, retired: true), violation: true);
    for (final kind in ['export', 'part']) {
      await run('typed import does not credit $kind', kind, inventory(active: true),
          inventory(active: true, typed: true), violation: true);
    }
  }, timeout: const Timeout(Duration(minutes: 5)));
}
