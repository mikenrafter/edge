import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:openstrap_edge/store/core/derivation_identity.dart';
import 'package:openstrap_edge/store/core/numbers.dart';

class _Declarations extends RecursiveAstVisitor<void> {
  final values = <VariableDeclaration>[];
  @override
  void visitVariableDeclaration(VariableDeclaration node) {
    final parent = node.parent?.parent;
    if (parent is TopLevelVariableDeclaration || parent is FieldDeclaration) {
      values.add(node);
    }
    super.visitVariableDeclaration(node);
  }
}

Iterable<VariableDeclaration> declarations(String source) {
  final visitor = _Declarations();
  parseString(content: source).unit.accept(visitor);
  return visitor.values;
}

/// Checks the newest main ancestor, including main adopting this same lineage.
/// Missing refs, shallow history and unavailable objects are errors, never skips.
List<String> mainNumberProblems({
  String cwd = '.',
  String mainRef = 'origin/main',
  String? baseRef,
  MainNumbers numbers = kMainNumbers,
  int schemaVersion = kStoreSchemaVersion,
  int algoVersion = kAlgoVersion,
}) {
  String git(List<String> args) {
    final result = Process.runSync('git', args, workingDirectory: cwd);
    if (result.exitCode != 0) {
      throw StateError('Required Git number history unavailable: ${result.stderr}');
    }
    return '${result.stdout}'.trim();
  }

  if (git(['rev-parse', '--is-shallow-repository']) != 'false') {
    throw StateError('Number checks require complete Git history');
  }
  git(['merge-base', '--is-ancestor', numbers.mergeBase, 'HEAD']);
  // On adoption pushes main already points at HEAD; the event's previous
  // main tip is the authority for legacy changes that must be folded in.
  final common = git(['merge-base', 'HEAD', baseRef ?? mainRef]);
  git(['merge-base', '--is-ancestor', numbers.mergeBase, common]);
  String source(String path) => git(['show', '$common:$path']);
  int value(String text, String name) {
    final matches = declarations(text).where((d) => d.name.lexeme == name);
    if (matches.length == 1 && matches.single.initializer is IntegerLiteral) {
      return (matches.single.initializer as IntegerLiteral).value!;
    }
    throw StateError('Cannot read literal $name at $common');
  }

  final problems = numberProblems(numbers,
      schemaVersion: schemaVersion, algoVersion: algoVersion);
  const path = 'lib/store/core/numbers.dart';
  final exists = Process.runSync('git', ['cat-file', '-e', '$common:$path'],
      workingDirectory: cwd);
  if (exists.exitCode == 0) {
    final metadata = source(path);
    String? anchor;
    for (final declaration in declarations(metadata)) {
      final initializer = declaration.initializer;
      if (declaration.name.lexeme != 'kMainNumbers') continue;
      final arguments = switch (initializer) {
        InstanceCreationExpression() => initializer.argumentList.arguments,
        MethodInvocation(target: null, methodName: final name)
            when name.name == 'MainNumbers' => initializer.argumentList.arguments,
        _ => throw StateError('Cannot read main numbering metadata at $common'),
      };
      for (final arg in arguments.whereType<NamedExpression>()) {
        if (arg.name.label.name == 'mergeBase' && arg.expression is StringLiteral) {
          anchor = (arg.expression as StringLiteral).stringValue;
        }
      }
    }
    if (anchor != numbers.mergeBase) {
      return [...problems, 'main has a different lineage anchor'];
    }
    if (value(metadata, 'kFoldedMainSchema') != numbers.foldedSchema ||
        value(metadata, 'kFoldedMainAlgo') != numbers.foldedAlgo) {
      problems.add('same-lineage main has unfolded legacy number mappings');
    }
    if (value(metadata, 'kStoreSchemaVersion') > schemaVersion ||
        value(source('lib/store/core/derivation_identity.dart'), 'kAlgoVersion') >
            algoVersion) {
      problems.add('same-lineage main is newer than this build');
    }
  } else {
    final schema = value(source('lib/data/db.dart'), 'schemaVersion');
    final algo = value(source('lib/compute/derivation_engine.dart'), 'kAlgoVersion');
    if (schema != numbers.foldedSchema) problems.add('unfolded main schema $schema');
    if (algo != numbers.foldedAlgo) problems.add('unfolded main algo $algo');
    if (schemaVersion <= schema || algoVersion <= algo) {
      problems.add('our numbers must be above legacy main');
    }
  }
  return problems;
}

void main(List<String> args) {
  var cwd = '.';
  var mainRef = 'origin/main';
  var baseRef = Platform.environment['BORDER_BASE'];
  for (var i = 0; i < args.length; i++) {
    if (!['--repo', '--main', '--base'].contains(args[i]) || i + 1 == args.length) {
      stderr.writeln('Usage: dart run tool/check_main_numbers.dart '
          '[--repo <dir>] [--main <ref>] [--base <pre-push-ref>]');
      exitCode = 2;
      return;
    }
    final flag = args[i++];
    if (flag == '--repo') cwd = args[i];
    if (flag == '--main') mainRef = args[i];
    if (flag == '--base') baseRef = args[i];
  }
  try {
    final problems = [
      ...numberProblems(kMainNumbers,
          foldedSchema: kFoldedMainSchema, foldedAlgo: kFoldedMainAlgo),
      ...mainNumberProblems(cwd: cwd, mainRef: mainRef, baseRef: baseRef),
    ];
    for (final problem in problems) {
      stderr.writeln(problem);
    }
    exitCode = problems.isEmpty ? 0 : 1;
  } on Object catch (error) {
    stderr.writeln(error);
    exitCode = 2;
  }
}
