import 'dart:io';
import 'dart:async';
import 'package:openstrap_edge/sync/background_sync.dart' show syncPairedSensors;
import 'package:openstrap_edge/state/app_state.dart';
import 'dart:convert';
import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:openstrap_edge/app_owners.dart';
import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/store/store_gate.dart';
import 'package:openstrap_edge/store/core/store_state.dart';
import 'package:openstrap_edge/store/core/derivation_identity.dart';
import 'package:openstrap_edge/store/core/restore_copy.dart'
    show installStoreCopy, recoverStoreCopy, CopyAvailability;

const _newerSchema = LocalDb.schemaVersion + 1;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  late String live, copy;
  late AppOwners owners;
  final gate = StoreGate();
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });
  Future<Database> file(
    String path,
    int version,
    int algo,
    String value,
  ) async {
    final db = await openDatabase(path, singleInstance: false);
    await db.setVersion(version);
    await db.execute(
      'CREATE TABLE build_line (line TEXT PRIMARY KEY, main_schema INTEGER, main_algo INTEGER, our_algo INTEGER)',
    );
    await db.insert('build_line', {
      'line': 'rebuild',
      'main_schema': 66,
      'main_algo': 158,
      'our_algo': algo,
    });
    await db.execute('CREATE TABLE proof (value TEXT)');
    await db.insert('proof', {'value': value});
    return db;
  }

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('store-restore-');
    await databaseFactory.setDatabasesPath(dir.path);
    LocalDb.dbName = 'live.sqlite';
    live = p.join(dir.path, LocalDb.dbName);
    copy = p.join(dir.path, 'backup.sqlite');
    await (await file(copy, 97, 159, 'copy')).close();
    owners = buildOwners();
  });
  tearDown(() async {
    await LocalDb.close();
    await owners.close();
    await dir.delete(recursive: true);
  });
  void expectNoInspectionSidecars() {
    expect(File('$live.restoring-wal').existsSync(), isFalse);
    expect(File('$live.restoring-shm').existsSync(), isFalse);
  }

  for (final damage in ['intact', 'empty', 'short', 'header']) {
    test('R2 selected copy $damage is rechecked before restore note and reopen', () async {
      await databaseFactory.deleteDatabase(copy);
      LocalDb.dbName = p.basename(copy);
      final backup = await LocalDb.instance;
      await backup.insert('sync_cursor', {
        'name': 'backup-proof', 'value': '42', 'updated_at': 1,
      });
      await LocalDb.close();
      LocalDb.dbName = p.basename(live);
      final newer = await file(live, _newerSchema, 160, 'newer-main');
      await newer.rawQuery('PRAGMA journal_mode=WAL');
      await newer.rawQuery('PRAGMA wal_autocheckpoint=0');
      await newer.insert('proof', {'value': 'newer-wal-only'});
      final triplet = {
        for (final suffix in ['', '-wal', '-shm'])
          suffix: File('$live$suffix').readAsBytesSync(),
      };
      await newer.close();
      for (final e in triplet.entries) {
        File('$live${e.key}').writeAsBytesSync(e.value, flush: true);
      }
      expect(await copyAvailability(copy), CopyAvailability.opensHere);
      if (damage == 'empty') await File(copy).writeAsBytes([]);
      if (damage == 'short') await File(copy).writeAsBytes([1, 2, 3]);
      if (damage == 'header') await File(copy).writeAsBytes(List.filled(100, 0));
      final steps = <String>[];
      final restore = gate.restoreCopy(copy,
          freeBytes: () async => 1 << 30, afterStep: (step) async { steps.add(step); });
      if (damage == 'intact') {
        await restore;
        expect(await gate.open(), isA<StoreOpen>());
        expect(await LocalDb.getCursorInt('backup-proof'), 42);
      } else {
        await expectLater(restore, throwsA(isA<StoreRefused>()
            .having((e) => e.state, 'reason', isA<StoreUnknown>())));
        expect(steps, ['room', 'staged']);
        expect(File('$live.restore-note').existsSync(), isFalse);
        for (final suffix in ['', '-wal']) {
          expect(File('$live$suffix').readAsBytesSync(), triplet[suffix]);
        }
        expect(await gate.open(), isA<StoreNewerThanApp>());
        expect(File('$live.restore-note').existsSync(), isFalse);
        expect(File('$live.restoring').existsSync(), isFalse);
        expect(dir.listSync().where((f) => f.path.contains('.newer-')), isEmpty);
        for (final suffix in ['', '-wal']) {
          expect(File('$live$suffix').readAsBytesSync(), triplet[suffix]);
        }
      }
    });
  }
  Future<void> expectRestoring() async {
    await expectLater(LocalDb.instance,throwsA(isA<StoreRefused>().having(
        (e)=>e.state.runtimeType.toString(),'typed refusal','StoreRestoring')));
  }
  for(final outcome in ['success','refusal','timeout','throw']) {
    test('S2 restore reservation clears after $outcome and paired sync skips', () async {
      await databaseFactory.deleteDatabase(copy);
      LocalDb.dbName=p.basename(copy);await LocalDb.instance;await LocalDb.close();
      LocalDb.dbName=p.basename(live);
      await (await file(live, _newerSchema, 160,'newer')).close();
      if(outcome=='refusal') {
        final db=await openDatabase(copy,singleInstance:false);
        await db.update('build_line',{'our_algo': kAlgoVersion + 1});await db.close();
      }
      Object? error;
      try {
        await gate.restoreCopy(copy,freeBytes:()async=>1<<30,afterStep:(step)async {
          if(step=='staged') {
            await expectRestoring();
            await syncPairedSensors(); // shared by headless completion and Home.
            final app=AppState.forTesting();
            try {await app.refreshSensors();} finally {app.dispose();}
            if(outcome=='timeout') throw TimeoutException('test deadline');
          }
          if(outcome=='throw' && step=='move-main') throw StateError('test interruption');
        });
      } catch(e) {error=e;}
      switch(outcome) {
        case 'success': expect(error,isNull);
        case 'refusal': expect(error,isA<StoreRefused>());
        case 'timeout': expect(error,isA<TimeoutException>());
        case 'throw': expect(error,isA<StateError>());
      }
      final state=await gate.open();
      expect(state.runtimeType.toString(),isNot('StoreRestoring'));
      if(outcome=='success' || outcome=='throw') expect(state,isA<StoreOpen>());
    });
  }
  test('S2 caller deadline cannot clear the live restore reservation', () async {
    await (await file(live, _newerSchema, 160,'newer')).close();
    final entered=Completer<void>(),release=Completer<void>();
    final restore=gate.restoreCopy(copy,freeBytes:()async=>1<<30,afterStep:(step)async {
      if(step=='checked') {entered.complete();await release.future;}
    });
    final underlying=expectLater(restore,completes);
    await entered.future;
    try {
      await expectLater(restore.timeout(const Duration(milliseconds:5)),throwsA(isA<TimeoutException>()));
      await expectRestoring();
    } finally {release.complete();await underlying;}
    expect((await gate.open()).runtimeType.toString(),isNot('StoreRestoring'));
  });
  for(final phase in ['checked','note']) {
    test('S2 vanished stage after $phase never moves the live set', () async {
      await (await file(live, _newerSchema, 160,'newer')).close();
      final original=File(live).readAsBytesSync();
      await expectLater(gate.restoreCopy(copy,freeBytes:()async=>1<<30,afterStep:(step)async {
        if(step==phase) await File('$live.restoring').delete();
      }),throwsStateError);
      expect(File(live).readAsBytesSync(),original);
      expect(dir.listSync().where((f)=>f.path.contains('.newer-')),isEmpty);
    });
  }
  for(final overlap in [false,true]) {
    test('S2 restore concurrent device read=$overlap preserves live file', () async {
      await (await file(live, _newerSchema, 160,'newer')).close();
      final original=File(live).readAsBytesSync();
      await gate.restoreCopy(copy,freeBytes:()async=>1<<30,afterStep:(step)async {
        if(overlap && step=='checked') {
          try {await LocalDb.deviceRows();} on StoreRefused catch (_) {}
        }
      });
      expect(File(live).existsSync(),isTrue);
      final saved=dir.listSync().whereType<File>().where((f)=>f.path.contains('.newer-')).single;
      expect(saved.readAsBytesSync(),original);
      expect(File(live).readAsBytesSync(),File(copy).readAsBytesSync());
    });
  }
  for (final stop in [
    'room',
    'staged',
    'checked',
    'note',
    'move-main',
    'move-wal',
    'move-shm',
    'move-journal',
    'installed',
    'cleared',
  ]) {
    test(
      'D2 restore interruption after $stop preserves newer WAL writes',
      () async {
        final newer = await file(live, _newerSchema, 160, 'newer-main');
        await newer.rawQuery('PRAGMA journal_mode=WAL');
        await newer.rawQuery('PRAGMA wal_autocheckpoint=0');
        await newer.insert('proof', {'value': 'newer-wal-only'});
        expect(File('$live-wal').lengthSync(), greaterThan(0));
        // A simulated process death cannot checkpoint on close afterwards.
        // Preserve its exact live triplet, close the handle, then put it back.
        final triplet = {
          for (final suffix in ['', '-wal', '-shm'])
            suffix: File('$live$suffix').readAsBytesSync(),
        };
        await newer.close();
        for (final e in triplet.entries) {
          File('$live${e.key}').writeAsBytesSync(e.value, flush: true);
        }
        final original = File(p.join(dir.path, 'original.sqlite'));
        original.writeAsBytesSync(triplet['']!);
        final mainOnly = await openDatabase(
          original.path,
          readOnly: true,
          singleInstance: false,
        );
        expect((await mainOnly.query('proof')).map((r) => r['value']), [
          'newer-main',
        ]);
        await mainOnly.close();
        await expectLater(
          gate.restoreCopy(
            copy,
            freeBytes: () async => 1 << 30,
            afterStep: (step) async {
              if (step == stop) throw StateError('process death');
            },
          ),
          throwsStateError,
        );
        await recoverStoreCopy(live);
        expect(File(live).existsSync(), isTrue);
        expect(File(live).lengthSync(), greaterThan(100));
        final notes = dir
            .listSync()
            .whereType<File>()
            .where(
              (f) =>
                  f.path.contains('.newer-') &&
                  !f.path.endsWith('-wal') &&
                  !f.path.endsWith('-shm'),
            )
            .toList();
        final newerPath = notes.isEmpty ? live : notes.single.path;
        // SQLite can rebuild the index. The committed pages must survive.
        for (final suffix in ['', '-wal']) {
          expect(File('$newerPath$suffix').readAsBytesSync(), triplet[suffix]);
        }
        final saved = await openDatabase(
          newerPath,
          readOnly: true,
          singleInstance: false,
        );
        expect((await saved.query('proof')).map((r) => r['value']), [
          'newer-main',
          'newer-wal-only',
        ]);
        await saved.close();
        if (notes.isNotEmpty) {
          expect(File('$live-wal').existsSync(), isFalse);
          final restored = await openDatabase(
            live,
            readOnly: true,
            singleInstance: false,
          );
          expect((await restored.query('proof')).single['value'], 'copy');
          await restored.close();
        }
        expect(File('$live.restore-note').existsSync(), isFalse);
        expect(File('$live.restoring').existsSync(), isFalse);
      },
    );
  }
  test('D2 too-new algo in selected copy refuses before a rename', () async {
    await (await file(live, _newerSchema, 160, 'live')).close();
    final db = await openDatabase(copy, singleInstance: false);
    await db.update('build_line', {'our_algo': kAlgoVersion + 1});
    await db.close();
    final before = File(live).readAsBytesSync();
    await expectLater(
      gate.restoreCopy(copy, freeBytes: () async => 1 << 30),
      throwsA(isA<StoreRefused>()),
    );
    expect(File(live).readAsBytesSync(), before);
    expect(dir.listSync().any((f) => f.path.contains('.newer-')), isFalse);
  });
  test('D2 recovery conflict refuses without quarantine or replacement', () async {
    await (await file(live, _newerSchema, 160,'live')).close();
    final saved='$live.newer-$_newerSchema-conflict';
    await File(live).copy(saved);
    await File(copy).copy('$live.restoring');
    await File('$live.restore-note').writeAsString(jsonEncode({'newer':saved}),flush:true);
    final original=File(live).readAsBytesSync();
    expect(await gate.open(),isA<StoreUnknown>());
    expect(File(live).readAsBytesSync(),original);
    expect(LocalDb.lastRebuild,isNull);
    expect(File('$live.restoring').existsSync(),isTrue);
  });
  test('D2 insufficient room leaves the live file unchanged', () async {
    await (await file(live, _newerSchema, 160, 'live')).close();
    final before = File(live).readAsBytesSync();
    await expectLater(
      gate.restoreCopy(copy, freeBytes: () async => 0),
      throwsStateError,
    );
    expect(File(live).readAsBytesSync(), before);
  });
  for (final refuse in [false, true]) {
    test('restore clears inspection sidecars on refusal=$refuse', () async {
      await (await file(live, _newerSchema, 160, 'newer')).close();
      final restore = installStoreCopy(
        live,
        copy,
        freeBytes: () async => 1 << 30,
        inspect: (staged) async {
          // SQLite may leave both on closing a read-only WAL connection.
          await File('$staged-wal').create();
          await File('$staged-shm').create();
          return refuse ? const StoreUnknown() : null;
        },
        afterStep: (step) async {
          if (step == 'note') expectNoInspectionSidecars();
        },
      );
      if (refuse) {
        await expectLater(restore, throwsA(isA<StoreRefused>()));
      } else {
        await restore;
      }
      expectNoInspectionSidecars();
    });
  }
  for (final noted in [false, true]) {
    test('recovery clears inspection sidecars with note=$noted', () async {
      await (await file(live, _newerSchema, 160, 'newer')).close();
      await File(copy).copy('$live.restoring');
      await File('$live.restoring-wal').create();
      await File('$live.restoring-shm').create();
      if (noted) {
        await File('$live.restore-note').writeAsString(
          jsonEncode({'newer': '$live.newer-$_newerSchema-saved'}),
        );
      }
      await recoverStoreCopy(live);
      expectNoInspectionSidecars();
      expect(File('$live.restoring').existsSync(), isFalse);
      expect(File('$live.restore-note').existsSync(), isFalse);
    });
  }
  test('a partial temporary note never authorizes installation', () async {
    await (await file(live, _newerSchema, 160, 'newer')).close();
    final original = await File(live).readAsBytes();
    await File(copy).copy('$live.restoring');
    final temporary = File('$live.restore-note.tmp');
    await temporary.writeAsString('{"newer":');
    await recoverStoreCopy(live);
    expect(await temporary.exists(), isFalse);
    expect(await File('$live.restoring').exists(), isFalse);
    expect(await File(live).readAsBytes(), original);
  });

  test('resume moves the rollback journal with the newer file', () async {
    await (await file(live, _newerSchema, 160, 'newer')).close();
    await File('$live-journal').writeAsString('rollback pages');
    await expectLater(
      gate.restoreCopy(
        copy,
        freeBytes: () async => 1 << 30,
        afterStep: (step) async {
          if (step == 'move-main') throw StateError('interrupted');
        },
      ),
      throwsStateError,
    );
    final saved = jsonDecode(await File('$live.restore-note').readAsString());
    await recoverStoreCopy(live);
    expect(await File('$live-journal').exists(), isFalse);
    expect(
      await File("${saved['newer']}-journal").readAsString(),
      'rollback pages',
    );
    expect(await File(live).readAsBytes(), await File(copy).readAsBytes());
  });

  test('D2 zipped offering reads its SQLite header', () async {
    final zip = Archive()
      ..addFile(
        ArchiveFile.bytes('backup.sqlite', File(copy).readAsBytesSync()),
      );
    final zipped = p.join(dir.path, 'copy.zip');
    await File(zipped).writeAsBytes(ZipEncoder().encode(zip));
    expect(await copyAvailability(zipped), CopyAvailability.opensHere);
    expect(
      await copyAvailability(zipped, locked: true),
      CopyAvailability.unknown,
    );
  });
  test('D2 header availability has opens, newer, and locked states', () async {
    await (await file(live, _newerSchema, 160, 'newer')).close();
    expect(await copyAvailability(copy), CopyAvailability.opensHere);
    expect(await copyAvailability(live), CopyAvailability.newer);
    expect(
      await copyAvailability(copy, locked: true),
      CopyAvailability.unknown,
    );
  });
}
