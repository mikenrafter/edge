// Deleting one item with its mark, and listing and erasing rows that cannot be
// read. Alarm, note and moment owners are the D7b fixtures; damaged rows have a
// synthetic owner here, because no shipped table has one yet.
import 'dart:convert';

import 'package:collection/collection.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/data/recent_slice.dart';
import 'package:openstrap_edge/data/restore_classification.dart';
import 'package:openstrap_edge/store/core/small_stores.dart';
import 'package:openstrap_edge/store/core/tables.dart';
import 'package:openstrap_edge/store/erase_log.dart';
import 'package:openstrap_edge/store/store_gate.dart';
import 'package:openstrap_edge/store/unreadable_rows.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'backup/backup_support.dart';
import 'backup/erase_replay_test.dart'
    show createOwners, fixtures, ids, item, live, marker;

Matcher failed<T>() =>
    isA<StepFailed>().having((step) => step.error, 'error', isA<T>());

/// A row is readable when its payload is a JSON object.
final class DamagedOwner implements UnreadableOwner {
  @override
  Future<List<Map<String, Object?>>> read(Transaction txn, List<Object> key) =>
      txn.query('fixture_damaged',
          where: 'kind = ? AND slot = ?', whereArgs: key, limit: 2);

  @override
  int? unreadableBytes(Map<String, Object?> row) {
    final payload = row['payload'] as String;
    try {
      if (jsonDecode(payload) is Map) return null;
    } on FormatException {
      // Measured below.
    }
    return utf8.encode(payload).length;
  }

  @override
  Future<int> remove(Transaction txn, List<Object> key) => txn.delete(
      'fixture_damaged', where: 'kind = ? AND slot = ?', whereArgs: key);
}

StoredTable damaged(String name) => StoredTable(name, StoredKind.record,
    create: 'CREATE TABLE IF NOT EXISTS $name ('
        'kind TEXT, slot INTEGER, payload TEXT, PRIMARY KEY (kind, slot))',
    mergeKey: const ['kind', 'slot'], unreadableOwner: DamagedOwner(),
    growth: const BoundedRows(100), privateWords: true);

final damagedStore = FeatureStore('damaged', tables: [damaged('fixture_damaged')]);

const rawArchives = [
  'raw_archive', 'raw_archive_legacy', 'raw_archive_frames', 'raw_archive_view',
];

