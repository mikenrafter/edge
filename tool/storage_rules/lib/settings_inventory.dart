import 'dart:io';

import 'package:analyzer/analysis_rule/analysis_rule.dart';
import 'package:analyzer/analysis_rule/rule_context.dart';
import 'package:analyzer/analysis_rule/rule_visitor_registry.dart';
import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/error/error.dart';

import 'legacy_preferences.dart';

class SettingsInventory extends AnalysisRule {
  SettingsInventory()
    : super(
        name: 'settings_inventory',
        description: 'Describe stored preferences and directories before use.',
      );
  @override
  LintCode get diagnosticCode =>
      const LintCode('settings_inventory', 'Storage inventory violation. {0}');

  final _catalogues = <String, _Catalogue>{};

  @override
  void registerNodeProcessors(
    RuleVisitorRegistry registry,
    RuleContext context,
  ) {
    registry.addCompilationUnit(this, _Unit(this));
  }
}

class _Unit extends SimpleAstVisitor<void> {
  _Unit(this.rule);
  final SettingsInventory rule;
  @override
  void visitCompilationUnit(CompilationUnit node) {
    // Permissions attach to the physical source, not the enclosing library.
    final path = node.declaredFragment?.source.fullName.replaceAll('\\', '/');
    if (path == null) return;
    final split = path.lastIndexOf('/lib/');
    if (split < 0) return;
    final lib = path.substring(0, split + 4);
    final catalogue = rule._catalogues.putIfAbsent(lib, _Catalogue.new);
    catalogue.refresh(lib);
    node.visitChildren(_Uses(rule, path.substring(split + 5), catalogue));
  }
}

class _Catalogue extends RecursiveAstVisitor<void> {
  final keys = <String>{};
  final families = <(String, String)>{};
  final folders = <(String, String)>{};
  final _versions = <String, (int, int)>{};

  void refresh(String lib) {
    for (final name in ['settings', 'files']) {
      final file = File('$lib/store/core/$name.dart');
      final stat = file.statSync();
      final version = (stat.modified.microsecondsSinceEpoch, stat.size);
      if (_versions[name] == version) continue;
      _versions[name] = version;
      if (name == 'settings') {
        keys.clear();
        families.clear();
      } else {
        folders.clear();
      }
      if (stat.type == FileSystemEntityType.file) {
        parseString(
          content: file.readAsStringSync(),
          throwIfDiagnostics: false,
        ).unit.accept(this);
      }
    }
  }

  @override
  void visitVariableDeclaration(VariableDeclaration node) {
    final value = node.initializer;
    if ({'kPrefsNotBackedUp', 'kPrefTypes'}.contains(node.name.lexeme) &&
        value is SetOrMapLiteral) {
      for (final entry in value.elements.whereType<MapLiteralEntry>()) {
        final key = entry.key;
        if (key is StringLiteral && key.stringValue != null) {
          keys.add(key.stringValue!);
        }
      }
    }
    if (node.name.lexeme == 'kPrefTypeFamilies' && value is ListLiteral) {
      for (final record in value.elements.whereType<RecordLiteral>()) {
        final fields = record.fields;
        if (fields.length != 3) continue;
        final prefix = _constant(fields[0]), suffix = _constant(fields[1]);
        if (prefix != null && prefix.isNotEmpty && suffix != null) {
          families.add((prefix, suffix));
        }
      }
    }
    if (node.name.lexeme == 'storedFolders' && value is ListLiteral) {
      for (final call in value.elements.whereType<MethodInvocation>()) {
        if (call.methodName.name != 'StoredFolder') continue;
        final args = call.argumentList.arguments;
        if (args.length != 4) continue;
        final creator = _constant(args[0]), path = _constant(args[1]);
        if (creator != null && path != null) folders.add((creator, path));
      }
    }
  }

  bool known(String key) =>
      keys.contains(key) ||
      families.any(
        (pair) =>
            key.startsWith(pair.$1) &&
            key.endsWith(pair.$2) &&
            key.length > pair.$1.length + pair.$2.length,
      );
}

String? _constant(Expression expr) {
  if (expr is StringLiteral) return expr.stringValue;
  final e = switch (expr) {
    Identifier() => expr.element,
    PropertyAccess() => expr.propertyName.element,
    _ => null,
  };
  final v = e is GetterElement ? e.variable : e;
  return v is VariableElement && v.isConst
      ? v.computeConstantValue()?.toStringValue()
      : null;
}

const _writes = {
  'setInt',
  'setBool',
  'setString',
  'setStringList',
  'setDouble',
  'setIntAcked',
  'setBoolAcked',
  'setStringAcked',
};

class _Uses extends RecursiveAstVisitor<void> {
  _Uses(this.rule, this.path, this.catalogue);
  final SettingsInventory rule;
  final String path;
  final _Catalogue catalogue;
  final _sources = <Element, Expression>{};
  final _counts = <(String, String, String), int>{};

  @override
  void visitComment(Comment node) {}

