import 'dart:collection';
import 'package:collection/collection.dart';
import 'package:path/path.dart' as p;

import 'main_entries.dart';
export 'main_entries.dart' show mainLeaves, mainLeafImports;

const modules = {
  'store',
  'permits',
  'band',
  'haptics',
  'journal',
  'days',
  'gestures',
  'alarms',
};
const later = {'wake', 'nightstand', 'companion', 'lab'};
const ownerImports = {
  'store': {'data'},
  'permits': <String>{},
  'band': {'store', 'ble', 'data', 'platform'},
  'haptics': {'band'},
  'journal': {'store', 'data'},
  'days': {'store', 'notify'},
  'gestures': {'band', 'haptics', 'journal', 'store', 'platform'},
  'alarms': {'store', 'band', 'haptics', 'days', 'notify', 'platform'},
};
const coreMain = {'lib/data/day_label.dart', 'lib/sync/sync_policy.dart'};

/// The one re-export a core helper may make. Its shown names are pinned by
/// test/guards/sync_policy_export_test.dart.
const policyExport = (
  'lib/sync/sync_policy.dart',
  'lib/band/core/link_policy.dart',
);
const mainOwnerUsers = {'lib/app_owners.dart': 'D0', 'lib/main.dart': 'D0'};
const assembly = 'lib/app_owners.dart';
const boardFile = 'lib/band/core/band_board.dart';
const hookFiles = {'lib/days/core/transaction_hooks.dart'};

// Owners need gen-l10n's base and per-language translations. The same
// directory also holds presentation controllers that belong to the app.
final _generatedTranslations = RegExp(
  r'^lib/l10n/app_localizations(?:_[a-z]{2,3})?\.dart$',
);

/// All directives, conditional arms and inventory targets use this resolver.
String resolveTarget(String from, String spelling) {
  final base = Uri.parse('package:openstrap_edge/${from.substring(4)}');
  final uri = base.resolveUri(Uri.parse(spelling)).normalizePath();
  final path = p.posix.normalize(uri.pathSegments.join('/'));
  if (uri.scheme == 'package' && path.startsWith('openstrap_edge/')) {
    return p.posix.normalize('lib/${path.substring('openstrap_edge/'.length)}');
  }
  return '${uri.scheme}:$path';
}

String normalizeSource(String source) =>
    p.posix.normalize(source.replaceAll(String.fromCharCode(92), '/'));

class Area {
  Area(this.path);
  final String path;
  bool get local => path.startsWith('lib/');
  String get folder => !local
      ? ''
      : path.split('/').length == 2
      ? 'lib'
      : path.split('/')[1];
  bool get module => local && modules.contains(folder);
  bool get core =>
      module && (folder == 'permits' || path.startsWith('lib/$folder/core/'));
  bool get owner => module && !core;
  bool get main => local && !module;
  String get rule => module
      ? folder
      : path == assembly
      ? 'app_owners'
      : later.contains(folder)
      ? 'later'
      : folder == 'state'
      ? 'state'
      : folder == 'notify'
      ? 'notify'
      : 'main';
}

class BorderEdge {
  BorderEdge(
    this.from,
    this.to,
    this.kind, {
    this.shown = const {},
    this.hidden = const {},
    this.hasShow = false,
    this.symbols,
    this.importOffset,
    this.conditionalAlternative = false,
    this.conditional = false,
    this.resolved = true,
    this.unsupported = false,
  });
  final String from, to, kind;
  final Set<String> shown, hidden;
  final bool hasShow, resolved, unsupported;
  // Canonical identities for matching names along export routes. The gate
  // supplies base elements. The optional syntax check uses spellings.
  final Map<String, Object>? symbols;
  final int? importOffset;
  late final Set<Object>? visible = symbols?.values.toSet();
  final bool conditionalAlternative, conditional;
  String get pair => '$from -> $to';
  String get key => '$kind:$pair';
  bool get isPolicyExport =>
      kind == 'export' &&
      (from, to) == policyExport &&
      hasShow &&
      !conditional &&
      !conditionalAlternative;
  bool get narrowSql =>
      hasShow &&
      hidden.isEmpty &&
      shown.isNotEmpty &&
      shown.difference({'Transaction', 'Database'}).isEmpty;
}

class SourceFile {
  SourceFile.resolved(this.path, this.edges, {this.boardErrors = const []});
  final String path;
  String? libraryPath;
  final ownerModules = <String>{};
  final typeModules = <String>{};
  final importModules = <String, Set<String>>{};
  final List<BorderEdge> edges;
  final List<String> boardErrors;
}

