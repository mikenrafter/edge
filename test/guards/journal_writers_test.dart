import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:flutter_test/flutter_test.dart';

const _editor = 'lib/ui2/screens/journal_compose.dart';
const _rough = 'lib/ui2/screens/rough_night.dart';
const _coach = 'lib/coach/coach_engine.dart';
const _app = 'lib/state/app_state.dart';
const _welcome = 'lib/ui2/onboarding/welcome.dart';
const _csv = 'lib/import/journal_csv_import.dart';
const _repo = 'lib/data/local_repository_impl.dart';
const _api = 'lib/data/local_repository.dart';
const _db = 'lib/data/db.dart';
const _part = 'lib/data/db_user_activity.dart';
const _store = 'lib/journal/journal.dart';
const _core = 'lib/journal/core/journal_days.dart';

// Count references including tear-offs and forwarding helpers. A new caller
// cannot use an old writer without increasing that writer's inventory.
const _limits = {
  'postJournal': {_repo: 1, _api: 1},
  'putJournal': {_db: 1},
  '_ldbPutJournal': {_part: 2, _db: 1},
  'editJournalIn': {_store: 1, _db: 1},
  '_ldbEditJournalIn': {_part: 1, _db: 1},
  'JournalDayStore': {'lib/main.dart': 2, _store: 1},
  'importJournalCsvFile': {_csv: 1, _welcome: 1},
  'journalDays': {
    _api: 1, _repo: 3, _app: 8, _editor: 1, _rough: 1, _coach: 1,
    _welcome: 1, 'lib/main.dart': 1,
  },
};

final _sql = RegExp(
    r'''\b(?:insert(?: or \w+)? into|replace into|delete from|update(?: or \w+)?)\s+(?:\w+\.)?["'\x60\[]?journal\b''',
    caseSensitive: false);
final _write = RegExp(
    r'''\b(?:insert|update|delete)\s*\(\s*["']journal["']''');

List<String> _violations(String path, String source) {
  if (!source.toLowerCase().contains('journal')) return [];
  final unit = parseString(content: source).unit;
  final words = <String>[];
  for (var t = unit.beginToken; !t.isEof; t = t.next!) {
    words.add(t.lexeme);
  }
  final text = words.join(' ');
  final errors = <String>[];
  for (final entry in _limits.entries) {
    if (words.where((word) => word == entry.key).length > (entry.value[path] ?? 0)) {
      errors.add(entry.key);
    }
  }
  // Only compatibility postJournal and a corrected sheet may discard
  // the loaded value. The editor, coach and rough night always send deltas.
  if (const {_editor, _rough, _coach, _app, _welcome, _core}.contains(path) &&
      text.contains('replace :')) {
    errors.add('whole-day replacement');
  }
  if (_sql.hasMatch(text) ||
      _write.allMatches(text).length > (path == _part ? 1 : 0)) {
    errors.add('raw write');
  }
  if (path != _core && path != _store && path != _csv &&
      !const {_app, _api, _repo, _editor, _rough, _coach, _welcome, 'lib/main.dart'}.contains(path) &&
      words.any(const {'JournalDays', 'JournalEdit', 'JournalDraft', 'JournalBinding'}.contains)) {
    errors.add('unregistered caller');
  }
  return errors;
}

void main() {
  test('four_callers_cannot_replace_a_day', () {
    for (final file in Directory('lib').listSync(recursive: true).whereType<File>()) {
      if (!file.path.endsWith('.dart')) continue;
      expect(_violations(file.path, file.readAsStringSync()), isEmpty, reason: file.path);
    }
    for (final body in [
      'repo.postJournal(d, [], n);',
      'final put = LocalDb.putJournal; put(d, tags, n);',
      'final rows = await r.getJournal(); await r.postJournal(d, rows, n);',
      'await tx.insert("journal", row);',
      '''db.rawUpdate('UPDATE "journal" SET note = ?', [note]);''',
      'final change = api.journalDays.capture();',
      'JournalEdit edit = supplied; await edit(d, (_) => replacement);',
    ]) {
      expect(_violations('lib/fifth.dart', 'f() async { $body }'), isNotEmpty, reason: body);
    }
    for (final path in [_editor, _rough, _coach]) {
      expect(_violations(path, 'f(JournalEdit edit) => edit(d, change, replace: true);'),
          contains('whole-day replacement'));
    }
    String source(String path) => parseString(content: File(path).readAsStringSync()).unit.toSource();
    final editor = source(_editor);
    const open = 'await repo.journalDays.openEditor()';
    expect(editor, contains(open));
    for (final read in ['repo.getJournalFields(', 'repo.getJournalMetrics(', 'repo.getJournalDay(']) {
      expect(editor.indexOf(read), greaterThan(editor.indexOf(open)), reason: read);
    }
    expect(editor, contains('entry.repo.saveJournal(entry.binding,'));
    expect(editor, contains('JournalDraft(loaded, draft, entry.binding.edit)'));
    for (final path in [_coach, _rough, _welcome]) {
      expect(source(path), contains('journalDays.capture()'), reason: path);
    }
    expect(source(_csv), contains('JournalDay(row.date, row.tags, row.note)'));
    expect(source(_app), isNot(contains('postJournal(')));
    expect(source(_app), isNot(contains('getJournal(')));
    expect(source('lib/main.dart'), contains('MomentStore(erased: stores.erased)'));
    expect(source('lib/sync/background_sync.dart'), isNot(contains('MomentStore')));
  });
}