  @override
  void visitVariableDeclaration(VariableDeclaration node) {
    final element = node.declaredFragment?.element, value = node.initializer;
    if (element != null && value != null) _sources[element] = value;
    super.visitVariableDeclaration(node);
  }

  @override
  void visitAssignmentExpression(AssignmentExpression node) {
    final lhs = node.leftHandSide;
    if (lhs is SimpleIdentifier && lhs.element != null) {
      _sources[lhs.element!] = node.rightHandSide;
    }
    super.visitAssignmentExpression(node);
  }

  void reject(AstNode node, String reason) =>
      rule.reportAtNode(node, arguments: [reason]);

  @override
  void visitInstanceCreationExpression(InstanceCreationExpression node) {
    final type = node.constructorName.type.element;
    if (type?.library?.uri.toString().startsWith(
              'package:shared_preferences/',
            ) ==
            true &&
        {
          'SharedPreferencesAsync',
          'SharedPreferencesWithCache',
        }.contains(type?.name)) {
      opener(node);
    }
    super.visitInstanceCreationExpression(node);
  }

  void opener(AstNode node) {
    if (path != 'store/settings_store.dart' && !legacyOpeners.contains(path)) {
      reject(node, 'Open preferences only in SettingsStore.');
    }
  }

  @override
  void visitSimpleIdentifier(SimpleIdentifier node) {
    if (!_writes.contains(node.name) &&
        node.name != 'getInstance' &&
        !node.name.startsWith('create')) {
      return;
    }
    final element = node.element;
    if (element is! MethodElement) return;
    final uri = element.library.uri.toString(),
        owner = element.enclosingElement?.name;
    final parent = node.parent;
    final call = parent is MethodInvocation && parent.methodName == node
        ? parent
        : null;
    if (uri == 'dart:io' &&
        owner == 'Directory' &&
        {
          'create',
          'createSync',
          'createTemp',
          'createTempSync',
        }.contains(node.name)) {
      final folder = call == null ? null : _folder(call);
      if (folder == null || !catalogue.folders.contains((path, folder))) {
        reject(
          node,
          'Undescribed directory in $path: ${folder ?? 'unknown path'}.',
        );
      }
      return;
    }
    final platform =
        uri.startsWith('package:shared_preferences/') &&
        {
          'SharedPreferences',
          'SharedPreferencesAsync',
          'SharedPreferencesWithCache',
        }.contains(owner);
    final facade = owner == 'Prefs' && uri.endsWith('/platform/prefs.dart');
    if (!platform && !facade) return;
    if (platform && {'getInstance', 'create'}.contains(node.name)) {
      opener(node);
    } else if (_writes.contains(node.name)) {
      final arg = call?.argumentList.arguments.firstOrNull;
      if (arg == null || !_known(node, arg)) {
        reject(node, 'Undescribed preference write in $path.');
      }
    }
  }

  bool _known(SimpleIdentifier method, Expression arg) {
    final key = _constant(arg);
    if (key != null) return catalogue.known(key);
    // The existing facade delegates its argument unchanged. Check its callers.
    if (arg is SimpleIdentifier &&
        arg.name == 'key' &&
        arg.element is FormalParameterElement) {
      final member = method
          .thisOrAncestorOfType<MethodDeclaration>()
          ?.name
          .lexeme;
      if (path == 'platform/prefs.dart' &&
          (member == method.name || member == '${method.name}Acked')) {
        return true;
      }
      if (path == 'data/backup_extras.dart' &&
          method.thisOrAncestorOfType<FunctionDeclaration>()?.name.lexeme ==
              '_write') {
        return true;
      }
    }
    final id = (path, method.name, arg.toSource());
    final legacy = runtimeKeys[id];
    if (legacy == null) return false;
    final count = _counts.update(id, (n) => n + 1, ifAbsent: () => 1);
    return count <= legacy.$1 && legacy.$2.every(catalogue.known);
  }

  String? _folder(MethodInvocation call) {
    var target = call.realTarget;
    if (call.methodName.name.startsWith('createTemp')) {
      final prefix = call.argumentList.arguments.firstOrNull;
      if (prefix == null || _constant(prefix) == null) return null;
      return '${target?.toSource()}/${_constant(prefix)}*';
    }
    if (target is SimpleIdentifier) target = _sources[target.element];
    if (target is! InstanceCreationExpression) return null;
    final arg = target.argumentList.arguments.firstOrNull;
    if (arg is MethodInvocation && arg.methodName.name == 'join') {
      final parts = arg.argumentList.arguments;
      if (parts.length != 2) return null;
      final leaf = _path(parts.last);
      return leaf == null ? null : '${parts.first.toSource()}/$leaf';
    }
    return arg == null ? null : _path(arg);
  }

  String? _path(Expression expr) {
    if (expr is StringInterpolation) {
      return expr.elements
          .map((e) => e is InterpolationString ? e.value : e.toSource())
          .join();
    }
    return _constant(expr);
  }
}
