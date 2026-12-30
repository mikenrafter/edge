import 'dart:async';

import 'package:flutter/material.dart' hide Step;
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/data/journal_fields.dart';
import 'package:openstrap_edge/data/local_repository.dart';
import 'package:openstrap_edge/journal/core/journal_days.dart';
import 'package:openstrap_edge/state/app_state.dart';
import 'package:openstrap_edge/store/core/small_stores.dart';
import 'package:openstrap_edge/ui2/screens/journal_compose.dart';
import 'package:openstrap_edge/ui2/screens/rough_night.dart';
import 'package:openstrap_edge/ui2/ui2.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/journal_days_fixture.dart';

const date = '2025-09-14';
const old = 'moment 11:23';

class _Repo extends LocalRepository {
  final rows = {date: JournalDay(date, [old, old, 'sick'], 'base')};
  @override
  late final TestDays journalDays = TestDays(
    (id) => rows[id] ?? JournalDay(id, [], ''),
    (id, tags, note) async => rows[id] = JournalDay(id, tags, note),
  );
  @override
  Future<List<JournalFieldSpec>> getJournalFields() async => [];
  @override
  Future<Map<String, JournalMetricValue>> getJournalMetrics(String date) async => {};
  @override
  Future<void> postJournalMetrics(String date, Map<String, JournalMetricValue> fields) async {}
  @override
  Future<List<Map<String, dynamic>>> getJournal({String range = '30d'}) async => [
    for (final d in rows.values) {'date': d.dayId, 'tags': d.tags, 'note': d.note},
  ];
}

Future<AppState> show(WidgetTester t, Widget child, LocalRepository? repo) async {
  t.view.physicalSize = const Size(1440, 7200);
  t.view.devicePixelRatio = 3;
  addTearDown(t.view.reset);
  final app = AppState.forTesting()..repo = repo;
  addTearDown(app.dispose);
  await t.pumpWidget(ChangeNotifierProvider.value(
    value: app,
    child: MaterialApp(theme: buildTheme(Brightness.light),
      home: const Scaffold(body: Text('home'))),
  ));
  unawaited(Navigator.of(t.element(find.text('home'))).push(
    MaterialPageRoute<void>(builder: (_) => Scaffold(body: child))));
  await t.pumpAndSettle();
  return app;
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('editor keeps removals and appends even a matching suffix', (t) async {
    final repo = _Repo();
    await show(t, const JournalCompose(date: date), repo);
    await t.enterText(find.byType(TextField).last, 'base B');
    repo.rows[date] = JournalDay(date, [old, 'extra', old], 'base A B');
    await t.tap(find.text('Save').first);
    await t.pumpAndSettle();
    expect(repo.rows[date]!.note, 'base A B\nB');
    expect(repo.rows[date]!.tags, [old, 'extra', old]);
    expect(find.text('home'), findsOneWidget);
  });

  testWidgets('one tag removal preserves other occurrences and old taps', (t) async {
    final repo = _Repo();
    repo.rows[date] = JournalDay(date, ['sick', 'sick', old, old], 'note');
    await show(t, const JournalCompose(date: date), repo);
    await t.tap(find.text('sick').first);
    await t.pumpAndSettle();
    await t.tap(find.text('Save').first);
    await t.pumpAndSettle();
    expect(repo.rows[date]!.tags, ['sick', old, old]);
    expect(repo.rows[date]!.note, 'note');
  });

  testWidgets('failed_save_keeps_text_and_says_unsaved', (t) async {
    final repo = _Repo();
    final app = await show(t, const JournalCompose(date: date), repo);
    final gate = Completer<Step?>();
    repo.journalDays.before = (_) => gate.future;
    await t.enterText(find.byType(TextField).last, 'draft');
    final button = find.text('Save').first;
    await t.tap(button);
    await t.tap(button);
    await t.pump();
    await t.binding.handlePopRoute();
    await t.pump();
    expect(find.text('draft'), findsOneWidget);
    expect(find.byType(AlertDialog), findsNothing);
    expect(repo.journalDays.attempts, [date]);
    gate.complete(StepFailed(StateError('refused')));
    await t.pumpAndSettle();
    expect(find.text('draft'), findsOneWidget);
    expect(find.byType(SnackBar), findsOneWidget);
    app.repo = null;
    await t.tap(button);
    await t.pumpAndSettle();
    expect(find.text('draft'), findsOneWidget);
    app.repo = repo;
    repo.journalDays.before = null;
    repo.journalDays.generation++;
    await t.tap(button);
    await t.pumpAndSettle();
    expect(repo.rows[date]!.note, 'base');
    expect(find.text('draft'), findsOneWidget);
    expect(repo.journalDays.attempts, [date, date]);
  });

  testWidgets('rough night retries only the unfinished day', (t) async {
    final repo = _Repo();
    const prior = '2025-09-13';
    repo.journalDays.before = (d) async => d == date ? StepFailed(StateError('write')) : null;
    var dismissed = 0;
    await show(t, RoughNightCard(
      night: const RoughNight(day: date, descriptor: 'night', signs: 2,
          moved: ['test'], knows: []),
      ask: 'on', onDismiss: () => dismissed++,
    ), repo);
    Future<void> tap(String text) async {
      await t.tap(find.text(text).first);
      await t.pumpAndSettle();
    }
    await tap('alcohol');
    await tap('stress');
    await tap('Log it for that night');
    expect(repo.rows[prior]?.tags, ['alcohol']);
    expect(dismissed, 0);
    expect(find.textContaining('Part of that'), findsOneWidget);
    repo.rows[prior] = JournalDay(prior, [], 'removed elsewhere');
    repo.rows[date] = JournalDay(date, [old, old], 'coach');
    repo.journalDays.before = null;
    await tap('Log it for that night');
    expect(repo.journalDays.attempts, [prior, date, date]);
    expect(repo.rows[prior]!.tags, isEmpty);
    expect(repo.rows[date]!.tags, [old, old, 'stress']);
    expect(repo.rows[date]!.note, 'coach');
    expect(dismissed, 1);
  });
}
