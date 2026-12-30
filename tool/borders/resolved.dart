// Analyzer owns URI resolution, library membership, namespaces and references.
// Policy consumes this graph; it never infers a constructor from written names.
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' show min;
import 'package:analyzer/src/dart/analysis/analysis_context_collection.dart'
    show AnalysisContextCollectionImpl;
import 'package:analyzer/src/dart/analysis/byte_store.dart'
    show MemoryByteStore;
import 'package:analyzer/src/dart/analysis/file_byte_store.dart'
    show FileByteStore;
import 'package:analyzer/dart/analysis/results.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/dart/element/type.dart';
import 'package:analyzer/file_system/overlay_file_system.dart';
// Analyzer 10 exposes namespace construction through these versioned adapters.
import 'package:analyzer/src/dart/element/element.dart' show LibraryElementImpl;
import 'package:analyzer/src/dart/resolver/scope.dart' show NamespaceBuilder;
import 'package:analyzer/file_system/physical_file_system.dart';
import 'package:path/path.dart' as p;
import 'engine.dart';
import 'summary_store.dart';

String? _sdk() {
  final candidates = [
    Platform.resolvedExecutable,
    for (final dir in (Platform.environment['PATH'] ?? '').split(
      Platform.pathSeparator == '/' ? ':' : ';',
    ))
      p.join(dir, 'dart'),
  ];
  for (final candidate in candidates) {
    if (!File(candidate).existsSync()) {
      continue;
    }
    var dir = File(candidate).resolveSymbolicLinksSync();
    while (true) {
      if (File(p.join(dir, 'lib', 'core', 'core.dart')).existsSync()) {
        return dir;
      }
      final sdk = p.join(dir, 'bin', 'cache', 'dart-sdk');
      if (Directory(sdk).existsSync()) return sdk;
      final parent = p.dirname(dir);
      if (parent == dir) break;
      dir = parent;
    }
  }
  return null;
}

/// Give isolated --lib trees the running tool's dependencies, while mapping
/// openstrap_edge to that tree. Overlays leave every supplied fixture untouched.
OverlayResourceProvider _resources(String lib) {
  final resources = OverlayResourceProvider(PhysicalResourceProvider.INSTANCE);
  final root = p.dirname(lib);
  final configPath = p.join(root, '.dart_tool', 'package_config.json');
  if (File(configPath).existsSync()) {
    final config = File(configPath);
    final data = jsonDecode(config.readAsStringSync()) as Map<String, dynamic>;
    final own = (data['packages'] as List)
        .cast<Map<String, dynamic>>()
        .where((e) => e['name'] == 'openstrap_edge')
        .firstOrNull;
    if (own != null &&
        p.normalize(
              config.uri
                  .resolve(own['rootUri'] as String)
                  .resolve(own['packageUri'] as String? ?? '')
                  .toFilePath(),
            ) ==
            lib) {
      return resources;
    }
  }
  File? config;
  final starts = [
    Directory.current.path,
    if (Platform.script.scheme == 'file')
      p.dirname(Platform.script.toFilePath()),
  ];
  for (final start in starts) {
    var dir = start;
    while (true) {
      final candidate = File(p.join(dir, '.dart_tool', 'package_config.json'));
      if (candidate.existsSync()) {
        config = candidate;
        break;
      }
      final parent = p.dirname(dir);
      if (parent == dir) break;
      dir = parent;
    }
    if (config != null) break;
  }
  if (config == null) {
    throw const FileSystemException('tool package configuration unavailable');
  }
  final data = jsonDecode(config.readAsStringSync()) as Map<String, dynamic>;
  for (final item in data['packages'] as List) {
    final entry = item as Map<String, dynamic>;
    if (entry['name'] == 'openstrap_edge') {
      entry['packageUri'] = '${p.basename(lib)}/';
    }
    entry['rootUri'] = entry['name'] == 'openstrap_edge'
        ? Uri.directory(root).toString()
        : config.uri.resolve(entry['rootUri'] as String).toString();
  }
  resources.setOverlay(
    configPath,
    content: jsonEncode(data),
    modificationStamp: 1,
  );
  resources.setOverlay(
    p.join(root, 'pubspec.yaml'),
    content: "name: openstrap_edge\nenvironment:\n  sdk: '>=3.11.0 <4.0.0'\n",
    modificationStamp: 1,
  );
  resources.setOverlay(
    p.join(root, 'analysis_options.yaml'),
    content: '{}',
    modificationStamp: 1,
  );
  return resources;
}

