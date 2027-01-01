import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/data/auto_backup.dart';
import 'package:openstrap_edge/data/backup_extras.dart';
import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/data/manual_export.dart';
import 'package:openstrap_edge/import/backup_crypto.dart';
import 'package:openstrap_edge/store/core/settings.dart';
import 'package:shared_preferences/shared_preferences.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'backup_support.dart';

String _id(String s) => s;
const _key = 'fixture.wake';
const _other = 'fixture.nap';
const _settings = [
  StoredSetting(_key, StoredKind.choice, _id, _id, pointsAtFile: true),
  StoredSetting(_other, StoredKind.choice, _id, _id, pointsAtFile: true),
];
const _name = 'private.wav';
final _payload = List.generate(131103, (i) => i % 251);
const _old = [7, 4, 2];

class _Refuse extends InMemorySharedPreferencesStore {
  _Refuse() : super.empty();
  bool refuse = false;

  @override
  Future<bool> setValue(String type, String key, Object value) async =>
      refuse && key.endsWith(_key) ? false : super.setValue(type, key, value);
}

void main() {
  late BackupEnv env;
  late Directory src, dst;
  late SoundFiles sender, receiver;

  File file(Directory dir, String name) => File('${dir.path}/$name');
  Future<String> settings({bool include = true}) => exportSettingsCopy(
    into: env.root,
    sounds: sender,
    includeSounds: include,
  );
  Future<ImportSummary> restore(String path, {bool fresh = true}) =>
      restoreBackupPrefs(path, {}, freshInstall: fresh, sounds: receiver);
  Future<void> edit(String path, List<String> sql) async {
    final db = await openDatabase(path, singleInstance: false);
    try {
      for (final statement in sql) {
        await db.execute(statement);
      }
    } finally {
      await db.close();
    }
  }

  setUp(() async {
    env = await BackupEnv.create('d7c_live.sqlite');
    src = await env.root.createTemp('sender');
    dst = await env.root.createTemp('receiver');
    sender = SoundFiles(src, _settings);
    receiver = SoundFiles(dst, _settings);
    await file(src, _name).writeAsBytes(_payload);
    await file(src, 'unused.wav').writeAsString('unselected fixture bytes');
    await setPrefs({_key: _name, 'theme_choice': 'dark'});
  });
  tearDown(() async {
    LocalDb.debugForceAttachExport = false;
    LocalDb.debugRowByRowMerge = false;
    LocalDb.debugBeforePageCommit = null;
    await env.dispose();
  });

  test('manual_default_and_automatic_include_referenced_sounds', () async {
    await setPrefs({_key: _name, _other: _name});
    expect(await sender.selectedBytes(), _payload.length);
    for (final attach in [false, true]) {
      LocalDb.debugForceAttachExport = attach;
      final path = await LocalDb.exportCopy(sounds: sender);
      expectNoSecretIn(path, ['unused.wav', 'unselected fixture bytes']);
      final db = await openDatabase(
        path,
        readOnly: true,
        singleInstance: false,
      );
      try {
        final metadata = (await db.query('backup_sounds')).single;
        expect(metadata['version'], 1);
        expect(metadata['bytes'], _payload.length);
        expect(metadata['name'], _name);
        final parts = await db.query('backup_sound_chunks', orderBy: 'seq');
        expect(parts.map((r) => (r['data'] as List).length), [
          65536,
          65536,
          31,
        ]);
      } finally {
        await db.close();
      }
      expect(
        await tablesOf(
          await LocalDb.exportCopy(sounds: sender, includePrefs: false),
        ),
        isNot(contains('backup_sounds')),
      );
    }
  });

  for (final mode in ['settings', 'encrypted', 'automatic', 'full']) {
    test(
      '$mode restores the verified sound before changing preferences',
      () async {
        var path = switch (mode) {
          'automatic' => (await runBackup(sounds: sender)).path!,
          'full' => await LocalDb.exportCopy(sounds: sender),
          _ => await settings(),
        };
        if (mode == 'encrypted') {
          final enc = '${env.root.path}/encrypted.osbk';
          await encryptBackupFile(
            File(path),
            File(enc),
            'fixture',
            iterations: 1000,
          );
          path = '${env.root.path}/plain.sqlite';
          await decryptBackupFile(File(enc), File(path), 'fixture');
        }
        await env.wipe();
        LocalDb.debugRowByRowMerge = mode == 'full';
        final p = RestoreProgress();
        final summary = await LocalDb.importFromDbFile(
          path,
          sounds: receiver,
          progress: p,
        );
        expect(summary.report.sounds, {_key: SoundStatus.included});
        expect(summary.report.filesOmitted, false);
        expect(summary.report.missingFiles, isEmpty);
        expect(summary.keysWritten, {_key, 'theme_choice'});
        expect(summary.report.restored, {'settings': 2});
        expect(p.report.sounds, summary.report.sounds);
        expect((await allPrefs())[_key], _name);
        expect(await file(dst, _name).readAsBytes(), _payload);
        expect(await dst.list().length, 1);
        expect(
          await tablesOf((await LocalDb.instance).path),
          isNot(contains('backup_sound_chunks')),
        );
      },
    );
  }

  for (final mode in ['full', 'settings']) {
    test('deliberate omission stays separate on $mode', () async {
      final path = mode == 'full'
          ? await LocalDb.exportCopy(sounds: sender, includeSounds: false)
          : await settings(include: false);
      await setPrefs({_key: 'mine.wav'});
      await file(dst, 'mine.wav').writeAsBytes(_old);
      final result = await restore(path);
      expect(result.report.filesOmitted, true);
      expect(result.report.sounds, {_key: SoundStatus.omitted});
      expect(result.report.missingFiles, isEmpty);
      expect(result.keysWritten, {'theme_choice'});
      expect((await allPrefs())[_key], 'mine.wav');
      final db = await openDatabase(path, singleInstance: false);
      try {
        expect(await db.query('backup_sound_chunks'), isEmpty);
      } finally {
        await db.close();
      }
    });
  }

  test('omitted_missing_corrupt_and_legacy_are_distinct', () async {
    await file(src, _name).delete();
    final path = (await runBackup(sounds: sender)).path!;
    await env.wipe();
    final result = await LocalDb.importFromDbFile(path, sounds: receiver);
    expect(result.report.filesOmitted, false);
    expect(result.report.sounds, {_key: SoundStatus.unavailable});
    expect(result.report.missingFiles, [_key]);
    expect(result.keysWritten, {'theme_choice'});
    expect(result.report.missingFiles.toString(), isNot(contains(_name)));
    await setPrefs({});
    final blank = await restore(await settings());
    expect(blank.report.sounds, isEmpty);
    expect(blank.report.missingFiles, isEmpty);
    expect(blank.report.filesOmitted, false);
  });

  test(
    'legacy unknown never replaces a working selection with a dangling name',
    () async {
      final legacy = await exportSettingsCopy(into: env.root);
      await setPrefs({_key: 'mine.wav'});
      await file(dst, 'mine.wav').writeAsBytes(_old);
      final result = await restore(legacy);
      expect(result.report.sounds, {_key: SoundStatus.legacy});
      expect(result.report.filesOmitted, isNull);
      expect(result.report.missingFiles, [_key]);
      expect((await allPrefs())[_key], 'mine.wav');
      await setPrefs({});
      await file(dst, _name).writeAsBytes(_payload);
      expect((await restore(legacy)).report.missingFiles, isEmpty);
      expect((await allPrefs())[_key], _name);
    },
  );

  for (final entry in <String, List<String>>{
    'wrong digest': ["UPDATE backup_sounds SET digest='wrong'"],
    'payload damage': [
      'UPDATE backup_sound_chunks SET data=zeroblob(31) WHERE seq=2',
    ],
    'missing chunk': ['DELETE FROM backup_sound_chunks WHERE seq=0'],
    'extra chunk': [
      "INSERT INTO backup_sound_chunks(name,seq,data) VALUES('$_name',3,x'01')",
    ],
    'too long': [
      'UPDATE backup_sound_chunks SET data=zeroblob(65537) WHERE seq=0',
    ],
    'short': ['UPDATE backup_sounds SET bytes=1'],
    'oversize': ['UPDATE backup_sounds SET bytes=2147483647'],
    'unsupported version': ['UPDATE backup_sounds SET version=999'],
    'missing manifest entry': ['DELETE FROM backup_sounds'],
    'duplicate manifest': [
      'ALTER TABLE backup_sounds RENAME TO old',
      'CREATE TABLE backup_sounds AS SELECT * FROM old UNION ALL SELECT * FROM old',
    ],
    'duplicate chunk': [
      'ALTER TABLE backup_sound_chunks RENAME TO old',
      'CREATE TABLE backup_sound_chunks AS SELECT * FROM old UNION ALL SELECT * FROM old WHERE seq=1',
    ],
    'duplicate setting': [
      'ALTER TABLE backup_prefs RENAME TO old',
      "CREATE TABLE backup_prefs AS SELECT * FROM old UNION ALL SELECT * FROM old WHERE key='$_key'",
    ],
  }.entries) {
    test('refuses ${entry.key} and restores other preferences', () async {
      final path = await settings();
      await edit(path, entry.value);
      await setPrefs({_key: 'mine.wav'});
      await file(dst, 'mine.wav').writeAsBytes(_old);
      final result = await restore(path);
      expect(result.report.sounds, {_key: SoundStatus.corrupt});
      expect(result.report.missingFiles, [_key]);
      expect(result.keysWritten, {'theme_choice'});
      expect((await allPrefs())[_key], 'mine.wav');
      expect(await dst.list().length, 1);
    });
  }

  test('unsafe names and links cannot transport or publish bytes', () async {
    final outside = file(env.root, 'outside.wav');
    await outside.writeAsBytes(_old);
    final path = await settings();
    for (final name in [
      '../outside.wav',
      outside.path,
      r'..\outside.wav',
      '.',
      'a/../b',
      'a\u0000.wav',
    ]) {
      final db = await openDatabase(path, singleInstance: false);
      await db.update(
        'backup_prefs',
        {'value': name},
        where: 'key=?',
        whereArgs: [_key],
      );
      await db.update('backup_sounds', {'name': name});
      await db.update('backup_sound_chunks', {'name': name});
      await db.close();
      await setPrefs({});
      expect((await restore(path)).report.sounds[_key], SoundStatus.corrupt);
      expect(await dst.list().length, 0);
    }
    await setPrefs({_key: _name});
    final safe = await settings();
    await file(src, _name).delete();
    await Link(file(src, _name).path).create(outside.path);
    final unsafe = await settings();
    await setPrefs({});
    expect(
      (await restore(unsafe)).report.sounds[_key],
      SoundStatus.unavailable,
    );
    await Link(file(dst, _name).path).create(outside.path);
    expect((await restore(safe)).keysWritten, isNot(contains(_key)));
    expect(await outside.readAsBytes(), _old);
    expect(await dst.list().length, 1);
    final alias = await Link('${env.root.path}/alias').create(dst.path);
    receiver = SoundFiles(Directory(alias.path), _settings);
    expect((await restore(safe)).keysWritten, isNot(contains(_key)));
    expect(await outside.readAsBytes(), _old);
  });

  test(
    'local winners and erased selections cause no file write or missing warning',
    () async {
      final path = await settings();
      await setPrefs({_key: 'mine.wav'});
      final kept = await restore(path, fresh: false);
      expect(kept.report.missingFiles, isEmpty);
      expect(kept.keysWritten, {'theme_choice'});
      final skipped = await restoreBackupPrefs(
        path,
        {},
        freshInstall: true,
        sounds: receiver,
        acceptSelection: (key, value) async => key != _key,
      );
      expect(skipped.report.missingFiles, isEmpty);
      expect(await dst.list().length, 0);
      expect((await allPrefs())[_key], 'mine.wav');
      await setPrefs({});
      expect((await restore(path)).report.sounds[_key], SoundStatus.included);
    },
  );

  test('file_restore_handles_collisions_and_interrupted_publication', () async {
    final path = await settings();
    for (var stop = 1; stop <= 7; stop++) {
      dst = await env.root.createTemp('stop');
      receiver = SoundFiles(dst, _settings);
      await file(dst, _name).writeAsBytes(_old);
      await setPrefs({_key: _name});
      var writes = 0;
      receiver.debugAfterWrite = (step) {
        if (++writes == stop) throw StateError('restart');
      };
      await expectLater(restore(path), throwsStateError);
      await LocalDb.close();
      final selected = (await allPrefs())[_key] as String;
      expect(
        await file(dst, selected).readAsBytes(),
        stop == 7 ? _payload : _old,
      );
      receiver = SoundFiles(dst, _settings);
      final result = await restore(path);
      expect(result.keysWritten, contains(_key));
      final newName = (await allPrefs())[_key] as String;
      expect(newName, isNot(_name));
      expect(await file(dst, _name).readAsBytes(), _old);
      expect(await file(dst, newName).readAsBytes(), _payload);
      expect(await dst.list().length, 2);
      expect((await restore(path)).report.missingFiles, isEmpty);
      expect((await allPrefs())[_key], newName);
      expect(await dst.list().length, 2);
    }
  });

  test('space failure leaves no staging or broken selection', () async {
    final path = await settings();
    await setPrefs({_key: 'mine.wav'});
    await file(dst, 'mine.wav').writeAsBytes(_old);
    receiver.debugAfterWrite = (step) {
      if (step == 'chunk') throw FileSystemException('full', _name);
    };
    final result = await restore(path);
    expect(result.report.missingFiles, [_key]);
    expect(result.report.sounds, {_key: SoundStatus.unavailable});
    expect((await allPrefs())[_key], 'mine.wav');
    expect(await dst.list().length, 1);
  });

  test(
    'preference refusal keeps the working choice in cache and on disk',
    () async {
      final path = await settings();
      final store = _Refuse();
      SharedPreferencesStorePlatform.instance = store;
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_key, 'mine.wav');
      await file(dst, 'mine.wav').writeAsBytes(_old);
      store.refuse = true;
      await expectLater(restore(path), throwsStateError);
      expect(prefs.getString(_key), 'mine.wav');
      expect((await allPrefs())[_key], 'mine.wav');
      store.refuse = false;
      expect((await restore(path)).keysWritten, contains(_key));
      expect(await dst.list().length, 2);
    },
  );

  test(
    'diagnostic and replacement copies strip both backup-only tables',
    () async {
      final db = await LocalDb.instance;
      for (final name in ['backup_sounds', 'backup_sound_chunks']) {
        await db.execute('CREATE TABLE $name (payload TEXT)');
        await db.insert(name, {'payload': 'private fixture sound bytes'});
      }
      for (final attach in [false, true]) {
        LocalDb.debugForceAttachExport = attach;
        final path = await LocalDb.exportCopy(
          includePrefs: false,
          sounds: sender,
        );
        expect(
          (await tablesOf(path)).where((t) => t.startsWith('backup_sound')),
          isEmpty,
        );
        expectNoSecretIn(path, ['private fixture sound bytes']);
      }
      final path = await LocalDb.exportCopy(sounds: sender);
      await db.setVersion(LocalDb.schemaVersion + 1);
      await LocalDb.close();
      await LocalDb.restoreStoreCopy(path, freeBytes: () async => 1 << 30);
      final live = File(db.path);
      addTearDown(() async {
        for (final item in live.parent.listSync().whereType<File>()) {
          if (item.path.startsWith('${live.path}.newer-')) await item.delete();
        }
      });
      expect(
        (await tablesOf(live.path)).where((t) => t.startsWith('backup_sound')),
        isEmpty,
      );
      expect(
        await tablesOf(path),
        containsAll(['backup_sounds', 'backup_sound_chunks']),
      );
    },
  );

  test(
    'committed pages still restore settings and sounds on merge failure',
    () async {
      await env.seedData();
      final db = await LocalDb.instance;
      await db.insert('baselines', {
        'key': 'movement_floor',
        'payload_json': '{}',
        'updated_at': 1,
      });
      final path = await LocalDb.exportCopy(sounds: sender);
      await env.wipe();
      final progress = RestoreProgress();
      LocalDb.debugBeforePageCommit = (_) async {
        if (progress.phase == 'baselines') throw StateError('stop');
      };
      await expectLater(
        LocalDb.importFromDbFile(path, sounds: receiver, progress: progress),
        throwsStateError,
      );
      expect(progress.committed, isTrue);
      expect(progress.settings?.report.sounds, {_key: SoundStatus.included});
      expect(progress.settingsError, isNull);
      expect(await file(dst, _name).readAsBytes(), _payload);
      expect((await allPrefs())[_key], _name);
    },
  );

  test('a retry removes only a reserved regular staging file', () async {
    final path = await settings();
    await setPrefs({});
    final stale = file(dst, '.openstrap-sound.part');
    final decoy = file(dst, '.openstrap-sound.part.extra');
    await stale.writeAsBytes(_old);
    await decoy.writeAsBytes(_old);
    await restore(path);
    expect(await stale.exists(), isFalse);
    expect(await decoy.readAsBytes(), _old);
    expect(await file(dst, _name).readAsBytes(), _payload);
  });

  test('identical bytes are reused with no publication', () async {
    final path = await settings();
    await setPrefs({});
    await file(dst, _name).writeAsBytes(_payload);
    final events = <String>[];
    receiver.debugAfterWrite = events.add;
    final result = await restore(path);
    expect(result.report.sounds, {_key: SoundStatus.included});
    expect(events, ['preference']);
    expect((await allPrefs())[_key], _name);
  });

  test('only D6 travelling file selections can name a sound', () async {
    for (final bad in [
      const StoredSetting('nonfile', StoredKind.choice, _id, _id),
      const StoredSetting(
        'local',
        StoredKind.running,
        _id,
        _id,
        pointsAtFile: true,
      ),
      const StoredSetting(
        'coach_base_url',
        StoredKind.choice,
        _id,
        _id,
        pointsAtFile: true,
      ),
    ]) {
      expect(() => SoundFiles(src, [bad]), throwsArgumentError);
    }
    expect(
      () => SoundFiles(src, [..._settings, _settings.first]),
      throwsArgumentError,
    );
  });

  test(
    'an oversize selection is unavailable even on a scheduled backup',
    () async {
      final handle = await file(src, _name).open(mode: FileMode.write);
      await handle.truncate(16 * 1024 * 1024 + 1);
      await handle.close();
      final outcome = await runBackupIfDue(
        cadence: () => BackupCadence.daily,
        lastRun: () => null,
        markRun: (_) async {},
        sounds: sender,
      );
      expect(outcome.succeeded, isTrue, reason: outcome.error);
      await env.wipe();
      final result = await LocalDb.importFromDbFile(
        outcome.path!,
        sounds: receiver,
      );
      expect(result.report.filesOmitted, false);
      expect(result.report.missingFiles, [_key]);
      expect(result.report.sounds, {_key: SoundStatus.unavailable});
      expect(await dst.list().length, 0);
    },
  );

  test('omission belongs to the copy even when local settings win', () async {
    final path = await settings(include: false);
    await setPrefs({_key: 'mine.wav'});
    final kept = await restore(path, fresh: false);
    expect(kept.report.filesOmitted, true);
    expect(kept.report.sounds, isEmpty);
    expect(kept.report.missingFiles, isEmpty);
    expect((await allPrefs())[_key], 'mine.wav');
  });

  test(
    'explicit omission with no references is distinct from legacy',
    () async {
      await setPrefs({});
      final path = await settings(include: false);
      final blank = await restore(path);
      expect(blank.report.filesOmitted, true);
      expect(blank.report.sounds, isEmpty);
      expect(blank.report.missingFiles, isEmpty);
    },
  );

  test(
    'a same-named file with unknown content cannot displace a working sound',
    () async {
      await file(src, _name).delete();
      final path = await settings();
      await setPrefs({_key: 'mine.wav'});
      await file(dst, 'mine.wav').writeAsBytes(_old);
      await file(dst, _name).writeAsBytes(_payload);
      final result = await restore(path);
      expect(result.report.sounds, {_key: SoundStatus.unavailable});
      expect(result.keysWritten, isNot(contains(_key)));
      expect((await allPrefs())[_key], 'mine.wav');
    },
  );

  test('numeric metadata must have integer storage classes', () async {
    final path = await settings();
    await edit(path, [
      'ALTER TABLE backup_sounds RENAME TO old',
      'CREATE TABLE backup_sounds AS SELECT name, version, 1.0 AS bytes, digest, state FROM old',
      "UPDATE backup_sounds SET digest=NULL, state='omitted'",
      'DELETE FROM backup_sound_chunks',
    ]);
    await setPrefs({});
    final result = await restore(path);
    expect(result.report.sounds, {_key: SoundStatus.corrupt});
    expect(result.report.filesOmitted, false);
  });
}
