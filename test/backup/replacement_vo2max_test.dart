import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/data/db.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'backup_support.dart';

void main() {
  const marker = 'vo2max_pace_guard_v1';
  late BackupEnv env;
  setUpAll(() async => env = await BackupEnv.create('replacement_vo2max.sqlite'));
  tearDownAll(() => env.dispose());
  setUp(() async {
    await env.wipe();
    FlutterSecureStorage.setMockInitialValues({});
    await env.seedData();
    await LocalDb.clearPreGuardVo2maxEstimates();
    await LocalDb.putSession({
      'id': 'w', 'start_ts': 700000, 'end_ts': 700600, 'type': 'run',
      'status': 'done', 'duration_min': 10, 'source': 'manual',
      'device_family': 'gen4', 'created_at': 700000000,
    });
    // No heart-rate rows remain from which to recover this estimate.
    await LocalDb.setSessionVo2max('w', 48.0);
  });
  tearDown(() => LocalDb.debugForceAttachExport = false);

  Future<String> backup({required bool legacy}) async {
    final path = await LocalDb.exportCopy();
    if (legacy) {
      // Older backups already carry the marker, independent of today's export.
      final db = await openDatabase(path, singleInstance: false);
      try {
        await db.insert('sync_cursor',
            {'name': marker, 'value': '1', 'updated_at': 1},
            conflictAlgorithm: ConflictAlgorithm.replace);
      } finally {
        await db.close();
      }
    }
    return path;
  }

  for (final attach in [false, true]) {
    for (final legacy in [false, true]) {
      test('VO2max survives replacement attach=$attach legacy=$legacy', () async {
        LocalDb.debugForceAttachExport = attach;
        final source = await backup(legacy: legacy);
        final live = File((await LocalDb.instance).path);
        await LocalDb.restoreStoreCopy(source, freeBytes: () async => 1 << 30);
        final saved = live.parent.listSync().whereType<File>()
            .singleWhere((file) => file.path.startsWith('${live.path}.newer-'));
        addTearDown(saved.delete);
        expect((await LocalDb.session('w'))?['vo2max_estimate'], 48.0);
        await LocalDb.clearPreGuardVo2maxEstimates();
        expect((await LocalDb.session('w'))?['vo2max_estimate'], 48.0);
      });
    }
  }

  test('merging sessions cannot mark the target as already cleared', () async {
    final source = await backup(legacy: true);
    await env.wipe();
    await LocalDb.importFromDbFile(source);
    expect(await LocalDb.getCursor(marker), isNull);
    final session = await LocalDb.session('w');
    expect(session, isNotNull);
    expect(session!['vo2max_estimate'], isNull);
  });
}