typedef _ReadSlot = Object? Function(dynamic node);

class _References extends GeneralizingAstVisitor<void> {
  // Analyzer exposes different reference slots on each concrete node class.
  // Learn that shape once, even when the first value is null. Never cache an
  // element or type across nodes, libraries or analysis sessions.
  static final _slots = <Type, List<_ReadSlot>>{};
  static final _candidates = <_ReadSlot>[
    (node) => node.element,
    (node) => node.readElement,
    (node) => node.writeElement,
    (node) => node.constructorElement,
  ];

  final elements = <Element>{};
  final types = Set<DartType>.identity();
  final activeAliases = <TypeAliasElement>{};
  final constructors = <(AstNode, ConstructorElement)>[];
  void add(Element? value) {
    if (value == null || !elements.add(value.baseElement)) return;
    final element = value.baseElement;
    if (element is VariableElement) type(element.type);
    if (element is ExecutableElement) type(element.type);
    if (element is TypeAliasElement) type(element.aliasedType);
    if (element is TypeParameterElement) type(element.bound);
    if (element is ExtensionTypeElement) type(element.representation.type);
  }

  void type(DartType? value) {
    if (value == null) return;
    final alias = value.alias;
    if (alias != null && activeAliases.add(alias.element)) {
      try {
        add(alias.element);
        for (final arg in alias.typeArguments) {
          type(arg);
        }
      } finally {
        activeAliases.remove(alias.element);
      }
    }
    if (!types.add(value)) return;
    if (value is InterfaceType) {
      add(value.element);
      for (final arg in value.typeArguments) {
        type(arg);
      }
      for (final parameter in value.element.typeParameters) {
        type(parameter.bound);
      }
    } else if (value is FunctionType) {
      type(value.returnType);
      for (final p in value.formalParameters) {
        type(p.type);
      }
      for (final p in value.typeParameters) {
        type(p.bound);
      }
    } else if (value is TypeParameterType) {
      add(value.element);
      type(value.element.bound);
    } else if (value is RecordType) {
      for (final f in value.positionalFields) {
        type(f.type);
      }
      for (final f in value.namedFields) {
        type(f.type);
      }
    }
  }

  @override
  void visitNode(AstNode node) {
    if (node is Directive) {
      for (final annotation in node.metadata) {
        annotation.accept(this);
      }
      return;
    }
    void protocol(Expression receiver, String name, {bool getter = false}) {
      final staticType = receiver.staticType;
      if (staticType is InterfaceType) {
        final library = staticType.element.library;
        add(
          getter
              ? staticType.lookUpGetter(name, library)
              : staticType.lookUpMethod(name, library),
        );
      }
    }

    if (node is ForEachParts) {
      final parent = node.parent;
      final awaited =
          parent is ForStatement && parent.awaitKeyword != null ||
          parent is ForElement && parent.awaitKeyword != null;
      protocol(
        (node as dynamic).iterable as Expression,
        awaited ? 'listen' : 'iterator',
        getter: !awaited,
      );
    }
    if (node is SpreadElement) {
      final parent = node.parent;
      final map = parent is SetOrMapLiteral && parent.isMap;
      protocol(node.expression, map ? 'forEach' : 'iterator', getter: !map);
    }
    if (node is InterpolationExpression) {
      protocol(node.expression, 'toString');
    }
    if (node is AwaitExpression) {
      protocol(node.expression, 'then');
    }
    if (node is FunctionExpressionInvocation) {
      protocol(node.function, 'call');
    }
    if (node is ImplicitCallReference) {
      protocol(node.expression, 'call');
    }
    if (node is BinaryExpression) {
      protocol(node.leftOperand, node.operator.lexeme);
    }
    if (node is PrefixExpression) {
      protocol(
        node.operand,
        node.operator.lexeme == '-' ? 'unary-' : node.operator.lexeme,
      );
    }
    if (node is IndexExpression) {
      protocol(node.realTarget, '[]');
    }
    if (node is Expression) type(node.staticType);
    if (node is NamedType) type(node.type);
    final slots = _slots[node.runtimeType];
    final found = slots ?? <_ReadSlot>[];
    for (final read in slots ?? _candidates) {
      try {
        final value = read(node);
        if (slots == null) found.add(read);
        if (value is Element) add(value);
      } on NoSuchMethodError {
        // No reference slot on this node kind.
      }
    }
    _slots[node.runtimeType] ??= found;
    super.visitNode(node);
  }

