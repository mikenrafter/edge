import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/data/backup_extras.dart';
import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/store/core/settings.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'backup_support.dart';

String _id(String s) => s;
const _key = 'fixture.wake';
const _fields = [
  StoredSetting(_key, StoredKind.choice, _id, _id, pointsAtFile: true),
];

void main() {
  late BackupEnv env;
  late Directory senderDir, receiverDir;
  late SoundFiles sender, receiver;
  late String snapshot;
  File local(String name) => File('${receiverDir.path}/$name');

  Future<String> settings(String name, {bool include = true}) async {
    final path = '${env.root.path}/$name.sqlite';
    await (await openDatabase(path, singleInstance: false)).close();
    await writeBackupPrefs(
      path,
      sounds: sender,
      includeSounds: include,
      snapshotMs: 123,
    );
    return path;
  }

  setUp(() async {
    env = await BackupEnv.create('sound_retry.sqlite');
    senderDir = await env.root.createTemp('sender');
    receiverDir = await env.root.createTemp('receiver');
    sender = SoundFiles(senderDir, _fields);
    receiver = SoundFiles(receiverDir, _fields);
    await File('${senderDir.path}/remote.wav').writeAsBytes([1, 2, 3, 4]);
    await local('startup.wav').writeAsBytes([9, 8, 7]);
    await setPrefs({_key: 'remote.wav', 'theme_choice': 'dark'});
  });

  tearDown(() async {
    LocalDb.debugBeforePageCommit = null;
    await env.dispose();
  });

  Future<void> reopen() async {
    await LocalDb.close();
    receiver = SoundFiles(receiverDir, _fields);
  }

  Future<ImportSummary> restore() =>
      LocalDb.importFromDbFile(snapshot, sounds: receiver);

  Future<void> checkPublished(ImportSummary summary) async {
    expect(summary.report.sounds, {_key: SoundStatus.included});
    expect(summary.report.missingFiles, isEmpty);
    expect((await allPrefs())[_key], 'remote.wav');
    expect(await local('remote.wav').readAsBytes(), [1, 2, 3, 4]);
    expect(await local('startup.wav').readAsBytes(), [9, 8, 7]);
  }

  Future<void> failPublication({bool partial = false}) async {
    receiver.debugAfterWrite = (step) {
      if (step == 'chunk') {
        throw const FileSystemException('synthetic disk full');
      }
    };
    final progress = RestoreProgress();
    if (partial) {
      LocalDb.debugBeforePageCommit = (_) async {
        if (progress.phase == 'baselines') throw StateError('interrupt merge');
      };
    }
    final attempt = LocalDb.importFromDbFile(
      snapshot,
      sounds: receiver,
      progress: progress,
    );
    if (partial) {
      await expectLater(
        attempt,
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            'interrupt merge',
          ),
        ),
      );
      LocalDb.debugBeforePageCommit = null;
      expect(progress.committed, isTrue);
      expect(progress.settingsError, isNull);
    } else {
      await attempt;
    }
    final first = progress.settings!;
    expect(first.report.sounds, {_key: SoundStatus.unavailable});
    expect(first.report.missingFiles, [_key]);
    expect(first.keysWritten, isNot(contains(_key)));
    expect((await allPrefs())[_key], 'startup.wav');
    expect(await local('startup.wav').readAsBytes(), [9, 8, 7]);
    expect(await local('remote.wav').exists(), isFalse);
    await reopen();
  }

  test(
    'a successful import replaces startup once and respects later edits',
    () async {
      snapshot = await settings('control');
      await setPrefs({_key: 'startup.wav'});
      await checkPublished(await restore());
      await reopen();
      await setPrefs({_key: 'startup.wav', 'theme_choice': 'light'});
      expect((await restore()).report.sounds, isEmpty);
      expect((await allPrefs())[_key], 'startup.wav');
    },
  );

  for (final partial in [false, true]) {
    test(
      'publication retries after reopen, committed partial merge=$partial',
      () async {
        if (partial) {
          await env.seedData();
          final db = await LocalDb.instance;
          await db.insert('baselines', {
            'key': 'movement_floor',
            'payload_json': '{}',
            'updated_at': 1,
          });
          snapshot = await LocalDb.exportCopy(sounds: sender);
          await env.wipe();
        } else {
          snapshot = await settings('normal');
        }
        await setPrefs({_key: 'startup.wav'});
        await failPublication(partial: partial);
        expect((await allPrefs())['theme_choice'], 'dark');
        await setPrefs({_key: 'startup.wav', 'theme_choice': 'light'});
        final retry = await restore();
        await checkPublished(retry);
        expect(retry.keysWritten, {_key});
        expect((await allPrefs())['theme_choice'], 'light');
        await reopen();
        expect((await restore()).report.sounds, isEmpty);
      },
    );
  }

  test('a second failed publication remains retryable', () async {
    snapshot = await settings('twice');
    await setPrefs({_key: 'startup.wav'});
    await failPublication();
    await failPublication();
    await checkPublished(await restore());
  });

  test('a different local selection wins after publication fails', () async {
    snapshot = await settings('edited');
    await setPrefs({_key: 'startup.wav'});
    await failPublication();
    await local('edited.wav').writeAsBytes([4, 3]);
    await setPrefs({_key: 'edited.wav', 'theme_choice': 'light'});
    final retry = await restore();
    expect(retry.report.sounds, isEmpty);
    expect(retry.keysWritten, isEmpty);
    expect((await allPrefs())[_key], 'edited.wav');
    expect(await local('remote.wav').exists(), isFalse);
  });

  test(
    'a different payload with the same name and stamp cannot claim a retry',
    () async {
      snapshot = await settings('first');
      await File('${senderDir.path}/remote.wav').writeAsBytes([4, 3, 2, 1]);
      final other = await settings('second');
      await setPrefs({_key: 'startup.wav'});
      await failPublication();
      snapshot = other;
      expect((await restore()).report.sounds, isEmpty);
      expect((await allPrefs())[_key], 'startup.wav');
      expect(await local('remote.wav').exists(), isFalse);
    },
  );

  for (final mode in ['omitted', 'unavailable']) {
    test(
      'a source marked $mode never grants permission to replace startup',
      () async {
        final included = await settings('included');
        if (mode == 'unavailable') {
          await File('${senderDir.path}/remote.wav').delete();
        }
        snapshot = await settings(mode, include: mode != 'omitted');
        await setPrefs({_key: 'startup.wav'});
        final result = await restore();
        expect(result.report.sounds[_key], SoundStatus.values.byName(mode));
        expect(result.report.filesOmitted, mode == 'omitted');
        await reopen();
        snapshot = included;
        expect((await restore()).report.sounds, isEmpty);
        expect((await allPrefs())[_key], 'startup.wav');
        expect(await local('remote.wav').exists(), isFalse);
      },
    );
  }
}
