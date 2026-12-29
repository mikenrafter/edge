// This rule checks table references in common SQLite statements and follows
// constants and immutable local aliases. The token scanner covers a subset of
// SQLite grammar. It cannot infer main's runtime-built queries or trace
// arbitrary callbacks. Feature modules must provide statically readable SQL.
import 'dart:io';

import 'package:analysis_server_plugin/plugin.dart';
import 'package:analysis_server_plugin/registry.dart';
import 'package:analyzer/analysis_rule/analysis_rule.dart';
import 'package:analyzer/analysis_rule/rule_context.dart';
import 'package:analyzer/analysis_rule/rule_visitor_registry.dart';
import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/error/error.dart';

import 'relations.dart';
import 'settings_inventory.dart';

final plugin = StorageRules();

class StorageRules extends Plugin {
  @override
  String get name => 'Edge storage rules';

  @override
  void register(PluginRegistry registry) {
    registry.registerWarningRule(SqlOwnership());
    registry.registerWarningRule(SettingsInventory());
  }
}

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

class SqlOwnership extends AnalysisRule {
  SqlOwnership()
    : super(
        name: 'sql_ownership',
        description:
            'Only the table owner may issue SQL naming a stored table.',
      );

  @override
  LintCode get diagnosticCode =>
      const LintCode('sql_ownership', 'SQL ownership violation. {0}');

  final _catalogues = <String, _Catalogue>{};

  @override
  void registerNodeProcessors(
    RuleVisitorRegistry registry,
    RuleContext context,
  ) {
    final path = context.definingUnit.file.path.replaceAll('\\', '/');
    final split = path.lastIndexOf('/lib/');
    if (split == -1) return;
    final lib = path.substring(0, split + 4);
    final folder = path.substring(split + 5).split('/').first;
    final owner = modules.contains(folder) ? folder : 'main';
    // A part shares its defining library's authority, even across folders.
    final catalogue = _catalogues.putIfAbsent(lib, _Catalogue.new);
    final owners = catalogue.read(lib);
    registry.addCompilationUnit(this, _Unit(this, owner, owners));
  }
}

// The analyzer can run for many edits. Refresh descriptions after a save,
// caching only the small table declarations, never a resolved AST.
class _Catalogue {
  final _entries = <String, (int, int, Set<String>)>{};
  Map<String, String> read(String lib) {
    final owners = <String, String>{};
    for (final module in modules) {
      final file = File('$lib/$module/core/tables.dart');
      final stat = file.statSync();
      if (stat.type != FileSystemEntityType.file) {
        _entries.remove(module);
        continue;
      }
      final modified = stat.modified.microsecondsSinceEpoch;
      var entry = _entries[module];
      if (entry == null || entry.$1 != modified || entry.$2 != stat.size) {
        final visitor = _Declarations();
        parseString(
          content: file.readAsStringSync(),
          throwIfDiagnostics: false,
        ).unit.accept(visitor);
        entry = (modified, stat.size, visitor.names);
        _entries[module] = entry;
      }
      for (final name in entry.$3) {
        owners[name] = owners.containsKey(name) ? 'multiple modules' : module;
      }
    }
    return owners;
  }
}

class _Declarations extends RecursiveAstVisitor<void> {
  final names = <String>{};
  @override
  void visitArgumentList(ArgumentList node) {
    final call = node.parent;
    final type = switch (call) {
      MethodInvocation() => call.methodName.name,
      InstanceCreationExpression() => call.constructorName.type.name.lexeme,
      _ => null,
    };
    if (type == 'StoredTable' && node.arguments.isNotEmpty) {
      final first = node.arguments.first;
      if (first is StringLiteral && first.stringValue != null) {
        names.add(first.stringValue!.toLowerCase());
      }
    }
    super.visitArgumentList(node);
  }
}

class _Unit extends SimpleAstVisitor<void> {
  _Unit(this.rule, this.owner, this.tables);
  final SqlOwnership rule;
  final String owner;
  final Map<String, String> tables;

  @override
  void visitCompilationUnit(CompilationUnit node) {
    node.visitChildren(_Uses(rule, owner, tables));
  }
}

const _raw = {'execute', 'rawQuery', 'rawInsert', 'rawUpdate', 'rawDelete'};
const _crud = {'query', 'update', 'insert', 'delete'};

