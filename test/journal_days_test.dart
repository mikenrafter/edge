import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/data/csv_export.dart' show csvRow;
import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/data/json_fallback.dart' show journalTagsOf;
import 'package:openstrap_edge/data/journal_fields.dart';
import 'package:openstrap_edge/data/storage_operation.dart';
import 'package:openstrap_edge/data/transaction_hooks.dart';
import 'package:openstrap_edge/import/journal_csv_import.dart';
import 'package:openstrap_edge/journal/core/journal_days.dart';
import 'package:openstrap_edge/journal/journal.dart';
import 'package:openstrap_edge/state/app_state.dart' show createLocalRepository;
import 'package:openstrap_edge/store/core/small_stores.dart';
import 'package:openstrap_edge/store/core/transaction_scope.dart';
import 'package:openstrap_edge/store/store_gate.dart';
import 'package:openstrap_edge/sync/reset_gate.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'backup/backup_support.dart';

const _date = '2019-03-10';
const _second = '2019-03-11';
const _other = '2019-03-12';

void main() {
  late BackupEnv env;
  late Database db;
  final days = JournalDayStore();
  setUpAll(() async => env = await BackupEnv.create('journal_days.sqlite'));
  tearDownAll(() => env.dispose());
  setUp(() async {
    await env.wipe();
    db = await LocalDb.instance;
  });

  Future<Map<String, Object?>> row([String date = _date]) async =>
      (await db.query('journal', where: 'date = ?', whereArgs: [date])).single;

  Future<File> sheet() => File('${env.root.path}/journal.csv').writeAsString(
      'date,tags,note\n$_date,corrected; fresh,replacement\n$_second,,second\n');

  test('two_repositories_edit_the_same_day_without_loss', () async {
    final first = createLocalRepository(getProfileMap: () => {}, journalDays: days);
    final second = createLocalRepository(getProfileMap: () => {}, journalDays: JournalDayStore());
    await first.postJournal(_date, ['old', 'moment 12:30'], 'base');
    expect(await second.getJournal(), isEmpty);
    final loaded = await second.getJournalDay(_date);
    expect(loaded.tags, ['old', 'moment 12:30']);
    expect(loaded.note, 'base');
    final entered = Completer<void>();
    final release = Completer<void>();
    final barrier = StoreGate().write((_) async {
      entered.complete();
      await release.future;
    }, generation: LocalDb.storeGeneration);
    await entered.future;
    final calls = <String>[];
    JournalDay add(JournalDay day, String tag) {
      expect(insideStoreTransaction, isTrue);
      calls.add(day.note);
      return JournalDay(day.dayId, [...day.tags, tag], '${day.note} $tag');
    }
    final a = first.journalDays.edit(_date, (day) => add(day, 'one'));
    final b = second.journalDays.edit(_date, (day) => add(day, 'two'));
    release.complete();
    await barrier;
    expect(await Future.wait([a, b]), everyElement(isA<Done>()));
    expect(calls, ['base', 'base one']);
    await LocalDb.close();
    db = await LocalDb.instance;
    final saved = await row();
    expect(saved['note'], 'base one two');
    expect(jsonDecode(saved['tags_json'] as String), ['old', 'moment 12:30', 'one', 'two']);
    expect(await days.edit(_date, (day) => day), isA<AlreadyDone>());
    expect(await row(), saved);
  });

  test('failed_transform_or_stale_generation_keeps_bytes', () async {
    await LocalDb.putJournal(_date, ' ["old"] ', 'text');
    final before = await row();
    for (final error in [StateError('failed'), const MissingTransactionHook('journal')]) {
      final result = await days.edit(_date, (_) => throw error);
      expect(result, isA<StepFailed>().having((s) => s.error, 'cause',
          error is MissingTransactionHook
              ? isA<MissingTransactionHook>().having((e) => e.name, 'name', error.name)
              : same(error)));
    }
    expect(await days.edit(_date, (_) => JournalDay(_other, [], 'oops')), isA<StepFailed>());
    var calls = 0;
    JournalDay change(JournalDay day) {
      calls++;
      return JournalDay(day.dayId, [], 'changed');
    }
    for (final invalid in ['2019-02-29', '2019-03-1', '', '2019-03-10T01:00']) {
      expect(await days.edit(invalid, change), isA<StepFailed>());
    }
    expect(await row(), before);
    for (final bad in ['[', '{}', '[1]', '["a",null]']) {
      await LocalDb.putJournal(_date, bad, 'text');
      final damaged = await row();
      expect(await days.edit(_date, change), isA<StepFailed>());
      expect(await row(), damaged);
    }
    final stale = await days.openEditor();
    final repo = createLocalRepository(getProfileMap: () => {}, journalDays: days);
    await LocalDb.wipeAll();
    await expectLater(repo.saveJournal(stale, () async { calls++; }), throwsStateError);
    expect(await stale.edit(_date, change), isA<StepFailed>());
    expect(calls, 0);
    expect(await LocalDb.journalRows(), isEmpty);
    expect(await days.edit(_date, change), isA<Done>());
    expect(calls, 1);
  });

  const date = '2026-12-29';
  const tag = 'moment 12:30';
  test('D9a preserves existing same-minute moment tags on a note edit', () async {
    // The old live caller appended each tap, even in the same minute.
    await LocalDb.putJournal(date, jsonEncode([tag, tag]), 'original');
    final result = await JournalDayStore().edit(date,
      (stored) => JournalDay(date, stored.tags, 'changed note'));
    expect(result, isA<Done>());
    final rows = await LocalDb.journalRows();
    expect(jsonDecode(rows.single['tags_json'] as String), [tag, tag],
      reason: 'D9a must leave existing historical tags untouched');
  });
  test('D9a compatibility replacement keeps a second same-minute live tap', () async {
    final repo = createLocalRepository(getProfileMap: () => {}, journalDays: JournalDayStore());
    // Reproduce the old read, append and replace path for compatibility.
    await repo.postJournal(date, [tag], 'original');
    final rows = await repo.getJournal(range: 'all');
    final tags = (rows.single['tags'] as List).cast<String>().toList()..add(tag);
    await repo.postJournal(date, tags, rows.single['note'] as String);
    final actual = await LocalDb.journalRows();
    expect(jsonDecode(actual.single['tags_json'] as String), [tag, tag],
      reason: 'Compatibility replacement preserves repeated historical tags');
  });

  for (final resetting in [true, false]) {
    test('editor cannot bind deleted intake to a queued wipe (reset=$resetting)', () async {
      await LocalDb.putJournal(_date, '["prior"]', 'before');
      await LocalDb.putJournalMetrics(_date, {'water_ml': const JournalMetricValue(500)});
      final repo = createLocalRepository(getProfileMap: () => {}, journalDays: days);
      final before = await LocalDb.storeIdentity();
      final entered = Completer<void>(), release = Completer<void>();
      final blocker = StoreGate().write((tx) async {
        entered.complete();
        await release.future;
      }, generation: LocalDb.storeGeneration);
      await entered.future;
      if (resetting) ResetGate.enter();
      final wipe = withStorageOperation(() async {
        try {
          await LocalDb.wipeAll();
        } finally {
          if (resetting) ResetGate.leave();
        }
      });
      await Future<void>.delayed(Duration.zero);
      // Open while the earlier writer still holds the gate, as when returning
      // from Settings before Delete everything has finished.
      var startedReads = false;
      final reading = (() async {
        final binding = await repo.journalDays.openEditor();
        startedReads = true;
        await repo.getJournalFields();
        final metrics = await repo.getJournalMetrics(_date);
        final day = await repo.getJournalDay(_date);
        return (binding: binding, metrics: metrics, day: day);
      })();
      release.complete();
      if (resetting) {
        // If stale data was shown, try the same +250 ml edit as the form.
        await expectLater(() async {
          final loaded = await reading;
          await wipe;
          await repo.saveJournal(loaded.binding, () async {
            await repo.editJournalMetrics(_date, (values) {
              values['water_ml'] = JournalMetricValue(loaded.metrics['water_ml']!.value + 250);
            });
            final result = await JournalDraft(loaded.day, loaded.day, loaded.binding.edit).submit();
            if (result is StepFailed) throw result.error;
          });
        }(), throwsStateError);
        await wipe;
        expect(startedReads, isFalse);
        expect(await LocalDb.journalMetricsForDay(_date), isEmpty);
      } else {
        final loaded = await reading;
        await wipe;
        expect(loaded.metrics, isEmpty);
        expect(loaded.day.tags, isEmpty);
        expect(loaded.day.note, isEmpty);
      }
      await blocker;
      expect(await LocalDb.storeIdentity(), isNot(before));
      expect(await LocalDb.journalRows(), isEmpty);
    });
  }

  test('rough night can retry the same capture after reset ends without a wipe', () async {
    ResetGate.enter();
    try {
      final edit = days.capture();
      final opening = days.openEditor();
      await expectLater(opening, throwsStateError);
      var calls = 0;
      JournalDay apply(JournalDay day) {
        calls++;
        return JournalDay(_date, ['stress'], day.note);
      }
      expect(await edit(_date, apply), isA<StepFailed>());
      expect(calls, 0);
      ResetGate.leave();
      expect(await edit(_date, apply), isA<Done>());
      expect(calls, 1);
    } finally {
      ResetGate.resetForTest();
    }
  });

  for (final abort in [true, false]) {
    test('retained editor and rough night follow the committed store (abort=$abort)', () async {
      final repo = createLocalRepository(getProfileMap: () => {}, journalDays: days);
      await LocalDb.putJournal(_date, '["prior"]', 'before');
      await LocalDb.putJournalMetrics(_date, {'water_ml': const JournalMetricValue(500)});
      final binding = await days.openEditor();
      final loaded = await repo.getJournalDay(_date);
      final metrics = await repo.getJournalMetrics(_date);
      final draft = JournalDraft(loaded, JournalDay(_date, loaded.tags, 'typed note'), binding.edit);
      final rough = days.capture();
      final before = await LocalDb.storeIdentity();
      var callbacks = 0;
      Future<void> save() => repo.saveJournal(binding, () async {
        callbacks++;
        await repo.editJournalMetrics(_date, (values) {
          values['water_ml'] = JournalMetricValue(metrics['water_ml']!.value + 250);
        });
        final result = await draft.submit();
        if (result is StepFailed) throw result.error;
      });
      JournalDay add(JournalDay d) => JournalDay(_date, [
        ...d.tags, if (!d.tags.contains('stress')) 'stress',
      ], d.note);

      // Force a real rollback after the editor has loaded. Also start a
      // second card while the wipe is already queued behind a busy writer.
      if (abort) {
        await db.execute("CREATE TRIGGER abort_wipe BEFORE DELETE ON journal "
            "BEGIN SELECT RAISE(ABORT, 'transient wipe failure'); END");
      }
      final entered = Completer<void>(), release = Completer<void>();
      final writer = StoreGate().write((tx) async {
        entered.complete();
        await release.future;
      }, generation: LocalDb.storeGeneration);
      await entered.future;
      ResetGate.enter();
      late JournalEdit pending, duringCleanup;
      try {
        final wipe = withStorageOperation(() => LocalDb.wipeAll());
        await Future<void>.delayed(Duration.zero);
        pending = days.capture();
        release.complete();
        await writer;
        if (abort) {
          await expectLater(wipe, throwsA(isA<DatabaseException>()));
        } else {
          await wipe;
        }
        duringCleanup = days.capture();
        await expectLater(save(), throwsStateError);
        expect(await rough(_date, add), isA<StepFailed>());
        expect(callbacks, 0);
      } finally {
        ResetGate.leave();
        if (abort) await db.execute('DROP TRIGGER abort_wipe');
      }

      expect(await LocalDb.storeIdentity() == before, abort);
      if (!abort) {
        await expectLater(save(), throwsStateError);
        expect(await binding.edit(_date, add), isA<StepFailed>());
        expect(await rough(_date, add), isA<StepFailed>());
        expect(await pending(_date, add), isA<StepFailed>());
        expect(await duringCleanup(_date, add), isA<StepFailed>());
        expect(callbacks, 0);
        expect(await LocalDb.journalRows(), isEmpty);
        expect(await repo.getJournalMetrics(_date), isEmpty);
        return;
      }
      expect((await repo.getJournalDay(_date)).note, 'before');
      expect((await repo.getJournalMetrics(_date))['water_ml']?.value, 500);
      final errors = <Object>[];
      final results = <Step>[];
      for (var i = 0; i < 3; i++) {
        try {
          await save();
        } catch (error) {
          errors.add(error);
        }
        results.add(await rough(_date, add));
      }
      expect([errors.length, callbacks, results.whereType<StepFailed>().length], [0, 3, 0]);
      expect(results, [isA<Done>(), isA<AlreadyDone>(), isA<AlreadyDone>()]);
      expect(await pending(_date, add), isA<AlreadyDone>());
      await LocalDb.close();
      db = await LocalDb.instance;
      expect(await duringCleanup(_date, add), isA<AlreadyDone>());
      expect((await repo.getJournalMetrics(_date))['water_ml']?.value, 750);
      final day = await repo.getJournalDay(_date);
      expect(day.note, 'typed note');
      expect(day.tags, ['prior', 'stress']);
    });
  }

  test('a loaded journal capture survives reopening the same store', () async {
    final repo = createLocalRepository(getProfileMap: () => {}, journalDays: days);
    final binding = await days.openEditor();
    final identity = await LocalDb.storeIdentity();
    await LocalDb.close();
    db = await LocalDb.instance;
    expect(await LocalDb.storeIdentity(), identity);
    expect(await binding.edit(_date, (_) => JournalDay(_date, [], 'reopened')), isA<Done>());
    var called = false;
    await repo.saveJournal(binding, () async { called = true; });
    expect(called, isTrue);
    expect((await row())['note'], 'reopened');
  });

  test('a sheet continues after a closed handle between rows', () async {
    final file = await sheet();
    await file.writeAsString('$_other,,third\n', mode: FileMode.append);
    final edit = days.capture();
    final result = await importJournalCsvFile(file.path, edit: (day, change, {bool replace = false}) async {
      if (day == _second) await LocalDb.close();
      return edit(day, change, replace: replace);
    });
    expect(result.imported, 3);
    db = await LocalDb.instance;
    expect((await row(_other))['note'], 'third');
  });

  test('wipe, merge and installing a copy invalidate both save paths', () async {
    FlutterSecureStorage.setMockInitialValues({});
    await LocalDb.putJournal(_date, '[]', 'copy');
    final original = await LocalDb.storeIdentity();
    final copy = await LocalDb.exportCopy();
    // A legacy or raw copy can carry this very store's identity.
    final stage = await openDatabase(copy, singleInstance: false);
    try {
      await stage.execute('CREATE TABLE IF NOT EXISTS store_identity ('
          'singleton INTEGER PRIMARY KEY, id TEXT NOT NULL)');
      await stage.insert('store_identity', {'singleton': 1, 'id': original},
          conflictAlgorithm: ConflictAlgorithm.replace);
    } finally {
      await stage.close();
    }
    final repo = createLocalRepository(getProfileMap: () => {}, journalDays: days);
    Future<void> check(Future<void> Function() replace) async {
      final before = await LocalDb.storeIdentity();
      final binding = await days.openEditor();
      var called = false;
      await replace();
      db = await LocalDb.instance;
      expect(await LocalDb.storeIdentity(), isNot(before));
      expect(await binding.edit(_date, (d) { called = true; return d; }), isA<StepFailed>());
      await expectLater(repo.saveJournal(binding, () async { called = true; }), throwsStateError);
      expect(called, isFalse);
    }
    await check(() => LocalDb.restoreStoreCopy(copy, freeBytes: () async => 1 << 30));
    await check(() async { await LocalDb.wipeAll(); });
    await check(() async { await LocalDb.importFromDbFile(copy); });
    expect((await row())['note'], 'copy');
  });

  test('only explicit replacement repairs damaged tags', () async {
    final repo = createLocalRepository(getProfileMap: () => {}, journalDays: days);
    await LocalDb.putJournal(_date, '[', 'keep');
    expect(await days.edit(_date, (day) => day), isA<StepFailed>());
    expect((await row())['tags_json'], '[');
    await repo.postJournal(_date, [tag, tag], 'repaired');
    expect(jsonDecode((await row())['tags_json'] as String), [tag, tag]);
    final restored = await row();
    final line = csvRow([_date, journalTagsOf(restored['tags_json']), restored['note']]);
    final file = await sheet();
    await file.writeAsString('date,tags,note\n$line\n');
    await LocalDb.putJournal(_date, '[1]', 'keep');
    expect((await importJournalCsvFile(file.path, edit: days.capture())).imported, 1);
    expect((await row())['note'], 'repaired');
    expect(jsonDecode((await row())['tags_json'] as String), [tag, tag]);
  });

  test('draft tag additions and removals count occurrences', () {
    final one = JournalDay(_date, [tag], '');
    final two = JournalDay(_date, [tag, tag], '');
    expect(one.applyDraft(one, two).tags, two.tags);
    expect(two.applyDraft(two, one).tags, one.tags);
    final current = JournalDay(_date, ['other', tag, tag, 'new'], '');
    expect(current.applyDraft(two, one).tags, ['other', tag, 'new']);
    expect(current.applyDraft(one, two).tags, current.tags);
    expect(current.applyDraft(two, two).tags, current.tags);
  });

  test('independent notes on an empty day start on separate lines', () {
    final empty = JournalDay(_date, [], '');
    final first = JournalDay(_date, [], 'Had coffee');
    final next = JournalDay(_date, [], 'Slept badly');
    expect(first.applyDraft(empty, next).note, 'Had coffee\nSlept badly');
  });

  test('only the same submitted draft is a replay', () async {
    final loaded = JournalDay(_date, [], 'base');
    final draft = JournalDay(_date, [], 'base B');
    await days.edit(_date, (_) => JournalDay(_date, [], 'base A B'));
    final save = JournalDraft(loaded, draft, days.capture());
    final results = await Future.wait([save.submit(), save.submit()]);
    expect(results.whereType<Done>(), hasLength(1));
    expect(results.whereType<AlreadyDone>(), hasLength(1));
    expect((await row())['note'], 'base A B\nB');
    await days.edit(_date, (_) => JournalDay(_date, [], 'base B'));
    expect(await save.submit(), isA<AlreadyDone>());
    expect((await row())['note'], 'base B');
    expect(await JournalDraft(loaded, draft, days.capture()).submit(), isA<Done>());
    expect((await row())['note'], 'base B\nB');
  });

  test('draft_merges_deltas_or_refuses_conflicting_notes', () async {
    final input = ['old', 'remove', 'old'];
    final loaded = JournalDay(_date, input, 'text');
    input.clear();
    expect(loaded.tags, ['old', 'remove', 'old']);
    expect(() => loaded.tags.add('late'), throwsUnsupportedError);
    final stored = JournalDay(_date, [tag, 'remove', 'new', tag], 'text A');
    final draft = JournalDay(_date, ['old', 'new', 'added', 'added'], 'text B');
    final merged = stored.applyDraft(loaded, draft);
    expect(merged.tags, [tag, 'new', tag, 'added', 'added']);
    expect(merged.applyDraft(loaded, draft).tags, merged.tags);
    expect(merged.note, 'text A\nB');
    expect(merged.applyDraft(loaded, draft).note, 'text A\nB\nB');
    // The common prefix cannot count towards an already committed suffix.
    final initial = JournalDay(_date, [], '10');
    final first = JournalDay(_date, [], '100');
    final other = JournalDay(_date, [], '1000');
    expect(first.applyDraft(initial, other).note, '100\n00');
    expect(stored.applyDraft(loaded, loaded).note, 'text A');
    expect(stored.applyDraft(loaded, stored).note, 'text A\nA');
    expect(loaded.applyDraft(loaded, JournalDay(_date, [], '')).note, '');
    expect(() => stored.applyDraft(loaded, JournalDay(_second, [], '')), throwsArgumentError);
    await days.edit(_date, (_) => stored);
    final before = await row();
    final failure = await days.edit(_date,
        (day) => day.applyDraft(loaded, JournalDay(_date, [], 'rewrite')));
    expect(failure, isA<StepFailed>().having((s) => s.error, 'cause', isA<JournalConflict>()));
    expect(await row(), before);
  });

  test('empty_save_clear_noop_and_failed_write_have_distinct_results', () async {
    await LocalDb.close();
    expect(await days.edit(_date, (day) => day), isA<Done>());
    db = await LocalDb.instance;
    expect((await row())['note'], '');
    await db.update('journal', {'updated_at': 12, 'tags_json': ' [ ] '});
    final empty = await row();
    expect(await days.edit(_date, (day) => JournalDay(_date, [], '')), isA<AlreadyDone>());
    expect(await row(), empty);
    await db.execute('''CREATE TRIGGER reject_note BEFORE INSERT ON journal
      BEGIN SELECT RAISE(ABORT, 'failed'); END''');
    final failed = await days.edit(_date, (_) => JournalDay(_date, ['a'], 'first'));
    expect(failed, isA<StepFailed>().having((s) => s.error, 'error', isA<DatabaseException>()));
    expect(await row(), empty);
    await db.execute('DROP TRIGGER reject_note');
    expect(await days.edit(_date, (_) => JournalDay(_date, ['a'], 'first')), isA<Done>());
    expect(await days.edit(_date, (_) => JournalDay(_date, [], '')), isA<Done>());
    expect((await row())['updated_at'], greaterThan(12));
    expect((await row())['tags_json'], '[]');
    await db.execute('DROP TABLE journal');
    var changed = false;
    expect(await days.edit(_date, (day) { changed = true; return day; }), isA<StepFailed>());
    expect(changed, isFalse);
  });

  test('journal_csv_explicit_replacement_keeps_partial_count', () async {
    await LocalDb.putJournal(_date, '["old"]', 'before');
    await LocalDb.putJournal(_other, '["keep"]', 'same');
    await LocalDb.putJournalMetrics(_date, {'mood': const JournalMetricValue(3)});
    final untouched = await row(_other);
    final file = await sheet();
    await db.execute('''CREATE TRIGGER reject_second BEFORE INSERT ON journal
      WHEN NEW.date = '$_second' BEGIN SELECT RAISE(ABORT, 'stop'); END''');
    Future<JournalImportResult> readSheet() => importJournalCsvFile(file.path, edit: days.capture());
    await expectLater(readSheet(), throwsA(isA<ImportWriteInterrupted>()
        .having((e) => e.imported, 'committed', 1)));
    final corrected = await row();
    expect(jsonDecode(corrected['tags_json'] as String), ['corrected', 'fresh']);
    expect(corrected['note'], 'replacement');
    expect(await LocalDb.journalRows(), hasLength(2));
    await db.execute('DROP TRIGGER reject_second');
    expect((await readSheet()).imported, 2);
    expect(await row(), corrected);
    expect(await row(_other), untouched);
    expect((await row(_second))['note'], 'second');
    expect(await LocalDb.journalMetricsForDay(_date), {'mood': const JournalMetricValue(3)});
  });

  test('csv_captured_before_reset_or_replacement_cannot_write', () async {
    final file = await sheet();
    final old = ResetGate.generation;
    ResetGate.enter();
    ResetGate.leave();
    await expectLater(importJournalCsvFile(file.path, edit: days.capture(),
        resetGeneration: old), throwsStateError);
    final release = Completer<void>();
    final barrier = withStorageOperation(() => release.future);
    final pending = importJournalCsvFile(file.path, edit: days.capture());
    try {
      await LocalDb.wipeAll();
    } finally {
      release.complete();
    }
    await barrier;
    await expectLater(pending, throwsA(isA<ImportWriteInterrupted>()
        .having((e) => e.imported, 'committed', 0)));
    expect(await LocalDb.journalRows(), isEmpty);
  });
}
