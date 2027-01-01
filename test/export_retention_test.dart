// Manual database exports used to pile up in temp: every "Export database"
// left another full copy of the health record (and every encrypted export a
// full-size .osbk) that nothing ever deleted.

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/data/export_retention.dart';
import 'package:openstrap_edge/ui2/activity/share.dart' show shareBoundary, sharePng;
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _FakePathProvider extends PathProviderPlatform {
  _FakePathProvider(this.root);
  final String root;
  @override
  Future<String?> getTemporaryPath() async => root;
  @override
  Future<String?> getApplicationSupportPath() async => root;
  @override
  Future<String?> getApplicationDocumentsPath() async => root;
}

Future<File> _touch(Directory dir, String name, {DateTime? at}) async {
  final f = File(p.join(dir.path, name));
  await f.writeAsString('x');
  if (at != null) await f.setLastModified(at);
  return f;
}

List<String> _names(Directory dir) =>
    dir.listSync().map((e) => p.basename(e.path)).toList()..sort();

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  SharedPreferences.setMockInitialValues({});
  group('pruneSharedExports', () {
    late Directory dir;
    setUp(() async => dir = await Directory.systemTemp.createTemp('osx_'));
    tearDown(() async => dir.delete(recursive: true));

    test('keeps the two newest exports, .db and .osbk alike', () async {
      await _touch(dir, 'openstrap_export_1000.db');
      await _touch(dir, 'openstrap_export_2000.db.osbk');
      await _touch(dir, 'openstrap_export_3000.db');
      await _touch(dir, 'openstrap_export_4000.db');
      await _touch(dir, 'openstrap_export_4000.db.osbk');

      await pruneSharedExports(dir);

      expect(_names(dir), [
        'openstrap_export_3000.db',
        'openstrap_export_4000.db',
        'openstrap_export_4000.db.osbk',
      ]);
    });

    test('the export being handed back survives a clock set back', () async {
      await _touch(dir, 'openstrap_export_8000.db');
      await _touch(dir, 'openstrap_export_9000.db');
      // Written after the clock went back, so its stamp ranks oldest.
      final current = await _touch(dir, 'openstrap_export_5000.db');

      await pruneSharedExports(dir, current: current.path);

      expect(_names(dir), [
        'openstrap_export_5000.db',
        'openstrap_export_9000.db',
      ]);
    });

    test('leaves files that are not exports alone', () async {
      await _touch(dir, 'openstrap_export_1.db');
      await _touch(dir, 'openstrap_export_2.db');
      await _touch(dir, 'openstrap_export_3.db');
      await _touch(dir, 'notes.txt');
      await _touch(dir, 'openstrap_export_x.db');

      await pruneSharedExports(dir);

      expect(_names(dir), [
        'notes.txt',
        'openstrap_export_2.db',
        'openstrap_export_3.db',
        'openstrap_export_x.db',
      ]);
    });
  });

  group('pruneLegacyRootExports', () {
    late Directory dir;
    setUp(() async => dir = await Directory.systemTemp.createTemp('osx_'));
    tearDown(() async => dir.delete(recursive: true));

    test('removes stale root copies but not in-flight snapshots', () async {
      final now = DateTime(2026, 10, 17, 12);
      await _touch(dir, 'openstrap_export_1.db',
          at: now.subtract(const Duration(days: 3)));
      await _touch(dir, 'openstrap_export_2.db.osbk',
          at: now.subtract(const Duration(days: 2)));
      await _touch(dir, 'openstrap_export_3.db',
          at: now.subtract(const Duration(minutes: 1)));
      await _touch(dir, 'something_else.db',
          at: now.subtract(const Duration(days: 9)));

      await pruneLegacyRootExports(dir, now: now);

      expect(_names(dir), ['openstrap_export_3.db', 'something_else.db']);
    });
  });

  group('exportCopy(into:)', () {
    late Directory root;
    setUpAll(() async {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
      root = await Directory.systemTemp.createTemp('osx_root_');
      PathProviderPlatform.instance = _FakePathProvider(root.path);
      LocalDb.dbName = 'openstrap_export_retention_test.db';
      final dbDir = await databaseFactory.getDatabasesPath();
      await databaseFactory.deleteDatabase(p.join(dbDir, LocalDb.dbName));
    });
    tearDownAll(() async {
      await LocalDb.close();
      await root.delete(recursive: true);
    });

    test('repeated manual exports stay bounded in their own folder', () async {
      final dir = await sharedExportDir();
      expect(p.dirname(dir.path), root.path);
      final paths = <String>[];
      for (var i = 0; i < 4; i++) {
        final path = await LocalDb.exportCopy(into: dir);
        expect(p.dirname(path), dir.path);
        paths.add(path);
        await pruneSharedExports(dir);
        // Distinct millisecond stamps per export.
        await Future<void>.delayed(const Duration(milliseconds: 3));
      }

      final left = dir.listSync().whereType<File>().map((f) => f.path).toSet();
      expect(left, {paths[2], paths[3]});
      // Nothing landed in the temp root.
      expect(
        root
            .listSync()
            .whereType<File>()
            .where((f) => p.basename(f.path).startsWith('openstrap_export_')),
        isEmpty,
      );
    });
  });

  group('pruneSharedReports', () {
    late Directory dir;
    setUp(() async => dir = await Directory.systemTemp.createTemp('osr_'));
    tearDown(() async => dir.delete(recursive: true));

    test('keeps the two newest locally shared report archives', () async {
      for (final us in [100, 300, 200, 400]) {
        await _touch(dir, 'openstrap_report_$us.zip');
      }
      await _touch(dir, 'openstrap_report_50.db.gz');
      await _touch(dir, 'notes.txt');
      await pruneSharedReports(dir);
      expect(_names(dir), [
        'notes.txt',
        'openstrap_report_300.zip',
        'openstrap_report_400.zip',
        'openstrap_report_50.db.gz',
      ]);
    });

    test('the archive being shared survives a clock set back', () async {
      for (final n in ['openstrap_report_8.zip', 'openstrap_report_9.zip']) {
        await _touch(dir, n);
      }
      // Built after the clock went back, so its stamp ranks oldest.
      final current = await _touch(dir, 'openstrap_report_5.zip');
      await pruneSharedReports(dir, current: current);
      expect(_names(dir), ['openstrap_report_5.zip', 'openstrap_report_9.zip']);
    });
  });

  group('purgeResetFiles', () {
    late Directory dir;
    setUp(() async => dir = await Directory.systemTemp.createTemp('osp_'));
    tearDown(() async => dir.delete(recursive: true));

    test('clears shared copies, staging and rebuilt caches, leaving unrelated files', () async {
      final share = Directory(p.join(dir.path, 'db_share'))..createSync();
      await _touch(share, 'openstrap_export_2.db');
      final csv = Directory(p.join(dir.path, 'openstrap_csv', '9'))
        ..createSync(recursive: true);
      await _touch(csv, 'heart_rate.csv');
      Directory(p.join(dir.path, 'osm_tiles')).createSync();
      final staged = Directory(p.join(dir.path, 'backup_AbC123'))..createSync();
      await _touch(staged, 'snapshot.db.gz');
      // A killed import's unpacked database, and the picker's copies.
      for (final n in [
        'openstrap_restore_AbC123',
        'openstrap_import_AbC123',
        'openstrap_gz_AbC123',
        'openstrap_noopbak_AbC123',
        'openstrap_noopfix_AbC123',
        'file_picker/1797669720000',
      ]) {
        final d = Directory(p.join(dir.path, n))..createSync(recursive: true);
        await _touch(d, 'whole.db');
      }
      for (final n in [
        'openstrap_export_1.db',
        'openstrap_export_1.db.osbk',
        'openstrap_report_7.zip',
        'openstrap_report_8.db.gz',
        'openstrap_slice_9.db',
        'openstrap_days_10.db',
        'openstrap_days_11.db-journal',
        'openstrap_days_12.db-wal',
        'openstrap_days_12.db-shm',
        'restore-1797669720000.db',
        'restore-1797669720000.db-wal',
        'openstrap-report-2026-12-19.pdf',
        'openstrap-ecg-2026-12-18-084200-ecg_1797669720000_1797669750.pdf',
        'openstrap-ecg-2026-12-18-084200-ecg_1797669720000_1797669750.pdf.part',
        'unrelated.db',
      ]) {
        await _touch(dir, n);
      }
      // On mobile both roots can refer to the same private directory.
      await purgeResetFiles(cache: dir, scratch: dir);
      expect(_names(dir), ['unrelated.db']);
    });

    // On Android share_plus copies each shared file into its own cache folder
    // and empties it only when the next share starts.
    test('clears the copy the last share left in the platform cache', () async {
      final cache = Directory(p.join(dir.path, 'cache'))..createSync();
      final system = Directory(p.join(dir.path, 'system'))..createSync();
      final shared = Directory(p.join(cache.path, 'share_plus'))..createSync();
      await _touch(shared, 'openstrap_export_1.db');
      await _touch(shared, 'openstrap.db.unopenable-1');
      await _touch(cache, 'unrelated.db');
      final previous = PathProviderPlatform.instance;
      PathProviderPlatform.instance = _FakePathProvider(cache.path);
      addTearDown(() => PathProviderPlatform.instance = previous);
      await purgeResetFiles(scratch: system);
      expect(_names(cache), ['unrelated.db']);
    });

    test('a failed image write removes only its own staging directory', () async {
      final previous = PathProviderPlatform.instance;
      PathProviderPlatform.instance = _FakePathProvider(dir.path);
      addTearDown(() => PathProviderPlatform.instance = previous);
      final inUse = Directory(p.join(dir.path, 'share_image_existing'))..createSync();
      await _touch(inUse, 'card.png');

      // A directory cannot be opened for writing, even when running as root.
      await expectLater(
        sharePng(ByteData(1), name: '.', origin: Rect.zero),
        throwsA(isA<FileSystemException>()),
      );
      expect(_names(dir), ['share_image_existing']);
      expect(_names(inUse), ['card.png']);
    });

    // The plugin is the real one, down to its platform channel: an image given
    // to it in memory it writes to a random folder nobody can find again.
    testWidgets('clears the image of a shared card', (t) async {
      final cache = Directory(p.join(dir.path, 'cache'))..createSync();
      final system = Directory(p.join(dir.path, 'system'))..createSync();
      final previous = PathProviderPlatform.instance;
      PathProviderPlatform.instance = _FakePathProvider(cache.path);
      addTearDown(() => PathProviderPlatform.instance = previous);
      const sheet = MethodChannel('dev.fluttercommunity.plus/share');
      final shared = <File>[];
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(sheet,
          (call) async {
        final paths = (call.arguments as Map)['paths'] as List;
        shared.addAll([for (final path in paths) File(path as String)]);
        expect(shared.last.lengthSync(), greaterThan(0));
        return 'done';
      });
      addTearDown(() => t.binding.defaultBinaryMessenger
          .setMockMethodCallHandler(sheet, null));

      final card = GlobalKey();
      await t.pumpWidget(RepaintBoundary(
          key: card, child: const ColoredBox(color: Color(0xff336699))));
      await t.runAsync(() async {
        // An imported workout is named by another app.
        for (final name in ['run.png', 'run.png', 'mma_/_boxing.png']) {
          await shareBoundary(card,
              pixelRatio: 1, name: name, origin: Rect.zero);
        }
        expect(shared.map((f) => p.basename(f.path)),
            ['run.png', 'run.png', 'mma_-_boxing.png']);
        expect(shared[0].path, isNot(shared[1].path),
            reason: 'a second share must not rewrite the first one\'s image');
        await _touch(cache, 'unrelated.db');
        await purgeResetFiles(scratch: system);
      });
      expect(_names(cache), ['unrelated.db']);
    });

    test('no screen shares an image from memory', () {
      final callers = Directory('lib')
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) => f.path.endsWith('.dart'))
          .where((f) => f.readAsStringSync().contains('XFile.fromData('))
          .map((f) => f.path);
      expect(callers, isEmpty, reason: 'use sharePng');
    });

    test('sweeps the platform cache and a private system temp', () async {
      final cache = Directory(p.join(dir.path, 'cache'))..createSync();
      final system = Directory(p.join(dir.path, 'system'))..createSync();
      Directory(p.join(cache.path, 'file_picker')).createSync();
      Directory(p.join(system.path, 'openstrap_import_AbC123')).createSync();
      final previous = PathProviderPlatform.instance;
      PathProviderPlatform.instance = _FakePathProvider(cache.path);
      addTearDown(() => PathProviderPlatform.instance = previous);
      // Desktop system temp is shared. Supply a private scratch root.
      await purgeResetFiles(scratch: system);
      expect(_names(cache), isEmpty);
      expect(_names(system), isEmpty);
    });
  });
}