// A literal SQL parameter is known text. Only Dart expressions that could
// insert arbitrary SQL make a fragment unresolved.
class _Text {
  const _Text(this.text, {this.unresolved = false});
  final String text;
  final bool unresolved;

  static _Text join(Iterable<_Text?> parts) {
    final buffer = StringBuffer();
    var unresolved = false;
    for (final part in parts) {
      buffer.write(part?.text ?? '?');
      if (part == null || part.unresolved) unresolved = true;
    }
    return _Text(buffer.toString(), unresolved: unresolved);
  }
}

class _Uses extends RecursiveAstVisitor<void> {
  _Uses(this.rule, this.owner, this.tables);
  final SqlOwnership rule;
  final String owner;
  final Map<String, String> tables;
  final _reported = <int>{};
  final _locals = <LocalVariableElement, _Text>{};
  final _aliases = <LocalVariableElement, String>{};

  @override
  void visitVariableDeclaration(VariableDeclaration node) {
    final element = node.declaredFragment?.element;
    final initializer = node.initializer;
    if (node.isFinal &&
        element is LocalVariableElement &&
        initializer != null) {
      final method = _callable(initializer);
      if (method != null) _aliases[element] = method;
      final value = _value(initializer);
      if (value != null) _locals[element] = value;
    }
    super.visitVariableDeclaration(node);
  }

  void reject(AstNode node, String why) {
    if (_reported.add(node.offset)) rule.reportAtNode(node, arguments: [why]);
  }

  void relation(AstNode node, String name) {
    if (name == 'sqlite_master' || name == 'sqlite_sequence') return;
    if (name == '?') {
      if (owner != 'main') {
        reject(node, 'Cannot resolve a dynamic table in $owner.');
      }
      return;
    }
    final expected = tables[name] ?? 'main';
    if (expected != owner) {
      reject(node, '$name belongs to $expected, used by $owner.');
    }
  }

  void sql(Expression node, _Text value) {
    if (owner == 'store' && _descriptorSql(node)) return;
    for (final name in relations(value.text)) {
      if (owner != 'main' && value.unresolved) {
        reject(node, 'Cannot resolve an SQL fragment in $owner.');
        return;
      }
      relation(node, name);
    }
  }

  // Check SQL at its declaration as well as at the call. A literal passed
  // through a callback, view or helper still names its underlying tables.
  @override
  void visitSimpleStringLiteral(SimpleStringLiteral node) {
    if (node.parent is! AdjacentStrings) sql(node, _Text(node.value));
  }

  @override
  void visitAdjacentStrings(AdjacentStrings node) {
    sql(node, _value(node)!);
    super.visitAdjacentStrings(node);
  }

  @override
  void visitStringInterpolation(StringInterpolation node) {
    if (node.parent is! AdjacentStrings) sql(node, _value(node)!);
    super.visitStringInterpolation(node);
  }

  String? _callable(Expression? node) {
    final SimpleIdentifier id;
    switch (node) {
      case ParenthesizedExpression():
        return _callable(node.expression);
      case PrefixedIdentifier():
        id = node.identifier;
      case PropertyAccess():
        id = node.propertyName;
      case SimpleIdentifier():
        id = node;
      default:
        return null;
    }
    final element = id.element;
    if (element is LocalVariableElement) return _aliases[element];
    if (!_raw.contains(id.name) && !_crud.contains(id.name)) return null;
    final source = element?.library?.uri.toString();
    return source == null || source.startsWith('package:sqflite')
        ? id.name
        : null;
  }

  // Allow main to pass a query method to its owner. Check the actual
  // arguments when main invokes it locally, even through another final alias.
  void _checkCall(String? method, ArgumentList args) {
    if (method == null || args.arguments.isEmpty) return;
    final first = args.arguments.first;
    if (owner == 'store' &&
        method == 'execute' &&
        _descriptionField(first, 'create')) {
      return;
    }
    if (owner == 'store' && _raw.contains(method) && _descriptorSql(first)) {
      return;
    }
    final value = _value(first);
    if (value == null || (owner != 'main' && value.unresolved)) {
      if (owner != 'main') {
        reject(first, 'Cannot resolve the SQL passed to $method.');
      }
    } else if (_raw.contains(method)) {
      sql(first, value);
    } else {
      relation(first, tableName(value.text));
    }
  }