void main() {
  late BackupEnv env;
  final gate = StoreGate();
  var now = 0;
  final log = ItemEraseLog(gate, stores: [fixtures], nowMs: () => now);
  final list = UnreadableRowList(gate, stores: [damagedStore], nowMs: () => now);

  setUpAll(() async => env = await BackupEnv.create('erase_unreadable.sqlite'));
  tearDownAll(() async => env.dispose());
  setUp(() async {
    await env.wipe();
    now = 1000;
    LocalDb.debugAdditionalStore = fixtures;
  });
  tearDown(() => LocalDb.debugAdditionalStore = null);

  Future<Database> source(Map<(String, int), String> rows) async {
    final db = await LocalDb.instance;
    await db.execute(damagedStore.tables.single.create);
    for (final MapEntry(key: (kind, slot), value: payload) in rows.entries) {
      await db.insert('fixture_damaged',
          {'kind': kind, 'slot': slot, 'payload': payload});
    }
    return db;
  }
  Future<List<Object?>> slots() async => [
    for (final row in await (await LocalDb.instance)
        .query('fixture_damaged', orderBy: 'kind,slot')) row['slot'],
  ];
  Future<List<Map<String, Object?>>> listed() async =>
      (await LocalDb.instance).query('unreadable_row', orderBy: 'table_name,row_key');
  Future<Step> saw(List<Object> key, {int bytes = 3, String why = 'bad_json'}) =>
      list.saw('fixture_damaged', key, bytes: bytes, why: why);

  // why: a deleted item must stay deleted after a restore, and an item whose
  //      delete failed must not carry a mark (owner, W-9g3b; draft 5d).
  // catches: the mark or the delete committing alone; a mark for an item that
  //      was never there; a second item of the same id losing its row.
  test('marker_and_delete_commit_together', () async {
    final db = await live();
    await db.insert('fixture_note', item('a', 100));
    await db.insert('fixture_note', item('tie', 1000));
    await db.insert('fixture_alarm', item('a', 100));
    final old = await LocalDb.exportCopy();

    for (final trigger in [
      "BEFORE DELETE ON fixture_note BEGIN SELECT RAISE(ABORT,'stop')",
      'BEFORE DELETE ON fixture_note BEGIN SELECT RAISE(IGNORE)',
      "BEFORE INSERT ON erased BEGIN SELECT RAISE(ABORT,'stop')",
    ]) {
      await db.execute('CREATE TRIGGER stop $trigger; END');
      expect(await log.delete(EraseKind.note, 'a'), isA<StepFailed>());
      await db.execute('DROP TRIGGER stop');
    }
    await expectLater(gate.write((txn) async {
      expect(await log.deleteIn(txn, EraseKind.note, 'a'), isTrue);
      expect(await log.erasedAt(txn, EraseKind.note, 'a'), 1000);
      throw const FormatException('the rest of the delete failed');
    }, generation: LocalDb.storeGeneration), throwsFormatException);
    expect(await ids(db, 'note'), {'a', 'tie'});
    expect(await db.query('erased'), isEmpty);

    expect(await log.delete(EraseKind.note, 'a'), isA<Done>());
    expect(await log.delete(EraseKind.note, 'tie'), isA<Done>());
    now = 2000;
    expect(await log.delete(EraseKind.note, 'a'), isA<AlreadyDone>());
    expect(await log.delete(EraseKind.note, 'never'), isA<AlreadyDone>());
    final marks = [marker('note', 'a', 1000), marker('note', 'tie', 1000)];
    expect(await db.query('erased', orderBy: 'id'), marks);
    expect(await ids(db, 'alarm'), {'a'});

    for (var pass = 0; pass < 2; pass++) {
      await LocalDb.importFromDbFile(old);
      expect(await ids(db, 'note'), isEmpty);
      expect(await db.query('erased', orderBy: 'id'), marks);
    }
    // Made again later: provably newer, so it survives the same restore.
    await db.insert('fixture_note', item('a', 1001));
    await LocalDb.importFromDbFile(old);
    expect(await db.query('fixture_note'), [item('a', 1001)]);

    for (final bad in ['', ' ', 'a\u0000b']) {
      expect(await log.delete(EraseKind.note, bad), failed<ArgumentError>());
    }
    // The shipped tables have no owner yet, so nothing can be targeted.
    expect(await ItemEraseLog(gate).delete(EraseKind.alarm, 'a'),
        failed<StateError>());
    await LocalDb.wipeAll();
    expect(await db.query('erased'), isEmpty);
    await createOwners(db);
    await LocalDb.importFromDbFile(old);
    expect(await ids(db, 'note'), {'a', 'tie'});
  });

  // why: a row that cannot be read is listed once and stays, and never hides
  //      its neighbours (owner, W-9g2; data spec, D8 test 4).
  // catches: a repeat that rewrites when or why it was first seen; two keys
  //      that encode alike; characters counted as bytes; a page that skips.
  test('unreadable_once_survives_reopen_and_good_neighbors', () async {
    // Seven characters, eight bytes in UTF-8.
    final db = await source({
      ('a', 1): 'M\u00fcnchen', ('a', 2): '{"ok":true}', ('a","1', 2): '[]',
    });
    final before = await db.query('fixture_damaged');
    Future<List<Object?>> scan() async {
      final good = <Object?>[];
      for (final row in await db.query('fixture_damaged')) {
        final bytes = DamagedOwner().unreadableBytes(row);
        if (bytes == null) {
          good.add(row['slot']);
          continue;
        }
        expect(await saw([row['kind']!, row['slot']!], bytes: bytes),
            now == 1000 ? isA<Done>() : isA<AlreadyDone>());
      }
      return good;
    }
    expect(await scan(), [2]);
    expect(await listed(), [
      {'table_name': 'fixture_damaged', 'row_key': '["a",1]',
        'bytes': 8, 'first_seen_ms': 1000, 'why': 'bad_json'},
      {'table_name': 'fixture_damaged', 'row_key': r'["a\",\"1",2]',
        'bytes': 2, 'first_seen_ms': 1000, 'why': 'bad_json'},
    ]);
    final first = await listed();
    now = 5000;
    await db.update('fixture_damaged', {'payload': 'other damage'}, where: "kind = 'a' AND slot = 1");
    expect(await scan(), [2]);
    expect(await saw(['a', 1], bytes: 999, why: 'out_of_range'), isA<AlreadyDone>());
    await LocalDb.close();
    expect(await listed(), first);
    expect(await list.total(), (count: 2, bytes: 10));
    expect((await (await LocalDb.instance).query('fixture_damaged')).skip(1), before.skip(1));

    for (final (key, bytes, why) in <(List<Object>, int, String)>[
      (['a'], 3, 'bad_json'), (['a', 1, 2], 3, 'bad_json'),
      (['a', 1.5], 3, 'bad_json'), (['a', 3], -1, 'bad_json'),
      (['a', 3], 3, 'Text from the row'), (['a', 3], 3, ''),
    ]) {
      expect(await saw(key, bytes: bytes, why: why), failed<ArgumentError>());
    }
    for (final table in ['unknown', 'FIXTURE_DAMAGED', ...rawArchives]) {
      expect(await list.saw(table, ['a', 1], bytes: 3, why: 'bad_json'),
          failed<StateError>(), reason: table);
    }

    final batch = (await LocalDb.instance).batch();
    for (var i = 0; i < 799; i++) {
      batch.insert('unreadable_row', {'table_name': 'fixture_damaged',
          'row_key': '["n",$i]', 'bytes': 1, 'first_seen_ms': 1, 'why': 'bad_json'});
    }
    await batch.commit(noResult: true);
    final pages = [await list.page()];
    while (pages.last.isNotEmpty) {
      pages.add(await list.page(after: pages.last.last));
    }
    expect(pages.map((page) => page.length), [400, 400, 1, 0]);
    expect({for (final row in pages.flattened) row.rowKey}, hasLength(801));
    expect(await list.total(), (count: 801, bytes: 809));
  });

  // why: erasing cannot be undone, so it takes exactly the damaged row the
  //      wearer saw (owner, S10-D8-ERASE-SCOPE: one verified row at a time).
  // catches: trusting the list; deleting a repaired or reused key; the source
  //      going without its listing; two rows for one choice.
  test('erase_revalidates_identity_and_rolls_back', () async {
    final db = await source({
      for (var i = 1; i <= 5; i++) ('a', i): 'bad $i', ('b', 1): 'bad',
    });
    for (var i = 1; i <= 5; i++) {
      await saw(['a', i]);
    }
    final rows = {for (final row in await list.page()) row.rowKey: row};
    final targets = {
      for (var i = 1; i <= 5; i++) i: await list.inspect(rows['["a",$i]']!),
    };
    expect(targets.values.map((t) => (t.state, t.bytes)).toSet(),
        {(SourceState.unreadable, 5)});

    for (final trigger in [
      "BEFORE DELETE ON unreadable_row BEGIN SELECT RAISE(ABORT,'stop')",
      'BEFORE DELETE ON unreadable_row BEGIN SELECT RAISE(IGNORE)',
      'BEFORE DELETE ON fixture_damaged BEGIN SELECT RAISE(IGNORE)',
    ]) {
      await db.execute('CREATE TRIGGER stop $trigger; END');
      expect(await list.erase(targets[1]!), isA<StepFailed>(), reason: trigger);
      await db.execute('DROP TRIGGER stop');
    }
    expect(await slots(), [1, 2, 3, 4, 5, 1]);
    expect(await listed(), hasLength(5));

    expect(await list.dismiss(rows['["a",1]']!), failed<StateError>());
    expect(await list.erase(targets[1]!), isA<Done>());
    expect(await slots(), [2, 3, 4, 5, 1]);
    // The key is used again after its listing went: not ours to delete.
    await db.insert('fixture_damaged', {'kind': 'a', 'slot': 1, 'payload': 'bad 1'});
    expect(await list.erase(targets[1]!), isA<AlreadyDone>());
    expect(await list.dismiss(rows['["a",1]']!), isA<AlreadyDone>());

    // Repaired, gone, and damaged in another way since it was inspected.
    Future<void> write(int slot, String payload) => db.update(
        'fixture_damaged', {'payload': payload}, where: 'slot = ?', whereArgs: [slot]);
    await write(2, '{"ok":true}');
    await db.delete('fixture_damaged', where: 'slot = 3');
    await write(4, 'bad 9');
    for (final slot in [2, 3, 4]) {
      expect(await list.erase(targets[slot]!), failed<StateError>());
    }
    expect(await slots(), [1, 2, 4, 5, 1]);
    expect(await listed(), hasLength(4));
    for (final (slot, state) in [(2, SourceState.readable), (3, SourceState.missing)]) {
      final seen = await list.inspect(rows['["a",$slot]']!);
      expect(seen.state, state);
      expect(await list.erase(seen), failed<StateError>());
      expect(await list.dismiss(rows['["a",$slot]']!), isA<Done>());
    }
    expect(await list.erase(await list.inspect(rows['["a",4]']!)), isA<Done>());
    expect(await slots(), [1, 2, 5, 1]);

    // A listing that names nothing an owner can verify.
    for (final (table, key) in [
      ('fixture_damaged', 'not json'), ('fixture_damaged', '["a"]'),
      ('fixture_damaged', '{"a":5}'), ('fixture_damaged', '["a",null]'),
      ('sessions', '["a",5]'),
    ]) {
      await db.insert('unreadable_row', {'table_name': table, 'row_key': key,
          'bytes': 5, 'first_seen_ms': 1000, 'why': 'bad_json'});
      final forged = (await list.page()).singleWhere(
          (row) => row.table == table && row.rowKey == key);
      await expectLater(list.inspect(forged), throwsA(anything));
      expect(await list.erase(InspectedRow(forged, SourceState.unreadable,
          bytes: 5, contents: targets[5]!.contents)), isA<StepFailed>());
      expect(await list.dismiss(forged), isA<StepFailed>());
    }
    expect(await listed(), hasLength(6));

    // The name now belongs to a view over the same rows.
    await db.execute('ALTER TABLE fixture_damaged RENAME TO moved');
    await db.execute('CREATE VIEW fixture_damaged AS SELECT * FROM moved');
    await db.execute('CREATE TRIGGER through INSTEAD OF DELETE ON fixture_damaged '
        'BEGIN DELETE FROM moved WHERE slot = OLD.slot; END');
    await expectLater(list.inspect(rows['["a",5]']!), throwsStateError);
    expect(await list.erase(targets[5]!), failed<StateError>());
    expect(await db.query('moved'), hasLength(4));
  });

  // why: records the app cannot decode yet are the only copy, so no erase may
  //      reach them (AGENTS 3, rule 9; data spec, D8 test 5).
  // catches: SQL built from the listed table name; a delete through the view's
  //      trigger; an owner registered on an archive under another spelling.
  test('erase_never_touches_any_raw_archive_layout', () async {
    final db = await source({('a', 1): 'bad'});
    await db.insert(LocalDb.rawArchiveTable, LocalDb.rawArchiveRow(
      deviceId: 'AA:BB', hex: 'cafe01', counter: 1, packetType: 0,
      recTs: 1751000000, capturedAt: 1751000000000, reason: 'ring_record',
    ));
    for (final name in ['raw_archive_legacy', 'raw_archive']) {
      await db.execute('CREATE TABLE $name (kind TEXT, slot INTEGER, payload TEXT)');
      await db.insert(name, {'kind': 'a', 'slot': 1, 'payload': 'bad'});
    }
    Future<Map<String, List<Map<String, Object?>>>> evidence() async =>
        {for (final name in rawArchives) name: await db.query(name)};
    final before = await evidence();
    expect(before.values.map((rows) => rows.length), everyElement(1));

    await saw(['a', 1]);
    final target = await list.inspect((await list.page()).single);
    for (final name in [...rawArchives, 'RAW_ARCHIVE_VIEW']) {
      await db.insert('unreadable_row', {'table_name': name, 'row_key': '["a",1]',
          'bytes': 3, 'first_seen_ms': 1000, 'why': 'bad_json'});
      final forged = (await list.page()).singleWhere((row) => row.table == name);
      await expectLater(list.inspect(forged), throwsStateError);
      expect(await list.erase(InspectedRow(forged, SourceState.unreadable,
          bytes: 3, contents: target.contents)), failed<StateError>());
      expect(await list.dismiss(forged), failed<StateError>());
      expect(() => UnreadableRowList(gate, stores: [
        FeatureStore('forged', tables: [damaged(name)]),
      ]), throwsStateError, reason: name);
    }
    expect(await list.erase(target), isA<Done>());
    expect(await slots(), isEmpty);
    expect(await evidence(), before);
    expect((await listed()).map((row) => row['table_name']),
        unorderedEquals([...rawArchives, 'RAW_ARCHIVE_VIEW']));
  });

  // why: marks travel so a deletion holds on the next phone; a list of damaged
  //      rows describes this phone's file only (draft 4, table kinds).
  // catches: the list in a backup, a report or a restore; a reset that leaves
  //      either; a repair at open that drops rows or changes the file's line.
  test('small_store_descriptions_repair_and_travel_once', () async {
    LocalDb.debugAdditionalStore = null;
    final table = storedTables.singleWhere((t) => t.name == 'unreadable_row');
    expect((table.kind, table.privateWords), (StoredKind.running, true));
    expect(kRestoreClassification['unreadable_row'], RestoreClass.localOnly);
    expect(kSliceTables['unreadable_row']!.$1, SliceKeep.none);

    final db = await LocalDb.instance;
    final line = await db.query('build_line');
    const row = {'table_name': 't', 'row_key': '[1]', 'bytes': 3,
        'first_seen_ms': 1, 'why': 'bad_json'};
    await db.insert('erased', marker('note', 'a', 10));
    await db.insert('unreadable_row', row);
    for (var pass = 0; pass < 2; pass++) {
      await LocalDb.close();
      final next = await LocalDb.instance;
      expect(await next.query('unreadable_row'), [row]);
      expect(await next.query('erased'), [marker('note', 'a', 10)]);
      expect(await next.query('build_line'), line);
    }
    const names = {'erased', 'unreadable_row'};
    expect((await tablesOf(await exportRecentSlice())).intersection(names), isEmpty);
    final path = await LocalDb.exportCopy();
    expect((await tablesOf(path)).intersection(names), {'erased'});
    final edited = await openDatabase(path, singleInstance: false);
    await edited.execute(table.create);
    await edited.insert('unreadable_row', row);
    await edited.close();
    await LocalDb.wipeAll();
    for (final name in names) {
      expect(await (await LocalDb.instance).query(name), isEmpty, reason: name);
    }
    await LocalDb.importFromDbFile(path);
    expect(await (await LocalDb.instance).query('erased'), [marker('note', 'a', 10)]);
    expect(await listed(), isEmpty);
    expect(await list.total(), (count: 0, bytes: 0));
  });
}
