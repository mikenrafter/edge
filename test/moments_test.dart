import 'dart:convert';
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/coach/coach_db.dart';
import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/data/recent_slice.dart';
import 'package:openstrap_edge/journal/core/moments.dart';
import 'package:openstrap_edge/journal/journal.dart';
import 'package:openstrap_edge/store/core/small_stores.dart';
import 'package:openstrap_edge/store/core/tables.dart';
import 'package:openstrap_edge/store/erase_log.dart';
import 'package:openstrap_edge/store/store.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'backup/backup_support.dart';

const _day = '2025-11-02';
const _first = MomentTime(1762068600000, -360, _day);
const _later = MomentTime(1762072200000, -420, _day);

void main() {
  late BackupEnv env;
  late Database db;
  var now = _later.atMs + 1000;
  Moments owner() => MomentStore(
    erased: ItemEraseLog(StoreGate(), nowMs: () => now),
    nowMs: () => now,
  );
  final store = owner();
  final tap = Moment.tap('v1-group-A', _first);
  setUpAll(() async => env = await BackupEnv.create('moment_tests.sqlite'));
  tearDownAll(() => env.dispose());
  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    await env.wipe();
    db = await LocalDb.instance;
    now = _later.atMs + 1000;
  });
  tearDown(() async {
    LocalDb.debugForceAttachExport = false;
    await CoachDb.close();
  });

  Future<List<Map<String, Object?>>> rows() => db.query('moment', orderBy: 'id');
  Future<String> copy(String name) async {
    final path = await LocalDb.exportCopy();
    return (await File(path).copy('${env.root.path}/$name.sqlite')).path;
  }

  test('same_taps_make_one_moment', () async {
    final other = Moment.tap('v1-group-B', _first);
    final results = await Future.wait([
      store.record(tap), owner().record(tap), owner().record(other),
    ]);
    expect(results.whereType<Done>(), hasLength(2));
    expect(results.whereType<AlreadyDone>(), hasLength(1));
    expect(await rows(), hasLength(2));
    expect(tap.id, isNot(other.id));
    await db.update('moment', {'label': 'edited', 'updated_ms': now},
        where: 'id = ?', whereArgs: [tap.id]);
    final original = await rows();
    await LocalDb.close();
    db = await LocalDb.instance;
    now += 99999;
    expect(await owner().record(Moment.tap('v1-group-A', _later)), isA<AlreadyDone>());
    expect(await rows(), original);
    expect((await store.read(tap.id))!.moment.label, 'edited');
    expect((await store.read(other.id))!.moment.label, '');
  });

  test('double_tap_records_a_moment_without_changing_journal_tags', () async {
    await LocalDb.putJournal(_day, ' ["moment 01:30","old"] ', 'untouched');
    final before = await db.query('journal');
    expect(await store.record(tap), isA<Done>());
    expect((await rows()).single, {
      'id': tap.id, 'source_key': 'v1-group-A', 'source': 'tap',
      'at_ms': _first.atMs, 'offset_min': -360, 'day_id': _day,
      'label': '', 'updated_ms': _first.atMs,
    });
    expect(await db.query('journal'), before);
    await db.delete('journal');
    expect(await store.record(Moment.tap('v1-group-C', _later)), isA<Done>());
    expect(await db.query('journal'), isEmpty);
  });

  test('moment_keeps_original_zone', () async {
    final zones = buildSmallStores().zones;
    final unknown = Moment.screen('unknown',
        MomentTime(_first.atMs - 10000, null, '2025-11-01'));
    expect(await store.record(unknown), isA<Done>());
    expect(await zones.saw('America/Denver', -360, _first.atMs - 1), isA<Done>());
    expect(await zones.saw('America/Denver', -420, _later.atMs), isA<Done>());
    expect(await zones.saw('Asia/Tokyo', 540, now), isA<Done>());
    // Both fall-back occurrences read 01:30. The current phone is elsewhere.
    final second = Moment.tap('v1-group-B', _later);
    for (final item in [tap, second]) {
      expect(await store.record(item), isA<Done>());
    }
    final wall = DateTime(2025, 3, 9, 0, 30);
    final beforeCut = MomentTime.local(wall, rolloverMin: 120);
    expect(beforeCut.dayId, '2025-03-08');
    expect(beforeCut.atMs, wall.millisecondsSinceEpoch);
    expect(beforeCut.offsetMin, wall.timeZoneOffset.inMinutes);
    expect(MomentTime.local(wall).dayId, '2025-03-09');
    final path = await copy('travel');
    await LocalDb.wipeAll();
    await LocalDb.importFromDbFile(path);
    for (final item in [tap, second, unknown]) {
      final saved = (await store.read(item.id))!;
      expect(saved.moment.time.atMs, item.time.atMs);
      expect(saved.moment.time.offsetMin, item.time.offsetMin);
      expect(saved.moment.time.dayId, item.time.dayId);
      expect(saved.zoneId, item == unknown ? isNull : 'America/Denver');
    }
    expect((await rows()).first, isNot(contains('zone_id')));
  });

  test('screen_ids_are_distinct_and_bad_identity_never_replaces', () async {
    final screen = Moment.screen('screen-A', _first, label: 'one');
    expect(await store.record(screen), isA<Done>());
    expect(await store.record(Moment.screen('screen-B', _first, label: 'one')), isA<Done>());
    expect(await store.record(screen), isA<AlreadyDone>());
    final original = await rows();
    for (final bad in [
      Moment.tap('', _first), Moment.tap('  ', _first), Moment.tap('bad\u0000key', _first),
      Moment.screen(tap.id, _first), Moment.screen('', _first),
      Moment.screen('screen-A', _later),
      Moment.screen('invalid', const MomentTime(1, 1081, _day)),
      Moment.screen('invalid', const MomentTime(0, 0, _day)),
      Moment.screen('invalid', const MomentTime(1000, 0, '2025-02-29')),
    ]) {
      expect(await store.record(bad), isA<StepFailed>());
    }
    expect(await rows(), original);
    final alien = {...original.first, 'source': 'tap', 'source_key': tap.sourceKey};
    await db.insert('moment', {...alien, 'id': 'different'});
    expect(await store.record(tap), isA<StepFailed>());
    expect(await rows(), hasLength(3));
    await db.delete('moment', where: "id = 'different'");
    await db.insert('moment', {...alien, 'id': tap.id, 'source_key': 'other'});
    expect(await store.record(tap), isA<StepFailed>());
    expect((await rows()).last['source_key'], 'other');
  });

  test('rolling the clock back cannot revive an erased tap', () async {
    expect(await store.record(tap), isA<Done>());
    expect(await store.erase(tap.id), isA<Done>());
    final marks = await db.query('erased');
    now -= 30000;
    expect(now, greaterThan(tap.time.atMs));
    expect(await owner().record(tap), isA<AlreadyDone>());
    expect(await rows(), isEmpty);
    expect(await db.query('erased'), marks);
  });

  test('day deletion marks only its moments and survives an old copy', () async {
    final screen = Moment.screen('screen-A', _later, label: 'private words');
    final other = Moment.screen('screen-B',
        MomentTime(_first.atMs - 86400000, -360, '2025-11-01'));
    for (final item in [tap, screen, other]) {
      expect(await store.record(item), isA<Done>());
    }
    await LocalDb.putJournal(_day, '[]', 'note');
    final old = await copy('before-day-delete');
    final before = await rows();
    await db.execute("""CREATE TRIGGER fail_day_mark BEFORE INSERT ON erased
      WHEN NEW.id = 'screen-A' BEGIN SELECT RAISE(ABORT,'failed'); END""");
    await expectLater(LocalDb.deleteDays({_day}), throwsA(isA<DatabaseException>()));
    expect(await rows(), before);
    expect(await db.query('erased'), isEmpty);
    expect(await db.query('journal'), hasLength(1));
    await db.execute('DROP TRIGGER fail_day_mark');

    expect(await LocalDb.deleteDays({_day}), greaterThanOrEqualTo(3));
    expect((await rows()).single['id'], other.id);
    expect(await db.query('journal'), isEmpty);
    final marks = await db.query('erased', where: "kind = 'moment'", orderBy: 'id');
    expect(marks.map((m) => m['id']), [screen.id, tap.id]);
    await LocalDb.deleteDays({_day});
    expect(await db.query('erased', orderBy: 'id'), marks);
    await LocalDb.importFromDbFile(old);
    expect((await rows()).single['id'], other.id);
    expect(await owner().record(tap), isA<AlreadyDone>());
  });

  test('moment_and_erase_survive_copy_both_ways', () async {
    expect(await store.record(tap), isA<Done>());
    final old = await copy('before');
    await db.execute("""CREATE TRIGGER fail_mark BEFORE INSERT ON erased
      BEGIN SELECT RAISE(ABORT,'failed'); END""");
    expect(await store.erase(tap.id), isA<StepFailed>());
    expect(await rows(), hasLength(1));
    expect(await db.query('erased'), isEmpty);
    await db.execute('DROP TRIGGER fail_mark');
    expect(await store.erase(tap.id), isA<Done>());
    expect(await store.erase(tap.id), isA<AlreadyDone>());
    final marks = await db.query('erased');
    expect(marks, [{'kind': 'moment', 'id': tap.id, 'at_ms': now}]);
    LocalDb.debugForceAttachExport = true;
    final removed = await copy('removed');
    await LocalDb.wipeAll();
    expect(await db.query('erased'), isEmpty);
    now += 5000;
    expect(await owner().record(tap), isA<Done>());
    await LocalDb.importFromDbFile(removed);
    expect(await rows(), isEmpty);
    expect(await owner().record(tap), isA<AlreadyDone>());
    await LocalDb.importFromDbFile(old);
    expect(await rows(), isEmpty);
    expect(await db.query('erased'), marks);
    await LocalDb.wipeAll();
    await LocalDb.importFromDbFile(old);
    expect(await rows(), hasLength(1));
    await LocalDb.importFromDbFile(removed);
    expect(await rows(), isEmpty);
    expect(await db.query('erased'), marks);
  });

  test('only_newer_valid_edits_travel_and_an_alias_cannot_bypass_erase', () async {
    expect(await store.record(tap), isA<Done>());
    final original = (await rows()).single;
    final path = await copy('edit');
    Future<void> send(Map<String, Object?> change) async {
      final source = await openDatabase(path, singleInstance: false);
      try {
        await source.delete('moment');
        await source.insert('moment', {...original, 'label': 'incoming', ...change});
      } finally {
        await source.close();
      }
      await LocalDb.importFromDbFile(path);
    }
    await send({});
    expect(await rows(), [original]);
    for (final bad in [
      {'id': 'alias'}, {'source_key': 'v1-changed'}, {'day_id': '2025-02-30'},
      {'source': 'fake'}, {'offset_min': 9999}, {'at_ms': _later.atMs},
      {'updated_ms': 8000000000000000},
    ]) {
      await send({'updated_ms': now, ...bad});
      expect(await rows(), [original]);
    }
    await send({'updated_ms': now});
    expect((await rows()).single['label'], 'incoming');
    expect(await store.erase(tap.id), isA<Done>());
    await send({'id': 'alias', 'updated_ms': now});
    await send({'updated_ms': now});
    expect(await rows(), isEmpty);
    await send({'updated_ms': now + 1});
    expect((await rows()).single['label'], 'incoming');
    await LocalDb.wipeAll();
    expect(await rows(), isEmpty);
    expect(await db.query('erased'), isEmpty);
  });

  test('same_version_repair_and_private_exports', () async {
    final table = storedTables.singleWhere((t) => t.name == 'moment');
    expect(table.kind, StoredKind.record);
    expect(table.privateWords, isTrue);
    expect(table.mergeKey, ['id']);
    expect(table.editStamp, 'updated_ms');
    expect(table.eraseKind, EraseKind.moment);
    expect((table.growth as KeptForever).bytesPerYear, isPositive);
    final version = await db.getVersion();
    await db.execute('DROP TABLE moment');
    await LocalDb.close();
    db = await LocalDb.instance;
    expect(await db.getVersion(), version);
    expect((await db.rawQuery('PRAGMA table_info(moment)')).map((r) => r['name']),
        ['id', 'at_ms', 'offset_min', 'day_id', 'label', 'source', 'source_key', 'updated_ms']);
    await db.execute("""CREATE TRIGGER fail_moment BEFORE INSERT ON moment
      BEGIN SELECT RAISE(ABORT,'failed'); END""");
    expect(await store.record(tap), isA<StepFailed>());
    expect(await rows(), isEmpty);
    await db.execute('DROP TRIGGER fail_moment');
    expect(await store.record(tap), isA<Done>());
    expect(jsonDecode(await CoachDb.runCoachSql('SELECT * FROM moment'))['error'], isNotNull);
    expect(kSliceTables['moment']!.$1, SliceKeep.none);
    for (final path in [await exportRecentSlice(), await LocalDb.exportCopy(includePrefs: false)]) {
      final copy = await openDatabase(path, readOnly: true, singleInstance: false);
      try {
        expect(await copy.rawQuery("SELECT name FROM sqlite_master WHERE name='moment'"), isEmpty);
      } finally {
        await copy.close();
      }
    }
  });
}