  @override
  void visitMethodInvocation(MethodInvocation node) {
    final method = node.methodName.name == 'call'
        ? node.realTarget
        : node.methodName;
    _checkCall(_callable(method), node.argumentList);
    super.visitMethodInvocation(node);
  }

  @override
  void visitFunctionExpressionInvocation(FunctionExpressionInvocation node) {
    _checkCall(_callable(node.function), node.argumentList);
    super.visitFunctionExpressionInvocation(node);
  }

  @override
  void visitSimpleIdentifier(SimpleIdentifier node) {
    final parent = node.parent;
    if (owner != 'main' &&
        (_raw.contains(node.name) || _crud.contains(node.name)) &&
        (parent is PrefixedIdentifier && parent.identifier == node ||
            parent is PropertyAccess && parent.propertyName == node)) {
      final source = node.element?.library?.uri.toString();
      if (source != null && !source.startsWith('package:sqflite')) return;
      reject(
        node,
        'Pass the transaction to the owner instead of forwarding a SQL method.',
      );
    }
  }

  _Text? _value(Expression node) {
    switch (node) {
      case SimpleStringLiteral():
        return _Text(node.value);
      case AdjacentStrings():
        return _Text.join(node.strings.map(_value));
      case StringInterpolation():
        return _Text.join(
          node.elements.map((e) {
            if (e is InterpolationString) return _Text(e.value);
            return _value((e as InterpolationExpression).expression);
          }),
        );
      case ParenthesizedExpression():
        return _value(node.expression);
      case BinaryExpression() when node.operator.lexeme == '+':
        return _Text.join([
          _value(node.leftOperand),
          _value(node.rightOperand),
        ]);
    }
    final element = switch (node) {
      Identifier() => node.element,
      PropertyAccess() => node.propertyName.element,
      _ => null,
    };
    if (element is LocalVariableElement &&
        element.isFinal &&
        !element.isConst) {
      return _locals[element];
    }
    final variable = element is GetterElement ? element.variable : element;
    if (variable is VariableElement && variable.isConst) {
      final text = variable.computeConstantValue()?.toStringValue();
      return text == null ? null : _Text(text);
    }
    return null;
  }
}

bool _descriptionField(Expression node, String field) {
  final element = switch (node) {
    PrefixedIdentifier() => node.identifier.element,
    PropertyAccess() => node.propertyName.element,
    _ => null,
  };
  return element is GetterElement &&
      element.name == field &&
      element.enclosingElement.name == 'StoredTable' &&
      element.library.uri.path.endsWith('/store/core/tables.dart');
}

// Recognize only the registry's name check, column lookup and additive repair.
// A descriptor interpolation elsewhere must not hide an arbitrary SQL suffix.
bool _descriptorSql(Expression node) {
  if (node is! StringInterpolation && node is! AdjacentStrings) return false;
  final strings = node is AdjacentStrings ? node.strings : [node];
  final expressions = <Expression>[];
  final template = StringBuffer();
  for (final string in strings) {
    if (string is SimpleStringLiteral) {
      template.write(string.value);
    } else if (string is StringInterpolation) {
      for (final element in string.elements) {
        if (element is InterpolationString) {
          template.write(element.value);
        } else {
          expressions.add((element as InterpolationExpression).expression);
          template.write('?');
        }
      }
    }
  }
  if (expressions.isEmpty || !_descriptionField(expressions.first, 'name')) {
    return false;
  }
  switch (template.toString()) {
    case 'CREATE TABLE IF NOT EXISTS ? (':
    case 'PRAGMA table_info("?")':
      return expressions.length == 1;
    case 'ALTER TABLE "?" ADD COLUMN "?" ?':
      final loop = node.thisOrAncestorOfType<ForStatement>()?.forLoopParts;
      if (loop is! ForEachPartsWithDeclaration || expressions.length != 3) {
        return false;
      }
      final entries = loop.iterable;
      if (entries is! PropertyAccess ||
          entries.propertyName.name != 'entries' ||
          !_descriptionField(entries.realTarget, 'additions')) {
        return false;
      }
      final column = loop.loopVariable.declaredFragment?.element;
      bool field(Expression expr, String name) =>
          expr is PrefixedIdentifier &&
          expr.prefix.element == column &&
          expr.identifier.name == name;
      return column != null &&
          field(expressions[1], 'key') &&
          field(expressions[2], 'value');
    default:
      return false;
  }
}
