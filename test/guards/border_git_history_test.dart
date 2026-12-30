@Timeout(Duration(minutes: 5))
library;

import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import '../../tool/borders/check.dart';

class _GitFixture {
  _GitFixture(this.root, this.original, this.identities);
  final Directory root;
  final Map original;
  final List<String> identities;
  String git(List<String> args) {
    final result = Process.runSync('git', args, workingDirectory: root.path);
    if (result.exitCode != 0) {
      throw StateError('${args.join(' ')}: ${result.stderr}');
    }
    return (result.stdout as String).trim();
  }

  String object(String type, String content) {
    final file = File('${root.path}/object.txt')..writeAsStringSync(content);
    return git(['hash-object', '-t', type, '-w', file.path]);
  }

  String tree(Map inventory) {
    git(['read-tree', '--empty']);
    for (final entry in {
      'lib/data/activity_store.dart':
          (inventory['edges']['lib/data/activity_store.dart'] as List?)
                  ?.isNotEmpty ==
              true
          ? "import '../compute/derivation_engine.dart';"
          : 'class A {}',
      'lib/compute/derivation_engine.dart': 'class T {}',
    }.entries) {
      git([
        'update-index',
        '--add',
        '--cacheinfo',
        '100644',
        object('blob', entry.value),
        entry.key,
      ]);
    }
    final blob = object('blob', jsonEncode(inventory));
    git([
      'update-index',
      '--add',
      '--cacheinfo',
      '100644',
      blob,
      importInventoryPath,
    ]);
    return git(['write-tree']);
  }

  String commit(String tree, List<String> parents, String message) => object(
    'commit',
    [
      'tree $tree',
      ...parents.map((p) => 'parent $p'),
      ...identities,
      '',
      message,
      '',
    ].join('\n'),
  );
  String merge({required bool reverse, bool retire = true}) {
    final full = tree(original);
    final initial = commit(full, [importAnchor], 'inventory introduction');
    final cut = jsonDecode(jsonEncode(original)) as Map;
    if (retire) {
      (cut['edges']['lib/data/activity_store.dart'] as List).remove(
        'lib/compute/derivation_engine.dart',
      );
    }
    final removed = commit(tree(cut), [initial], 'retire pair');
    final topic = commit(full, [initial], 'unchanged topic inventory');
    final merged = commit(
      full,
      reverse ? [topic, removed] : [removed, topic],
      'merge revives retired pair',
    );
    git(['update-ref', 'refs/heads/fixture', merged]);
    git(['symbolic-ref', 'HEAD', 'refs/heads/fixture']);
    git(['reset', '--hard', merged]);
    return merged;
  }
}

void main() {
  final project = Directory.current.absolute.path;
  final script = '$project/tool/check_borders.dart';
  final packages = '$project/.dart_tool/package_config.json';
  late Map inventory;
  late List<String> identities;
  setUpAll(() async {
    inventory = {
      'base': importAnchor,
      'edges': {
        'lib/data/activity_store.dart': ['lib/compute/derivation_engine.dart'],
      },
    };
    final commit = Process.runSync('git', ['cat-file', '-p', importAnchor]);
    expect(commit.exitCode, 0);
    identities = (commit.stdout as String)
        .split('\n')
        .where((l) => l.startsWith('author ') || l.startsWith('committer '))
        .toList();
  });
  Future<_GitFixture> fixture() async {
    final dir = await Directory.systemTemp.createTemp('border-git-');
    final clone = Process.runSync('git', [
      'clone',
      '--quiet',
      '--shared',
      '--no-checkout',
      project,
      dir.path,
    ]);
    expect(clone.exitCode, 0, reason: '${clone.stderr}');
    addTearDown(() => dir.delete(recursive: true));
    return _GitFixture(dir, inventory, identities);
  }

  ProcessResult check(Directory root) => Process.runSync(
    'dart',
    [
      '--packages=$packages',
      script,
      '--lib',
      '${root.path}/lib',
      '--baseline',
      '${root.path}/$importInventoryPath',
      '--json',
    ],
    workingDirectory: root.path,
    // These temporary Git roots mimic the full project paths but have no
    // local timing seed. Exercise the verdict-only CI invocation.
    environment: {
      'BORDER_BASE': importAnchor,
      'BASE': importAnchor,
      'CI': 'true',
    },
  );
  for (final reverse in [false, true]) {
    test(
      'R11 both merge parent orders preserve retirement, reversed=$reverse',
      () async {
        final repo = await fixture();
        repo.merge(reverse: reverse);
        final result = check(repo.root);
        expect(
          result.exitCode,
          1,
          reason: '${result.stderr}\n${result.stdout}',
        );
        final report = jsonDecode(result.stdout as String) as Map;
        expect(
          (report['violations'] as List).any(
            (v) =>
                v['rule'] == 'baseline-addition' &&
                v['from'] == 'lib/data/activity_store.dart' &&
                v['to'] == 'lib/compute/derivation_engine.dart',
          ),
          isTrue,
        );
      },
    );
  }
  test('R27 empty inventory after last edge removal is clean', () async {
    final repo = await fixture();
    final empty = _GitFixture(repo.root, {
      'base': importAnchor,
      'edges': <String, List<String>>{},
    }, identities);
    empty.merge(reverse: false, retire: false);
    final result = check(empty.root);
    expect(result.exitCode, 0, reason: '${result.stderr} ${result.stdout}');
    expect(jsonDecode(result.stdout as String), {'violations': []});
  });
  test('R27 no retirement control is clean', () async {
    final repo = await fixture();
    repo.merge(reverse: false, retire: false);
    final result = check(repo.root);
    expect(result.exitCode, 0, reason: '${result.stderr} ${result.stdout}');
    expect(result.stdout, '{"violations":[]}\n');
    final progress = result.stderr as String;
    for (final phase in ['live', 'history', 'pin', 'engine']) {
      expect(progress, contains('[borders] $phase complete'));
    }
    expect(progress, contains('[borders] total='));
  });
  test(
    'R10 a depth-one checkout fails as IO rather than silently trusting credits',
    () async {
      final repo = await fixture();
      repo.merge(reverse: false);
      final shallow = await Directory.systemTemp.createTemp('border-shallow-');
      addTearDown(() => shallow.delete(recursive: true));
      final clone = Process.runSync('git', [
        'clone',
        '--quiet',
        '--depth',
        '1',
        Uri.directory(repo.root.path).toString(),
        shallow.path,
      ]);
      expect(clone.exitCode, 0, reason: '${clone.stderr}');
      final alternates = File('${shallow.path}/.git/objects/info/alternates');
      alternates.parent.createSync(recursive: true);
      alternates.writeAsStringSync('$project/.git/objects\n');
      final common = Process.runSync('git', [
        'rev-parse',
        '--git-common-dir',
      ], workingDirectory: project);
      final commonPath = (common.stdout as String).trim();
      alternates.writeAsStringSync(
        '${Directory(commonPath).absolute.path}/objects\n',
      );
      final result = check(shallow);
      expect(result.exitCode, 2, reason: '${result.stderr}\n${result.stdout}');
      expect(result.stderr, contains('repository is shallow'));
      expect(jsonDecode(result.stdout as String), {'violations': []});
    },
  );
}
