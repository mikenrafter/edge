import 'dart:io';
import 'dart:typed_data';

import 'package:analyzer/src/dart/analysis/byte_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import '../../tool/borders/environment.dart';
import '../../tool/borders/summary_store.dart';

void main() {
  group('local analyzer summaries', () {
    late Directory root;
    late File lock;
    late File config;
    setUp(() {
      root = Directory.systemTemp.createTempSync('border-cache-');
      addTearDown(() => root.delete(recursive: true));
      lock = File('${root.path}/pubspec.lock')..writeAsStringSync('lock A');
      config = File('${root.path}/.dart_tool/package_config.json')
        ..createSync(recursive: true)
        ..writeAsStringSync('{"flutterVersion":"3.41.6"}');
    });

    String? path(Map<String, String> env, {String dart = '3.11.4'}) =>
        analyzerCachePath(env, root: root, dartVersion: dart);

    test(
      'default key follows the Flutter and Dart versions and lock bytes',
      () {
        final base = path({})!;
        expect(
          p.isWithin(
            p.join(root.path, '.dart_tool', 'border_analyzer_cache'),
            base,
          ),
          isTrue,
        );
        expect(path({}), base);
        expect(path({}, dart: '3.11.5'), isNot(base));
        config.writeAsStringSync('{"flutterVersion":"3.41.7"}');
        expect(path({}), isNot(base));
        config.writeAsStringSync('{"flutterVersion":"3.41.6"}');
        lock.writeAsStringSync('lock B');
        expect(path({}), isNot(base));
      },
    );

    test('an explicit directory wins unless memory-only is requested', () {
      const override = {'BORDER_ANALYZER_CACHE': 'trusted'};
      expect(path(override), 'trusted');
      expect(path({'BORDER_ANALYZER_MEMORY_ONLY': '1'}), isNull);
      expect(path({...override, 'BORDER_ANALYZER_MEMORY_ONLY': '1'}), isNull);
    });

    test('CI only uses an explicitly provisioned cache', () {
      for (final variable in ['CI', 'GITHUB_ACTIONS']) {
        expect(path({variable: ''}), isNull);
        expect(
          path({variable: 'true', 'BORDER_ANALYZER_CACHE': 'ci-cache'}),
          'ci-cache',
        );
      }
    });
  });

  test('restored bytes must belong to this exact analyzer key', () {
    final disk = MemoryByteStore();
    final bytes = Uint8List.fromList([1, 2, 3]);
    SummaryStore(disk).putGet('old.linked', bytes);
    expect(SummaryStore(disk).get('old.linked'), bytes);

    // A different, valid record can pass the backing store's checksum.
    disk.putGet('new.linked', disk.get('old.linked')!);
    expect(SummaryStore(disk).get('new.linked'), isNull);
    disk.putGet('old', disk.get('old.linked')!);
    expect(SummaryStore(disk).get('old'), isNull);
  });

  test('missing, truncated and corrupt summaries are misses', () {
    final disk = MemoryByteStore();
    const key = 'unit.unlinked2';
    expect(SummaryStore(disk).get(key), isNull);
    SummaryStore(disk).putGet(key, Uint8List.fromList([1, 2, 3]));
    final saved = disk.get(key)!;
    saved.last ^= 1;
    expect(SummaryStore(disk).get(key), isNull);
    disk.putGet(key, Uint8List(2));
    expect(SummaryStore(disk).get(key), isNull);
  });
}
