typedef Directive = (String from, String kind, String to);
typedef Dependency = (String kind, String target);

final class ExactCallers {
  const ExactCallers({required this.direct, this.visibleRoutes = const []});
  final Set<(String source, String kind)> direct;
  final List<List<Directive>> visibleRoutes;
}

final class ClosedLocal {
  const ClosedLocal(this.rows);
  final Map<String, Set<Dependency>> rows;
}

final class MainEntry {
  const MainEntry({
    required this.path,
    required this.decision,
    required this.callers,
    required this.dependencies,
  });
  final String path, decision;
  final ExactCallers callers;
  final ClosedLocal dependencies;
}

// Only the pre-T1 decisions allow arbitrary main callers, forwarding and
// references between these leaves. Private imports stop at the first hop.
const _signed = <String, ({String decision, Set<String> imports})>{
  'lib/models/derivation_identity.dart': (
    decision: 'historical identity',
    imports: {},
  ),
  'lib/platform/prefs.dart': (decision: 'U26', imports: {}),
  'lib/platform/vitals_only.dart': (decision: 'U26', imports: {}),
  'lib/l10n/clock_format.dart': (decision: 'U27-L10N-ADMISSION', imports: {}),
  'lib/l10n/locale_controller.dart': (
    decision: 'U27-L10N-ADMISSION',
    imports: {'lib/l10n/app_localizations.dart'},
  ),
  'lib/data/transfer_types.dart': (decision: 'U37', imports: {}),
  'lib/data/transfer_container.dart': (
    decision: 'U37-TRANSFER-ADMISSION',
    imports: {'lib/data/disk_space.dart', 'lib/data/storage_operation.dart'},
  ),
  'lib/data/csv_parser.dart': (decision: 'U37', imports: {}),
  'lib/platform/coach_defaults.dart': (decision: 'U37', imports: {}),
};

final mainLeaves = Set<String>.unmodifiable(_signed.keys);
final mainLeafImports = Map<String, Set<String>>.unmodifiable({
  for (final entry in _signed.entries)
    if (entry.value.imports.isNotEmpty) entry.key: entry.value.imports,
});

// New decisions must enumerate their main callers and the complete private
// graph. Owner modules are not checked here: ownerImports and the l10n
// exemption in engine.dart decide which of them may reach an entry.
const exactMainEntries = <MainEntry>[];

/// Each prefix gives the walk a finite state even in an export cycle.
/// A null prefix means that no approved route can extend this path.
final class RoutePrefix {
  final _children = <Directive, RoutePrefix>{};
  bool _terminal = false;
  bool get terminal => _terminal;
  RoutePrefix? next(Directive edge) => _children[edge];
}

final class EntryPolicy {
  EntryPolicy(List<MainEntry> entries, bool Function(String) ordinaryMain) {
    final public = {...mainLeaves};
    final historicalPrivate = mainLeafImports.values
        .expand((paths) => paths)
        .toSet();
    for (final entry in entries) {
      _validatePath(entry.path, entry.path, ordinaryMain);
      if (entry.decision.trim().isEmpty ||
          !public.add(entry.path) ||
          historicalPrivate.contains(entry.path)) {
        throw ArgumentError(
          'Missing decision or conflicting entry ${entry.path}',
        );
      }
    }
    for (final entry in entries) {
      final root = entry.path;
      void validate(String path) => _validatePath(root, path, ordinaryMain);
      for (final (from, kind) in entry.callers.direct) {
        validate(from);
        if (!_kind(kind)) throw ArgumentError('$root: $from $kind $root');
        _direct.add((from, kind, root));
      }
      for (final route in entry.callers.visibleRoutes) {
        if (route.length < 2 ||
            route.last.$3 != root ||
            !entry.callers.direct.contains((route.last.$1, 'export'))) {
          throw ArgumentError('$root: invalid forwarding route $route');
        }
        var prefix = routes;
        String? previous;
        for (final edge in route) {
          final (from, kind, to) = edge;
          validate(from);
          validate(to);
          if (!_kind(kind) ||
              previous != null && (previous != from || kind != 'export')) {
            throw ArgumentError('$root: invalid hop $edge in $route');
          }
          prefix = prefix._children.putIfAbsent(edge, RoutePrefix.new);
          previous = to;
        }
        if (prefix.terminal) {
          throw ArgumentError('$root: duplicate route $route');
        }
        prefix._terminal = true;
      }

      final rows = entry.dependencies.rows;
      final reached = <String>{};
      final pending = [root];
      while (pending.isNotEmpty) {
        final from = pending.removeLast();
        if (!reached.add(from)) continue;
        final outgoing = rows[from];
        if (outgoing == null) throw ArgumentError('$root: missing row $from');
        for (final (kind, to) in outgoing) {
          validate(to);
          if (!_kind(kind) ||
              !public.contains(to) &&
                  (kind != 'import' || !rows.containsKey(to))) {
            throw ArgumentError('$root: invalid dependency $from $kind $to');
          }
          if (!public.contains(to)) pending.add(to);
        }
      }
      final extra = rows.keys.toSet().difference(reached);
      if (extra.isNotEmpty) {
        throw ArgumentError('$root: unreachable or public members $extra');
      }
    }
    closed = Map.unmodifiable({
      for (final entry in entries)
        entry.path: Map<String, Set<Dependency>>.unmodifiable({
          for (final row in entry.dependencies.rows.entries)
            row.key: Set<Dependency>.unmodifiable(row.value),
        }),
    });
  }

  static final _path = RegExp(
    r'^lib/(?:[a-zA-Z0-9_-]+/)*(?:[a-zA-Z0-9_-]+\.)+dart$',
  );
  static void _validatePath(
    String root,
    String path,
    bool Function(String) ordinaryMain,
  ) {
    if (!_path.hasMatch(path) || !ordinaryMain(path)) {
      throw ArgumentError('$root: invalid main library $path');
    }
  }

  static bool _kind(String kind) => kind == 'import' || kind == 'export';

  final routes = RoutePrefix();
  final _direct = <Directive>{};
  late final Map<String, Map<String, Set<Dependency>>> closed;
  bool allowsDirect(Directive edge) => _direct.contains(edge);

  bool allowsSignedDependency(String from, String kind, String to) =>
      mainLeaves.contains(to) ||
      kind == 'import' && (_signed[from]?.imports.contains(to) ?? false);
}
