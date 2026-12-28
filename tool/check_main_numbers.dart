import 'dart:io';

import 'package:openstrap_edge/store/core/derivation_identity.dart';
import 'package:openstrap_edge/store/core/numbers.dart';

/// Checks the newest main ancestor, including main adopting this same lineage.
/// Missing refs, shallow history and unavailable objects are errors, never skips.
List<String> mainNumberProblems({
  String cwd = '.',
  String mainRef = 'origin/main',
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
  final common = git(['merge-base', 'HEAD', mainRef]);
  git(['merge-base', '--is-ancestor', numbers.mergeBase, common]);
  String source(String path) => git(['show', '$common:$path']);
  int value(String text, String name) {
    final match = RegExp('const (?:int )?$name\\s*=\\s*(\\d+)\\s*;')
        .firstMatch(text);
    if (match == null) throw StateError('Cannot read $name at $common');
    return int.parse(match.group(1)!);
  }

  final problems = numberProblems(numbers,
      schemaVersion: schemaVersion, algoVersion: algoVersion);
  const path = 'lib/store/core/numbers.dart';
  final exists = Process.runSync('git', ['cat-file', '-e', '$common:$path'],
      workingDirectory: cwd);
  if (exists.exitCode == 0) {
    final metadata = source(path);
    final anchor = RegExp("mergeBase:\\s*'([0-9a-f]{40})'")
        .firstMatch(metadata)?.group(1);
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
  for (var i = 0; i < args.length; i++) {
    if (!['--repo', '--main'].contains(args[i]) || i + 1 == args.length) {
      stderr.writeln('Usage: dart run tool/check_main_numbers.dart '
          '[--repo <dir>] [--main <ref>]');
      exitCode = 2;
      return;
    }
    final flag = args[i++];
    if (flag == '--repo') cwd = args[i];
    if (flag == '--main') mainRef = args[i];
  }
  try {
    final problems = [
      ...numberProblems(kMainNumbers,
          foldedSchema: kFoldedMainSchema, foldedAlgo: kFoldedMainAlgo),
      ...mainNumberProblems(cwd: cwd, mainRef: mainRef),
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