class BorderViolation {
  BorderViolation(this.rule, this.from, this.to, this.via, this.reason);
  final String rule, from, to, reason;
  final List<String> via;
  Map<String, Object> toJson() => {
    'rule': rule,
    'from': from,
    'to': to,
    'via': via,
  };
  String get text => '$reason: ${via.join(' -> ')}';
  String get key => '$rule:$from:$to:$reason';
}

/// The immutable pin records directive kind as well as the legacy pair.
class BorderPin {
  BorderPin(this.pairs, {Set<String>? directives, this.retired = const {}})
    : directives = directives ?? {for (final pair in pairs) 'import:$pair'};
  final Set<String> pairs, directives, retired;
}

bool _ordinaryMain(String path) {
  final area = Area(path);
  return area.main &&
      path != assembly &&
      !coreMain.contains(path) &&
      !later.contains(area.folder);
}

class _WalkStep {
  _WalkStep(
    this.edge,
    this.via,
    this.legacy,
    this.api,
    this.prefix,
    this.filtered,
  );
  final RoutePrefix? prefix;
  final BorderEdge edge;
  final List<String> via;
  final bool legacy, api, filtered;
}

class BorderEngine {
  BorderEngine.resolved(
    this.files, {
    this.baseline = const {},
    this.typeBaseline = const {},
    BorderPin? pin,
    List<MainEntry> entries = exactMainEntries,
  }) : policy = EntryPolicy(entries, _ordinaryMain),
       pin = pin ?? BorderPin({});
  final Map<String, SourceFile> files;
  final Set<String> baseline, typeBaseline;
  final BorderPin pin;
  final EntryPolicy policy;
  final _errors = <String, BorderViolation>{};
  void reject(
    String rule,
    String from,
    String to,
    List<String> via,
    String reason,
  ) {
    final value = BorderViolation(rule, from, to, via, reason);
    _errors.putIfAbsent(value.key, () => value);
  }

  bool legacy(BorderEdge e) =>
      baseline.contains(e.pair) &&
      pin.pairs.contains(e.pair) &&
      !pin.retired.contains(e.pair) &&
      pin.directives.contains(e.key);
  bool storage(String target) =>
      target.startsWith('package:shared_preferences/') ||
      target.startsWith('package:sqflite/') ||
      target.startsWith('package:sqflite_common');
  bool sqlTypes(BorderEdge edge) =>
      edge.to == 'package:sqflite/sqflite.dart' && edge.narrowSql;

  List<BorderViolation> check() {
    _checkClosed();
    for (final pair
        in baseline
            .difference(pin.pairs)
            .union(baseline.intersection(pin.retired))) {
      final parts = pair.split(' -> ');
      reject(
        'baseline-addition',
        parts.first,
        parts.last,
        parts,
        'unverified or retired legacy edge',
      );
    }
    final actual = {
      for (final file in files.values)
        for (final edge in file.edges)
          if (edge.kind != 'use' && edge.resolved) edge.pair,
    };
    final actualTypes = {
      for (final f in files.values)
        for (final m in f.typeModules)
          '${f.libraryPath ?? f.path} -> lib/$m/$m.dart',
    };
    for (final pair
        in baseline
            .difference(typeBaseline)
            .difference(actual)
            .union(typeBaseline.difference(actualTypes))) {
      final parts = pair.split(' -> ');
      reject(
        'baseline-addition',
        parts.first,
        parts.last,
        parts,
        'active credit has no live resolved edge',
      );
    }
    for (final file in files.values) {
      _board(file);
      _walk(file);
    }
    final conditionalFiles = <String, List<BorderEdge>>{
      for (final f in files.values)
        if (f.edges.any((e) => e.conditional))
          f.path: f.edges.where((e) => e.conditional).toList(),
    };
    for (final origin in files.keys) {
      final queue = <List<String>>[
        [origin],
      ];
      final seen = <String>{};
      while (queue.isNotEmpty) {
        final path = queue.removeLast();
        final current = path.last;
        if (!seen.add(current)) continue;
        for (final edge in conditionalFiles[current] ?? <BorderEdge>[]) {
          reject(
            'conditional',
            origin,
            edge.to,
            [...path, edge.to],
            'conditional directives require a future plan change',
          );
        }
        for (final edge in files[current]?.edges ?? <BorderEdge>[]) {
          if (edge.kind == 'import' ||
              edge.kind == 'export' ||
              edge.kind == 'part') {
            if (files.containsKey(edge.to)) queue.add([...path, edge.to]);
          }
        }
      }
    }
    final units = <String, List<SourceFile>>{};
    for (final file in files.values) {
      units.putIfAbsent(file.libraryPath ?? file.path, () => []).add(file);
    }
    for (final group in units.entries) {
      final source = Area(group.key);
      final owners = {for (final file in group.value) ...file.ownerModules};
      for (final owner in owners) {
        final forbidden =
            source.core ||
            source.main && !mainOwnerUsers.containsKey(group.key) ||
            source.owner &&
                source.folder != owner &&
                !(ownerImports[source.folder]?.contains(owner) ?? false);
        bool credit(String pair, String kind) =>
            baseline.contains(pair) &&
            pin.pairs.contains(pair) &&
            !pin.retired.contains(pair) &&
            pin.directives.contains('$kind:$pair');
        final uncreditedType = group.value.any(
          (f) =>
              f.typeModules.contains(owner) &&
              !(credit('${group.key} -> lib/$owner/$owner.dart', 'use') ||
                  credit('${group.key} -> lib/$owner/$owner.dart', 'import')),
        );
        final uncreditedImport = group.value.any(
          (f) => (f.importModules[owner] ?? <String>{}).any(
            (p) =>
                Area(p.split(' -> ').last).folder != owner ||
                !credit(p, 'import'),
          ),
        );
        if (!forbidden || (!uncreditedType && !uncreditedImport)) continue;
        final rule = source.main ? 'owner-visibility' : source.rule;
        final target = 'lib/$owner/$owner.dart';
        reject(rule, group.key, target, [
          group.key,
          target,
        ], 'library uses owner module $owner');
        for (final part in group.value) {
          if (part.path != group.key && part.ownerModules.contains(owner)) {
            reject(rule, part.path, target, [
              group.key,
              part.path,
              target,
            ], 'library uses owner module $owner');
          }
        }
      }
    }
    return _errors.values.toList()..sort((a, b) => a.key.compareTo(b.key));
  }