  @override
  void visitConstructorName(ConstructorName node) {
    final element = node.element;
    if (element != null) {
      constructors.add((node, element));
      add(element);
    }
    super.visitConstructorName(node);
  }

  @override
  void visitDotShorthandConstructorInvocation(
    DotShorthandConstructorInvocation node,
  ) {
    final element = node.element;
    if (element != null) {
      constructors.add((node, element));
      add(element);
    }
    super.visitDotShorthandConstructorInvocation(node);
  }
}

/// One check can reuse analyzer-keyed summaries of the SDK, dependencies and
/// unchanged inputs. Each root still gets a separate session and elements.
class ResolutionCache {
  ResolutionCache() : _bytes = MemoryByteStore();

  // Use only a persistent directory controlled by this user, outside the
  // checkout. Analyzer validates its own versioned, content-derived keys.
  // Never store border decisions, Git history or resolved objects here.
  factory ResolutionCache.forCheck(String worker, {ResolutionCache? seed}) {
    final path = Platform.environment['BORDER_ANALYZER_CACHE'];
    if (path == null || path.isEmpty) return seed ?? ResolutionCache();
    // A checkout that predates SummaryStore reads raw analyzer records.
    // Never overwrite those with the key-bound format, even on rollback.
    final directory = Directory(p.join(path, 'bound-v1'))
      ..createSync(recursive: true);
    final store = SummaryStore(
      FileByteStore(directory.path, tempNameSuffix: worker),
    );
    if (seed != null) store.map.addAll(seed._bytes.map);
    return ResolutionCache._(store);
  }

  ResolutionCache._(this._bytes);
  final MemoryByteStore _bytes;

  // Only send a snapshot of analyzer summaries. A FileByteStore can have
  // pending writes, so it must never be captured by an isolate closure.
  ResolutionCache get seed => _bytes is SummaryStore
      ? ResolutionCache._(MemoryByteStore()..map.addAll(_bytes.map))
      : this;
}

// Namespace comparisons require identical Element objects. Keep directives in
// one session and send only library requests and analyzer bytes to workers.
// A part always travels with its declaring library.
typedef _Library = ({String path, String uri, int size});
typedef _Body = ({Set<String> owners, List<String> errors});
typedef _Results = Map<(String, String), _Body>;

class _Paths {
  _Paths(this.lib);
  final String lib;
  final localPaths = <String, String>{};
  String local(String path) => localPaths[path] ??= normalizeSource(
    'lib/${p.relative(path, from: lib)}',
  );
  String elementPath(Element element) => local(
    (element is LibraryElement ? element : element.library!)
        .firstFragment
        .source
        .fullName,
  );
}

_Body _inspect(
  CompilationUnit unit,
  LibraryElement library,
  String from,
  _Paths paths,
) {
  final references = _References();
  unit.accept(references);
  final owners = <String>{};
  for (final element in references.elements) {
    final owner = element.library;
    if (owner != null) {
      final area = Area(paths.elementPath(owner));
      if (area.owner) owners.add(area.folder);
    }
  }
  final boardErrors = <String>[];
  Expression? allowed;
  ConstructorElement? board;
  final boardLibrary = library;
  if (paths.local(boardLibrary.firstFragment.source.fullName) == boardFile) {
    final clazz = boardLibrary.getClass('BandBoard');
    board = clazz?.getNamedConstructor('_');
    if (from == boardFile) {
      final globals = unit.declarations
          .whereType<TopLevelVariableDeclaration>()
          .expand((d) => d.variables.variables)
          .where((v) => v.name.lexeme == 'bandBoard')
          .toList();
      if (globals.length == 1 &&
          board != null &&
          globals.single.initializer is InstanceCreationExpression &&
          (globals.single.initializer as InstanceCreationExpression)
                  .constructorName
                  .element
                  ?.baseElement ==
              board.baseElement) {
        allowed = globals.single.initializer;
      } else {
        boardErrors.add('canonical board must be constructed exactly once');
      }
    }
  }
  for (final (node, constructor) in references.constructors) {
    final declaring = constructor.baseElement;
    final clazz = declaring.enclosingElement;
    if (clazz is! ClassElement ||
        clazz.name != 'BandBoard' ||
        paths.elementPath(clazz) != boardFile) {
      continue;
    }
    AstNode? ancestor = node;
    while (ancestor != null && !identical(ancestor, allowed)) {
      ancestor = ancestor.parent;
    }
    if (ancestor == null) {
      boardErrors.add('duplicate BandBoard construction');
    }
  }

  return (owners: owners, errors: boardErrors);
}

