import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/data/auto_backup.dart';
import 'package:openstrap_edge/data/backup_extras.dart';
import 'package:openstrap_edge/data/manual_export.dart';
import 'package:openstrap_edge/store/core/settings.dart';
import 'package:sqflite_common/sqflite_logger.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'backup_support.dart';

String _id(String raw) => raw;
const _key = 'synthetic_sound';
const _fields = [
  StoredSetting(_key, StoredKind.choice, _id, _id, pointsAtFile: true),
];
const _name = 'private-tone.wav';

class _DiskFull extends DatabaseException {
  _DiskFull() : super('insert failed for $_name');
  @override
  int getResultCode() => 13;
  @override
  Object? get result => null;
}

void main() {
  late BackupEnv env;
  late Directory src, dst;
  late SoundFiles sender, receiver;
  final payload = List.filled(70000, 3);
  File tone(Directory dir) => File('${dir.path}/$_name');
  Future<String> snapshot() =>
      exportSettingsCopy(into: env.root, sounds: sender);
  Future<ImportSummary> restore(String path) =>
      restoreBackupPrefs(path, {}, freshInstall: true, sounds: receiver);

  setUp(() async {
    env = await BackupEnv.create('sound_transport.sqlite');
    src = await Directory(
      '${env.root.path}/private/app/sender',
    ).create(recursive: true);
    dst = await Directory('${src.parent.path}/receiver').create();
    sender = SoundFiles(src, _fields);
    receiver = SoundFiles(dst, _fields);
    await tone(src).writeAsBytes(payload);
    await setPrefs({_key: _name});
  });
  tearDown(() => env.dispose());

  for (final linked in [false, true]) {
    test('ancestor symlink=$linked allows export and restore', () async {
      if (linked) {
        final alias = await Link('${env.root.path}/var').create('private');
        sender = SoundFiles(Directory('${alias.path}/app/sender'), _fields);
        receiver = SoundFiles(Directory('${alias.path}/app/receiver'), _fields);
      }
      final bytes = await sender.selectedBytes();
      final path = await snapshot();
      await setPrefs({});
      final result = await restore(path);
      expect(bytes, payload.length);
      expect(result.report.sounds, {_key: SoundStatus.included});
      expect(await tone(dst).readAsBytes(), payload);
      expect((await allPrefs())[_key], _name);
    });
  }

  test(
    'a link at the sound directory itself blocks export and restore',
    () async {
      final path = await snapshot();
      final a = await Link('${env.root.path}/src').create(src.path);
      final b = await Link('${env.root.path}/dst').create(dst.path);
      sender = SoundFiles(Directory(a.path), _fields);
      receiver = SoundFiles(Directory(b.path), _fields);
      expect(await sender.selectedBytes(), 0);
      final unavailable = await snapshot();
      await setPrefs({});
      expect(
        (await restore(unavailable)).report.sounds[_key],
        SoundStatus.unavailable,
      );
      expect(
        (await restore(path)).report.sounds[_key],
        SoundStatus.unavailable,
      );
      expect(await dst.list().length, 0);
      expect(await allPrefs(), isNot(contains(_key)));
    },
  );

  test(
    'a non-portable selected name is reported without reading a file',
    () async {
      const name = 'morning song.wav';
      await File('${src.path}/$name').writeAsBytes(payload);
      await setPrefs({_key: name});
      expect(await sender.selectedBytes(), 0);
      final path = '${env.root.path}/manifest.sqlite';
      await writeBackupPrefs(path, sounds: sender);
      final db = await openDatabase(
        path,
        readOnly: true,
        singleInstance: false,
      );
      try {
        final rows = await db.query('backup_sounds');
        expect(rows.map((r) => r['state']), ['unavailable']);
        expect(rows.single['digest'], isNull);
        expect(rows.single['bytes'], isNull);
        expect(await db.query('backup_sound_chunks'), isEmpty);
      } finally {
        await db.close();
      }
      await setPrefs({_key: 'local.wav'});
      final r = await restore(path);
      expect(r.report.sounds, {_key: SoundStatus.unavailable});
      expect(r.report.missingFiles, [_key]);
      expect((await allPrefs())[_key], 'local.wav');
      expect(await dst.list().length, 0);
    },
  );

  test(
    'automatic backup keeps the disk-full reason but hides the sound name',
    () async {
      final previous = databaseFactory;
      var injected = false;
      // Inject SQLITE_FULL at the chunk insert without filling the test host.
      // ignore: experimental_member_use
      databaseFactory = SqfliteDatabaseFactoryLogger(
        previous,
        options: SqfliteLoggerOptions(
          type: SqfliteDatabaseFactoryLoggerType.invoke,
          log: (event) {
            if (event is! SqfliteLoggerInvokeEvent) return;
            final args = event.arguments;
            if (args is Map &&
                '${args['sql']}'.startsWith(
                  'INSERT INTO backup_sound_chunks',
                )) {
              injected = true;
              throw _DiskFull();
            }
          },
        ),
      );
      try {
        final result = await runBackup(sounds: sender);
        expect(injected, isTrue);
        expect(result.error, contains('disk is full'));
        expect(result.error, isNot(contains(_name)));
        expect(result.path, isNull);
      } finally {
        databaseFactory = previous;
      }
    },
  );

  test(
    'a missing directory after rename prevents switching the selection',
    () async {
      final path = await snapshot();
      await setPrefs({_key: 'local.wav'});
      final moved = Directory('${dst.path}-moved');
      receiver.debugAfterWrite = (step) {
        if (step == 'publish') dst.renameSync(moved.path);
      };
      final r = await restore(path);
      expect(await tone(moved).readAsBytes(), payload);
      expect(r.report.sounds, {_key: SoundStatus.unavailable});
      expect((await allPrefs())[_key], 'local.wav');
      moved.renameSync(dst.path);
      receiver.debugAfterWrite = null;
      expect((await restore(path)).report.sounds, {_key: SoundStatus.included});
      expect((await allPrefs())[_key], _name);
      expect(await dst.list().length, 1);
    },
  );
}