  void _board(SourceFile file) {
    for (final reason in file.boardErrors) {
      reject('band', file.path, boardFile, [file.path, boardFile], reason);
    }
  }

  // Private imports stop API propagation, but a closed dependency set must
  // still check every local hop, even in folders without a full walk.
  void _checkClosed() {
    for (final entry in policy.closed.entries) {
      final root = entry.key, rows = entry.value;
      final seen = {root};
      final pending = Queue<List<String>>()..add([root]);
      while (pending.isNotEmpty) {
        final via = pending.removeFirst();
        final member = via.last;
        for (final edge in files[member]?.edges ?? <BorderEdge>[]) {
          if (!Area(edge.to).local) continue;
          if (!edge.resolved ||
              edge.unsupported ||
              !files.containsKey(edge.to) ||
              !rows[member]!.contains((edge.kind, edge.to))) {
            reject(Area(root).rule, root, edge.to, [
              ...via,
              edge.to,
            ], 'undeclared ${edge.kind} from $member');
          } else if (rows.containsKey(edge.to) && seen.add(edge.to)) {
            pending.add([...via, edge.to]);
          }
        }
      }
    }
  }

  RoutePrefix? _advance(RoutePrefix? prefix, BorderEdge edge) =>
      edge.resolved && !edge.unsupported
      ? prefix?.next((edge.from, edge.kind, edge.to))
      : null;