void _apply(SourceFile file, _Body body) {
  file.ownerModules.addAll(body.owners);
  file.typeModules.addAll(body.owners);
  file.boardErrors.addAll(body.errors);
}

AnalysisContextCollectionImpl _contexts(String lib, ResolutionCache? cache) =>
    AnalysisContextCollectionImpl(
      byteStore: cache?._bytes,
      includedPaths: [lib],
      resourceProvider: _resources(lib),
      sdkPath: _sdk(),
    );

Future<_Results> _batch(
  String lib,
  AnalysisContextCollectionImpl contexts,
  List<_Library> jobs,
) async {
  final paths = _Paths(lib);
  final results = <(String, String), _Body>{};
  for (final job in jobs) {
    final session = contexts.contextFor(job.path).currentSession;
    final element = await session.getUnitElement(job.path);
    if (element is! UnitElementResult ||
        element.fragment.element.uri.toString() != job.uri) {
      throw FileSystemException(
        'library changed during border check',
        job.path,
      );
    }
    final library = element.fragment.element;
    final result = await session.getResolvedLibraryByElement(library);
    if (result is! ResolvedLibraryResult) {
      throw FileSystemException('cannot resolve references: $result', job.path);
    }
    for (final unit in result.units) {
      results[(job.path, unit.path)] = _inspect(
        unit.unit,
        library,
        paths.local(unit.path),
        paths,
      );
    }
  }
  return results;
}

// Keep the closure outside the coordinator so it cannot capture the session.
Future<_Results> _worker(
  String lib,
  ResolutionCache seed,
  List<_Library> jobs,
) => Isolate.run(() async {
  final contexts = _contexts(lib, seed);
  try {
    return await _batch(lib, contexts, jobs);
  } finally {
    await contexts.dispose();
  }
});

Future<_Results> _bodies(
  String lib,
  AnalysisContextCollectionImpl contexts,
  ResolutionCache seed,
  List<_Library> jobs,
  int count,
  void Function(String)? report,
) async {
  // Assign large libraries first, breaking ties by path. The coordinator
  // handles one share itself. Results are applied in discovery order.
  count = min(count, jobs.length);
  final batches = List.generate(count, (_) => <_Library>[]);
  final sizes = List.filled(count, 0);
  jobs.sort(
    (a, b) =>
        a.size == b.size ? a.path.compareTo(b.path) : b.size.compareTo(a.size),
  );
  for (final job in jobs) {
    final index = sizes.indexOf(sizes.reduce(min));
    batches[index].add(job);
    sizes[index] += job.size;
  }
  report?.call('body libraries=${jobs.length} shards=$count');
  final results = await Future.wait([
    for (var i = 1; i < count; i++) _worker(lib, seed, batches[i]),
    _batch(lib, contexts, batches.first),
  ]);
  return {for (final result in results) ...result};
}

