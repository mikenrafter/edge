// This checks known post-3.18 syntax in source. It cannot establish
// compatibility for statements assembled at runtime.
import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';

final _sql = RegExp(
  r'\b(SELECT|WITH|INSERT|UPDATE|DELETE|REPLACE|CREATE|ALTER|VACUUM)\b',
  caseSensitive: false,
);
final _newer = RegExp(
  r'\b(?:VACUUM\s+INTO|RETURNING|GENERATED\s+ALWAYS\s+AS|'
  r'RENAME\s+COLUMN|DROP\s+COLUMN|DO\s+(?:NOTHING|UPDATE)|'
  r'AS\s+(?:NOT\s+)?MATERIALIZED)\b|\bOVER\s*\(|\)\s*STRICT\b',
  caseSensitive: false,
);
final _commentsAndData = RegExp(
  r"'(?:''|[^'])*'|--[^\n]*|/\*.*?\*/",
  dotAll: true,
);

List<String> sqlFloorViolations(String path, String source) {
  if (!_sql.hasMatch(source)) return [];
  final visitor = _Floor(path);
  parseString(content: source, throwIfDiagnostics: false).unit.accept(visitor);
  return visitor.errors;
}

String _text(StringLiteral node) => switch (node) {
  SimpleStringLiteral() => node.value,
  AdjacentStrings() => node.strings.map(_text).join(),
  StringInterpolation() => node.elements
      .map((e) => e is InterpolationString ? e.value : '?').join(),
  _ => '',
};

class _Floor extends RecursiveAstVisitor<void> {
  _Floor(this.path);
  final String path;
  final errors = <String>[];

  @override
  void visitSimpleStringLiteral(SimpleStringLiteral node) => check(node);

  @override
  void visitAdjacentStrings(AdjacentStrings node) => check(node);

  @override
  void visitStringInterpolation(StringInterpolation node) {
    check(node);
    super.visitStringInterpolation(node);
  }

  void check(StringLiteral node) {
    final sql = _text(node).replaceAll(_commentsAndData, ' ');
    if (!_sql.hasMatch(sql)) return;
    final match = _newer.firstMatch(sql);
    if (match == null) return;
    // Only this statement has the runtime 3.27 capability check and the
    // attachCopy fallback for older devices.
    if (path == 'lib/data/db_export.dart' && sql == 'VACUUM INTO ?') {
      final branch = node.thisOrAncestorOfType<IfStatement>();
      if (branch != null &&
          branch.expression.toSource() ==
              '!LocalDb.debugForceAttachExport && await LocalDb._vacuumIntoSupported(db)' &&
          node.offset < branch.thenStatement.end &&
          branch.elseStatement?.toSource().contains('attachCopy(') == true) {
        return;
      }
    }
    errors.add('$path at ${node.offset}: ${match[0]}');
  }
}