  /// One walk carries both dependency reach and exported API visibility.
  /// Full dependency reach is required only for cores/data/BLE/compute; API
  /// forwarding always follows exports and preserves the first entry boundary.
  void _walk(SourceFile origin) {
    final source = Area(origin.path);
    final full =
        source.core || {'data', 'ble', 'compute'}.contains(source.folder);
    final queue = Queue<_WalkStep>();
    for (final edge in origin.edges) {
      queue.add(
        _WalkStep(
          edge,
          [origin.path, edge.to],
          legacy(edge),
          true,
          _advance(policy.routes, edge),
          edge.hasShow || edge.hidden.isNotEmpty,
        ),
      );
    }
    final seen =
        <(String, bool, bool, bool, RoutePrefix?), List<Set<Object>?>>{};
    while (queue.isNotEmpty) {
      final step = queue.removeFirst(), edge = step.edge;
      final target = Area(edge.to), parent = Area(edge.from);
      final direct = step.via.length == 2;
      final route = step.via;
      void fail(String reason, {String? rule}) =>
          reject(rule ?? source.rule, origin.path, edge.to, route, reason);

      if (edge.unsupported) {
        fail(
          'file URI, symlink or noncanonical source',
          rule: 'unsupported-source',
        );
      }
      if (!edge.resolved) fail('unresolvable local URI');
      if (direct &&
          edge.to == assembly &&
          !{
            'lib/main.dart',
            'lib/sync/background_sync.dart',
          }.contains(origin.path)) {
        fail('unlisted startup assembly');
      }
      if (direct &&
          mainLeaves.contains(origin.path) &&
          target.local &&
          !policy.allowsSignedDependency(origin.path, edge.kind, edge.to)) {
        fail('signed leaf reaches app');
      }
      if (direct &&
          coreMain.contains(origin.path) &&
          target.local &&
          !edge.isPolicyExport) {
        fail('core helper imports app');
      }

      if (source.core) {
        if (target.local && !target.core && !coreMain.contains(edge.to)) {
          fail(direct ? 'core reaches non-core' : 'core detour');
        }
        if (edge.to.startsWith('package:') &&
            !edge.to.startsWith('package:clock/') &&
            !sqlTypes(edge)) {
          fail(
            edge.to.startsWith('package:sqflite/')
                ? 'core sqflite import must show only Transaction/Database'
                : 'core package',
          );
        }
      }
      if (step.api &&
          source.main &&
          origin.path != assembly &&
          hookFiles.contains(edge.to)) {
        fail('main reaches hook implementation');
      }
      if (target.owner &&
          parent.folder != target.folder &&
          edge.from != assembly &&
          edge.to != 'lib/${target.folder}/${target.folder}.dart' &&
          !legacy(edge)) {
        fail('private owner', rule: 'owner-visibility');
      }
      if (step.api &&
          storage(edge.to) &&
          source.module &&
          source.folder != 'store' &&
          !step.legacy &&
          !(source.core && sqlTypes(edge))) {
        fail('storage API exposure outside store');
      }
      if (source.owner &&
          step.api &&
          target.local &&
          source.folder != target.folder &&
          !target.core &&
          !coreMain.contains(edge.to) &&
          !_generatedTranslations.hasMatch(edge.to) &&
          edge.to != 'lib/sync/file_log.dart' &&
          !(ownerImports[source.folder]?.contains(target.folder) ?? false) &&
          !legacy(edge)) {
        fail('owner module border');
      }
      if (source.module && later.contains(target.folder)) {
        fail('foundation reaches later module');
      }
      // A signed target can replace only the ordinary cross-folder check.
      // Same-folder and pinned callers still need the exact grant.
      if (source.main && step.api && policy.closed.containsKey(edge.to)) {
        final allowed = direct
            ? edge.resolved &&
                  !edge.unsupported &&
                  policy.allowsDirect((origin.path, edge.kind, edge.to))
            : step.prefix?.terminal == true;
        if (!allowed) {
          fail(
            direct
                ? 'undeclared main entry ${edge.kind}'
                : 'undeclared visible main entry route',
          );
        }
      } else if (source.main &&
          target.main &&
          source.folder != target.folder &&
          origin.path != assembly &&
          edge.to != assembly &&
          !coreMain.contains(edge.to) &&
          !mainLeaves.contains(edge.to) &&
          (direct ? !legacy(edge) : step.api && !step.legacy)) {
        fail('new main cross-folder edge');
      }
      // Preserve U00's structural dependency closure for data/BLE/compute.
      if (full && !source.core && target.owner && !step.legacy) {
        fail('main owner detour');
      }
      if (source.folder == 'sync' && direct && target.owner && !legacy(edge)) {
        fail('sync imports owner');
      }
      final states = seen.putIfAbsent((
        edge.to,
        step.legacy,
        step.api,
        step.filtered,
        step.prefix,
      ), () => []);
      if (states.any(
        (state) => const SetEquality<Object>().equals(state, edge.visible),
      )) {
        continue;
      }
      states.add(edge.visible);
      for (final next in files[edge.to]?.edges ?? <BorderEdge>[]) {
        var api = step.api && next.kind == 'export';
        final symbols = edge.symbols == null
            ? next.symbols
            : next.symbols == null
            ? edge.symbols
            : <String, Object>{
                for (final entry in next.symbols!.entries)
                  if (edge.symbols![entry.key] == entry.value ||
                      next.conditionalAlternative &&
                          edge.symbols!.containsKey(entry.key))
                    entry.key: entry.value,
              };
        // An unfiltered hop in a barrel cycle must not undo an earlier
        // show/hide when a later export has no visible names left.
        final filtered =
            step.filtered || next.hasShow || next.hidden.isNotEmpty;
        if (api && symbols != null && symbols.isEmpty && filtered) {
          api = false;
        }
        if (full || api) {
          queue.add(
            _WalkStep(
              BorderEdge(
                next.from,
                next.to,
                next.kind,
                shown: next.shown,
                hidden: next.hidden,
                hasShow: next.hasShow,
                symbols: api ? symbols : null,
                conditionalAlternative: next.conditionalAlternative,
                resolved: next.resolved,
                unsupported: next.unsupported,
              ),
              [...route, next.to],
              step.legacy && legacy(next),
              api,
              api ? _advance(step.prefix, next) : null,
              filtered,
            ),
          );
        }
      }
    }
  }
}