Future<Map<String, SourceFile>> resolveDirectory(
  String lib, {
  bool resolveReferences = true,
  ResolutionCache? cache,
  void Function(String)? progress,
  void Function()? onFirstBody,
  int shards = 1,
  void Function(String)? report,
}) async {
  lib = p.normalize(p.absolute(lib));
  cache ??= ResolutionCache();
  final collection = _contexts(lib, cache);
  final jobs = <_Library>[];
  final deferred = <String, (String, String)>{};
  final files = <String, SourceFile>{};
  final queue = <String>[];
  final unitUses = <String, String>{};
  final blocked = <String, String>{};
  final canonical = Directory(lib).resolveSymbolicLinksSync();
  bool safe(String path) {
    if (!File(path).existsSync() && !Directory(path).existsSync()) return false;
    final real = File(path).resolveSymbolicLinksSync();
    return p.isWithin(canonical, real) &&
        p.normalize(real) == p.normalize(path);
  }

  // Discover roots, including links; further sources come from resolved directives
  // irrespective of extension. Do not recursively follow a directory twice.
  final folders = <String>{};
  void discover(Directory directory) {
    if (!folders.add(directory.resolveSymbolicLinksSync())) return;
    for (final entity in directory.listSync(followLinks: false)) {
      if (entity is Link) {
        blocked[entity.path] = 'symlink';
        continue;
      }
      if (entity is Directory) {
        discover(entity);
      } else if (entity is File && entity.path.endsWith('.dart')) {
        queue.add(entity.path);
      }
    }
  }

  discover(Directory(lib));
  final paths = _Paths(lib);
  final local = paths.local;
  final elementPath = paths.elementPath;
  // Body evidence can only come from an owner or the canonical board. Follow
  // analyzer's selected libraries, including external packages, private imports,
  // parts and re-exports. A facade can expose types it never exports by name.
  // Conditional alternatives are still checked separately by directive().
  final independent = <LibraryElement>{};
  bool needsBody(LibraryElement root) {
    final seen = <LibraryElement>{};
    final pending = [root];
    while (pending.isNotEmpty) {
      final library = pending.removeLast();
      if (independent.contains(library) || !seen.add(library)) continue;
      final path = elementPath(library);
      if (Area(path).owner || path == boardFile) return true;
      pending.addAll(library.exportedLibraries);
      for (final fragment in library.fragments) {
        pending.addAll(fragment.importedLibraries);
      }
    }
    // Only cache a negative after exhausting the entire reachable graph.
    // In particular a back edge inside a cycle proves nothing by itself.
    independent.addAll(seen);
    return false;
  }

  final visited = <String>{};
  try {
    for (var index = 0; index < queue.length; index++) {
      final path = p.normalize(queue[index]);
      if (!visited.add(path) || files.containsKey(local(path))) continue;
      if (!safe(path)) {
        blocked[path] = 'noncanonical local source';
        continue;
      }
      final session = collection.contextFor(path).currentSession;
      late final LibraryElement library;
      late final List<
        ({CompilationUnit unit, String path, LibraryFragment libraryFragment})
      >
      units;
      final elementResult = await session.getUnitElement(path);
      if (elementResult is! UnitElementResult) {
        final parsed = session.getParsedUnit(path);
        if (parsed is! ParsedUnitResult) {
          throw FileSystemException(
            'cannot read local source: $elementResult',
            path,
          );
        }
        final from = local(path);
        files[from] = SourceFile.resolved(from, [
          BorderEdge(from, from, 'part-of', resolved: false),
        ]);
        continue;
      }
      library = elementResult.fragment.element;
      final bodies = resolveReferences && needsBody(library);
      final defer = bodies && shards > 1;
      if (bodies) {
        onFirstBody?.call();
        onFirstBody = null;
      }
      if (bodies && !defer) {
        final result = await session.getResolvedLibraryByElement(library);
        if (result is! ResolvedLibraryResult) {
          throw FileSystemException('cannot resolve references: $result', path);
        }
        units = [
          for (final unit in result.units)
            (
              unit: unit.unit,
              path: unit.path,
              libraryFragment: unit.libraryFragment,
            ),
        ];
      } else {
        final parsed = session.getParsedLibraryByElement(library);
        if (parsed is! ParsedLibraryResult) {
          throw FileSystemException('cannot read library: $parsed', path);
        }
        units = [
          for (final unit in parsed.units)
            (
              unit: unit.unit,
              path: unit.path,
              libraryFragment: library.fragments.firstWhere(
                (f) => f.source.fullName == unit.path,
              ),
            ),
        ];
      }
      if (defer) {
        jobs.add((
          path: path,
          uri: library.uri.toString(),
          size: units.fold<int>(0, (n, u) => n + u.unit.length),
        ));
      }
      for (final unit in units) {
        final from = local(unit.path);
        if (files.containsKey(from)) continue;
        final fragment = unit.libraryFragment;
        final edges = <BorderEdge>[];
        Future<void> directive(
          String spelling,
          String kind,
          List<NamespaceCombinator> combinators,
          LibraryElement? selected,
          int? importOffset,
          bool conditional,
        ) async {
          final target = resolveTarget(from, spelling);
          final uri = target.startsWith('lib/')
              ? 'package:openstrap_edge/${target.substring(4)}'
              : target;
          final targetPath = session.uriConverter.uriToPath(Uri.parse(uri));
          LibraryElement? library;
          if (selected != null &&
              (selected.uri.toString() == uri ||
                  selected.firstFragment.source.fullName == targetPath)) {
            library = selected;
          } else {
            final resolved = await session.getLibraryByUri(uri);
            library = resolved is LibraryElementResult
                ? resolved.element
                : null;
          }
          final show = combinators
              .whereType<ShowElementCombinator>()
              .expand((c) => c.shownNames)
              .toSet();
          final hide = combinators
              .whereType<HideElementCombinator>()
              .expand((c) => c.hiddenNames)
              .toSet();
          final names = library == null
              ? <String, Element>{}
              : NamespaceBuilder()
                    .createImportNamespaceForDirective(
                      importedLibrary: library as LibraryElementImpl,
                      combinators: combinators,
                      prefix: null,
                    )
                    .definedNames2;
          final written = Uri.parse(spelling);
          final localUri =
              !written.hasScheme ||
              written.scheme == 'file' ||
              written.scheme == 'package' &&
                  written.pathSegments.firstOrNull == 'openstrap_edge';
          final exists =
              written.scheme != 'file' &&
              (!localUri ||
                  targetPath != null &&
                      p.isWithin(lib, targetPath) &&
                      File(targetPath).existsSync() &&
                      library != null &&
                      safe(targetPath));
          edges.add(
            BorderEdge(
              from,
              target,
              kind,
              shown: show,
              hidden: hide,
              hasShow: combinators.any((c) => c is ShowElementCombinator),
              symbols: Map<String, Element>.from(names),
              importOffset: importOffset,
              conditional: conditional,
              conditionalAlternative:
                  selected != null &&
                  library != null &&
                  selected.uri != library.uri,
              resolved: exists,
              unsupported:
                  written.scheme == 'file' ||
                  localUri &&
                      targetPath != null &&
                      File(targetPath).existsSync() &&
                      !safe(targetPath),
            ),
          );
          if (target.startsWith('lib/') && targetPath != null && exists) {
            queue.add(targetPath);
          }
        }

        // Match syntax offsets only to enumerate conditional URI alternatives.
        // The directive's semantics and every alternative's library/namespace
        // come from analyzer, including decoded URI components and combinators.
        for (final directiveNode in unit.unit.directives) {
          if (directiveNode is ImportDirective) {
            final directiveElement = fragment.libraryImports
                .where(
                  (e) =>
                      e.importKeywordOffset ==
                      directiveNode.importKeyword.offset,
                )
                .firstOrNull;
            if (directiveElement == null) continue;
            for (final uri in [
              directiveNode.uri,
              ...directiveNode.configurations.map((c) => c.uri),
            ]) {
              if (uri.stringValue case final value?) {
                await directive(
                  value,
                  'import',
                  directiveElement.combinators,
                  directiveElement.importedLibrary,
                  directiveElement.importKeywordOffset,
                  directiveNode.configurations.isNotEmpty,
                );
              }
            }
          } else if (directiveNode is PartOfDirective &&
              directiveNode.uri?.stringValue != null &&
              Uri.parse(directiveNode.uri!.stringValue!).scheme == 'file') {
            edges.add(
              BorderEdge(
                from,
                from,
                'part-of',
                resolved: false,
                unsupported: true,
              ),
            );
          } else if (directiveNode is ExportDirective) {
            final directiveElement = fragment.libraryExports
                .where(
                  (e) =>
                      e.exportKeywordOffset ==
                      directiveNode.exportKeyword.offset,
                )
                .firstOrNull;
            if (directiveElement == null) continue;
            for (final uri in [
              directiveNode.uri,
              ...directiveNode.configurations.map((c) => c.uri),
            ]) {
              if (uri.stringValue case final value?) {
                await directive(
                  value,
                  'export',
                  directiveElement.combinators,
                  directiveElement.exportedLibrary,
                  null,
                  directiveNode.configurations.isNotEmpty,
                );
              }
            }
          }
        }
        for (final part in fragment.partIncludes) {
          final uri = part.uri;
          if (uri is! DirectiveUriWithRelativeUri) continue;
          final target = resolveTarget(from, uri.relativeUri.toString());
          edges.add(
            BorderEdge(
              from,
              target,
              'part',
              unsupported:
                  uri.relativeUri.scheme == 'file' ||
                  part.includedFragment != null &&
                      !safe(part.includedFragment!.source.fullName),
              resolved:
                  uri.relativeUri.scheme != 'file' &&
                  part.includedFragment != null &&
                  safe(part.includedFragment!.source.fullName),
            ),
          );
        }
        if (fragment != library.firstFragment) {
          final parent = local(library.firstFragment.source.fullName);
          edges.add(BorderEdge(from, parent, 'part-of'));
        }
        // Direct and conditional import evidence and library/part grouping
        // apply even when there was no reason to resolve a body.
        if (resolveReferences) {
          unitUses[from] = local(library.firstFragment.source.fullName);
        }
        final boardErrors = <String>[];
        for (final clazz in <InterfaceElement>[
          ...library.classes,
          ...library.enums,
          ...library.mixins,
          ...library.extensionTypes,
        ]) {
          for (final type in clazz.allSupertypes) {
            if (type.element.name == 'BandBoard' &&
                elementPath(type.element) == boardFile) {
              boardErrors.add(
                'one-global type cannot be extended, implemented or mixed in',
              );
            }
          }
        }
        final file = files[from] = SourceFile.resolved(
          from,
          edges,
          boardErrors: boardErrors,
        );
        if (defer) {
          deferred[from] = (path, unit.path);
        } else if (bodies) {
          _apply(file, _inspect(unit.unit, library, from, paths));
        }
        progress?.call(from);
      }
    }
    if (jobs.isNotEmpty) {
      final results = await _bodies(
        lib,
        collection,
        cache.seed,
        jobs,
        shards,
        report,
      );
      for (final entry in deferred.entries) {
        final body = results[entry.value];
        if (body == null) {
          throw FileSystemException('missing resolved unit', entry.key);
        }
        _apply(files[entry.key]!, body);
      }
    }
    for (final entry in blocked.entries) {
      final from = local(entry.key);
      files[from] = SourceFile.resolved(from, [
        BorderEdge(from, from, 'import', resolved: false, unsupported: true),
      ]);
    }
    // Two module unions over a complete library unit; no directive/prefix attribution.
    for (final entry in unitUses.entries) {
      final file = files[entry.key]!;
      file.libraryPath = entry.value;
      final imports = file.edges.where((e) => e.kind == 'import').toList();
      final groups = <int?, List<BorderEdge>>{};
      for (final edge in imports) {
        groups.putIfAbsent(edge.importOffset, () => []).add(edge);
      }
      for (final group in groups.values) {
        for (final arm in group) {
          final direct = Area(arm.to);
          if (direct.owner) {
            file.ownerModules.add(direct.folder);
            file.importModules
                .putIfAbsent(direct.folder, () => {})
                .add(arm.pair);
          }
          if (group.length < 2) continue;
          void exports(
            String path,
            Map<String, Element>? visible,
            Set<String> seen,
          ) {
            if (!seen.add(path)) return;
            final area = Area(path);
            if (area.owner && (visible == null || visible.isNotEmpty)) {
              file.ownerModules.add(area.folder);
              file.importModules
                  .putIfAbsent(area.folder, () => {})
                  .add(arm.pair);
            }
            for (final edge in files[path]?.edges ?? <BorderEdge>[]) {
              if (edge.kind != 'export') continue;
              final symbols = visible == null
                  ? edge.symbols
                  : edge.symbols == null
                  ? visible
                  : <String, Element>{
                      for (final item in edge.symbols!.entries)
                        if (visible.containsKey(item.key)) item.key: item.value,
                    };
              if (symbols != null && symbols.isEmpty) continue;
              exports(edge.to, symbols, {...seen});
            }
          }

          exports(arm.to, arm.symbols, {});
        }
      }
    }
    if (p.normalize(canonical) != lib) {
      files['lib/.root'] = SourceFile.resolved('lib/.root', [
        BorderEdge(
          'lib/.root',
          'lib/.root',
          'import',
          resolved: false,
          unsupported: true,
        ),
      ]);
    }
    return files;
  } finally {
    await collection.dispose();
  }
}
