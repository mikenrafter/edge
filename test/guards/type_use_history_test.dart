import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import '../../tool/borders/check.dart';

void main() {
  for (final variant in ['normal', 'reverse', 'clean', 'sibling']) {
    test('type credit retirement through real history $variant', () async {
      final root = Directory.systemTemp.createTempSync('type-history-');
      try {
        String git(List<String> args) {
          final r = Process.runSync('git', args, workingDirectory: root.path);
          if (r.exitCode != 0) throw StateError('${r.stderr}');
          return (r.stdout as String).trim();
        }

        final clone = Process.runSync('git', [
          'clone',
          '--quiet',
          '--shared',
          '--no-checkout',
          Directory.current.path,
          root.path,
        ]);
        expect(clone.exitCode, 0);
        String object(String type, String text) {
          final f = File('${root.path}/object.txt')..writeAsStringSync(text);
          return git(['hash-object', '-t', type, '-w', f.path]);
        }

        final identities = git(['cat-file', '-p', importAnchor])
            .split('\n')
            .where((s) => s.startsWith('author ') || s.startsWith('committer '))
            .join('\n');
        const from = 'lib/state/gesture_controller.dart',
            to = 'lib/gestures/gestures.dart';
        final full = {
          'base': importAnchor,
          'edges': <String, List<String>>{},
          'uses': [
            {'from': from, 'to': to, 'kind': 'use'},
          ],
        };
        String commit(Map inventory, List<String> parents) {
          git(['read-tree', '--empty']);
          git([
            'update-index',
            '--add',
            '--cacheinfo',
            '100644',
            object('blob', jsonEncode(inventory)),
            importInventoryPath,
          ]);
          final tree = git(['write-tree']);
          return object(
            'commit',
            'tree $tree\n${parents.map((p) => 'parent $p\n').join()}$identities\n\nfixture\n',
          );
        }

        final intro = commit(full, [importAnchor]);
        final cut = commit(
          variant == 'clean'
              ? full
              : {'base': importAnchor, 'edges': <String, List<String>>{}},
          // An independent untyped branch never saw the credit, so its
          // absence on that side of a merge cannot be a retirement.
          [variant == 'sibling' ? importAnchor : intro],
        );
        final other = commit(full, [intro]);
        final merged = commit(
          full,
          variant == 'reverse' ? [other, cut] : [cut, other],
        );
        git(['update-ref', 'refs/heads/fixture', merged]);
        git(['symbolic-ref', 'HEAD', 'refs/heads/fixture']);
        final active = Inventory.parse(full);
        final errors = compareInventory(
          active,
          Inventory(
            {'$from -> $to'},
            base: importAnchor,
            typePairs: {'$from -> $to'},
          ),
          history: historicalInventories(cwd: root.path),
        );
        if (variant == 'clean' || variant == 'sibling') {
          expect(errors, isEmpty);
        } else {
          expect(
            errors.any(
              (e) =>
                  e.rule == 'baseline-addition' && e.from == from && e.to == to,
            ),
            isTrue,
          );
        }
      } finally {
        root.deleteSync(recursive: true);
      }
    });
  }
}
