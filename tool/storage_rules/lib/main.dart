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

final plugin = StorageRules();

class StorageRules extends Plugin {
  @override
  String get name => 'Edge storage rules';

  @override
  void register(PluginRegistry registry) {
    registry.registerWarningRule(SqlOwnership());
  }
}

const modules = {
  'store', 'permits', 'band', 'haptics', 'journal', 'days', 'gestures', 'alarms',
};

class SqlOwnership extends AnalysisRule {
  SqlOwnership() : super(
    name: 'sql_ownership',
    description: 'Only the table owner may issue SQL naming a stored table.',
  );

  @override
  LintCode get diagnosticCode => const LintCode(
      'sql_ownership', 'SQL ownership violation. {0}');

  final _catalogues = <String, _Catalogue>{};

  @override
  void registerNodeProcessors(RuleVisitorRegistry registry, RuleContext context) {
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
        parseString(content: file.readAsStringSync(), throwIfDiagnostics: false)
            .unit.accept(visitor);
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

class _Uses extends RecursiveAstVisitor<void> {
  _Uses(this.rule, this.owner, this.tables);
  final SqlOwnership rule;
  final String owner;
  final Map<String, String> tables;
  final _reported = <int>{};
  final _locals = <LocalVariableElement, String>{};

  @override
  void visitVariableDeclaration(VariableDeclaration node) {
    final element = node.declaredFragment?.element;
    final initializer = node.initializer;
    if (node.isFinal && element is LocalVariableElement && initializer != null) {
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
      if (owner != 'main') reject(node, 'Cannot resolve a dynamic table in $owner.');
      return;
    }
    final expected = tables[name] ?? 'main';
    if (expected != owner) reject(node, '$name belongs to $expected, used by $owner.');
  }

  void sql(Expression node, String text) {
    for (final name in relations(text)) {
      if (owner == 'store' && name == '__descriptor__' && node is! SimpleStringLiteral) {
        continue;
      }
      relation(node, name);
    }
  }

  // Check SQL at its declaration as well as at the call. A literal passed
  // through a callback, view or helper still names its underlying tables.
  @override
  void visitSimpleStringLiteral(SimpleStringLiteral node) {
    if (node.parent is! AdjacentStrings) sql(node, node.value);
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

  @override
  void visitMethodInvocation(MethodInvocation node) {
    final method = node.methodName.name;
    final args = node.argumentList.arguments;
    final raw = _raw.contains(method);
    if (args.isNotEmpty && (raw || _crud.contains(method))) {
      final first = args.first;
      final element = node.methodName.element;
      final source = element?.library?.uri.toString();
      final database = source == null || source.startsWith('package:sqflite');
      if (database && !(owner == 'store' && _descriptionField(first, 'create'))) {
        final text = _value(first);
        if (text == null || (raw && text.trimLeft().startsWith('?'))) {
          if (owner != 'main') reject(first, 'Cannot resolve the SQL passed to $method.');
        } else if (raw) {
          sql(first, text);
        } else {
          relation(first, tableName(text));
        }
      }
    }
    super.visitMethodInvocation(node);
  }

  @override
  void visitSimpleIdentifier(SimpleIdentifier node) {
    final parent = node.parent;
    if (owner != 'main' && (_raw.contains(node.name) || _crud.contains(node.name)) &&
        (parent is PrefixedIdentifier && parent.identifier == node ||
         parent is PropertyAccess && parent.propertyName == node)) {
      final source = node.element?.library?.uri.toString();
      if (source != null && !source.startsWith('package:sqflite')) return;
      reject(node, 'Pass the transaction to the owner instead of forwarding a SQL method.');
    }
  }

  String? _value(Expression node) {
    switch (node) {
      case SimpleStringLiteral():
        return node.value;
      case AdjacentStrings():
        return node.strings.map(_value).join();
      case StringInterpolation():
        return node.elements.map((e) {
          if (e is InterpolationString) return e.value;
          final expr = (e as InterpolationExpression).expression;
          // The store repairs the registered names in its description loop.
          if (_descriptionField(expr, 'name')) return '__descriptor__';
          return _value(expr) ?? '?';
        }).join();
      case ParenthesizedExpression():
        return _value(node.expression);
      case BinaryExpression() when node.operator.lexeme == '+':
        return (_value(node.leftOperand) ?? '?') + (_value(node.rightOperand) ?? '?');
    }
    final element = switch (node) {
      Identifier() => node.element,
      PropertyAccess() => node.propertyName.element,
      _ => null,
    };
    if (element is LocalVariableElement && element.isFinal && !element.isConst) {
      return _locals[element];
    }
    final variable = element is GetterElement ? element.variable : element;
    if (variable is VariableElement && variable.isConst) {
      return variable.computeConstantValue()?.toStringValue();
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
  return element is GetterElement && element.name == field &&
      element.enclosingElement.name == 'StoredTable' &&
      element.library.uri.path.endsWith('/store/core/tables.dart');
}
