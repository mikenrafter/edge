import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/store/core/numbers.dart';

import '../tool/check_main_numbers.dart' as guard;

class _History {
  _History(this.root, this.identities);
  final Directory root;
  final List<String> identities;

  String git(List<String> args) {
    final result = Process.runSync('git', args, workingDirectory: root.path);
    if (result.exitCode != 0) throw StateError('${result.stderr}');
    return '${result.stdout}'.trim();
  }

  String object(String type, String content) {
    final file = File('${root.path}/object')..writeAsStringSync(content);
    return git(['hash-object', '-t', type, '-w', file.path]);
  }

  String commit(Map<String, String> files, List<String> parents) {
    git(['read-tree', '--empty']);
    for (final entry in files.entries) {
      git([
        'update-index', '--add', '--cacheinfo', '100644',
        object('blob', entry.value), entry.key,
      ]);
    }
    return object('commit', [
      'tree ${git(['write-tree'])}',
      ...parents.map((p) => 'parent $p'),
      ...identities,
      '',
      'number lineage fixture',
      '',
    ].join('\n'));
  }

  void point(String ref, String commit) => git(['update-ref', ref, commit]);
}

void main() {
  late _History history;
  late String anchor;
  late String ours;
  late Map<String, String> legacy;
  late Map<String, String> adopted;
  late MainNumbers numbers;
  String? pushBase;

  setUp(() {
    pushBase = null;
    final root = Directory.systemTemp.createTempSync('store-number-history-');
    addTearDown(() => root.deleteSync(recursive: true));
    final original = Process.runSync('git', [
      'cat-file', '-p', 'a685276fab4f76264a7cd9ba5d6c4f646525baf3',
    ]);
    expect(original.exitCode, 0);
    final identities = '${original.stdout}'.split('\n').where(
      (line) => line.startsWith('author ') || line.startsWith('committer '),
    ).toList();
    history = _History(root, identities)..git(['init', '--quiet']);
    legacy = {
      'lib/data/db.dart': 'class LocalDb {static const int schemaVersion = 66;}',
      'lib/compute/derivation_engine.dart': 'const int kAlgoVersion = 158;',
    };
    anchor = history.commit(legacy, []);
    numbers = MainNumbers(
      mergeBase: anchor, sharedSchema: 66, sharedAlgo: 158, schema: [], algo: [],
    );
    adopted = {
      ...legacy,
      'lib/store/core/numbers.dart': "const kStoreSchemaVersion = 97; "
          "const kFoldedMainSchema = 66; const kFoldedMainAlgo = 158; "
          "const kMainNumbers = MainNumbers(mergeBase: '$anchor');",
      'lib/store/core/derivation_identity.dart': 'const int kAlgoVersion = 159;',
    };
    ours = history.commit(adopted, [anchor]);
    history.point('refs/heads/main', anchor);
    history.point('refs/heads/rebuild', ours);
    history.git(['symbolic-ref', 'HEAD', 'refs/heads/rebuild']);
  });

  List<String> check() => guard.mainNumberProblems(
    cwd: history.root.path, mainRef: 'main', baseRef: pushBase, numbers: numbers,
  );

  for(final axis in ['unchanged','schema','algo']) {
    test('S4 adoption on push checks pre-push legacy $axis with main at merge', () {
      final lastLegacy=history.commit({
        ...legacy,
        if(axis=='schema') 'lib/data/db.dart':'class LocalDb {static const int schemaVersion = 67;}',
        if(axis=='algo') 'lib/compute/derivation_engine.dart':'const int kAlgoVersion = 159;',
      },[anchor]);
      final merge=history.commit(adopted,[lastLegacy,ours]);
      history.point('refs/heads/rebuild',merge);
      history.point('refs/heads/main',lastLegacy);
      expect(check().isNotEmpty,axis!='unchanged');
      history.point('refs/heads/main',merge);
      pushBase = lastLegacy; // The same pre-push boundary supplied by CI.
      expect(check().isNotEmpty,axis!='unchanged');
    });
  }
  test('D1 Git accepts the recorded legacy-main ancestor', () {
    expect(check(), isEmpty);
  });

  for (final axis in ['schema', 'algo']) {
    test('D1 Git rejects an unfolded merged main $axis advancement', () {
      final advanced = history.commit({
        ...legacy,
        if (axis == 'schema')
          'lib/data/db.dart': 'class LocalDb {static const int schemaVersion = 67;}',
        if (axis == 'algo')
          'lib/compute/derivation_engine.dart': 'const int kAlgoVersion = 159;',
      }, [anchor]);
      history.point('refs/heads/main', advanced);
      history.point('refs/heads/rebuild', history.commit(adopted, [ours, advanced]));
      expect(check(), contains(contains('unfolded main $axis')));
    });
    test('D1 Git reads the $axis declaration rather than a comment', () {
      final advanced = history.commit({
        ...legacy,
        if (axis == 'schema')
          'lib/data/db.dart': '// const int schemaVersion = 66;\n'
              'class LocalDb {static const int schemaVersion = 67;}',
        if (axis == 'algo')
          'lib/compute/derivation_engine.dart': '// const int kAlgoVersion = 158;\n'
              'const int kAlgoVersion = 159;',
      }, [anchor]);
      history.point('refs/heads/main', advanced);
      history.point('refs/heads/rebuild', history.commit(adopted, [ours, advanced]));
      expect(check(), contains(contains('unfolded main $axis')));
    });
  }

  test('D1 Git recognizes current main adopting the same numbered lineage', () {
    history.point('refs/heads/main', ours);
    history.point('refs/heads/rebuild', history.commit(adopted, [ours]));
    expect(check(), isEmpty);
  });

  test('D1 Git refuses a current-main lineage with another anchor', () {
    final foreign = history.commit({
      ...adopted,
      'lib/store/core/numbers.dart': adopted['lib/store/core/numbers.dart']!
          .replaceAll(anchor, '0000000000000000000000000000000000000000'),
    }, [anchor]);
    history.point('refs/heads/main', foreign);
    history.point('refs/heads/rebuild', history.commit(adopted, [ours, foreign]));
    expect(check(), contains(contains('lineage anchor')));
  });

  test('D1 Git missing history is an error, never a skipped check', () {
    history.git(['update-ref', '-d', 'refs/heads/main']);
    expect(check, throwsStateError);
  });
}
