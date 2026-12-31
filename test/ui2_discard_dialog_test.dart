import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/l10n/app_localizations.dart';
import 'package:openstrap_edge/ui2/profile/report_issue.dart';
import 'package:openstrap_edge/ui2/profile/settings.dart';
import 'package:openstrap_edge/ui2/screens/log_food.dart';
import 'package:openstrap_edge/ui2/ui2.dart';
import 'package:shared_preferences/shared_preferences.dart';

Widget _frame(Widget child, [Locale? locale]) => MaterialApp(
      locale: locale,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      theme: buildTheme(Brightness.light),
      home: child,
    );

void main() {
  testWidgets('the dialog shows the texts it is given and answers with the tap',
      (t) async {
    final answers = <bool>[];
    await t.pumpWidget(_frame(Builder(
        builder: (c) => TextButton(
            onPressed: () async => answers.add(await confirmDiscard(c,
                title: 'Title?', cancel: 'Keep', discard: 'Drop')),
            child: const Text('open')))));
    for (final tap in [
      () => t.tap(find.text('Keep')),
      () => t.tap(find.text('Drop')),
      () => t.binding.handlePopRoute(),
    ]) {
      await t.tap(find.text('open'));
      await t.pumpAndSettle();
      expect(find.text('Title?'), findsOneWidget);
      await tap();
      await t.pumpAndSettle();
      expect(find.text('Title?'), findsNothing);
    }
    expect(answers, [false, true, false]);
  });

  for (final (name, screen, title) in [
    ('report', () => const ReportIssueScreen(), 'Meldung verwerfen?'),
    (
      'profile',
      () => EditProfileView(initial: const {'name': 'A'}, onSave: (_) async {}),
      'Änderungen verwerfen?'
    ),
  ]) {
    testWidgets('the $name screen asks in the app language', (t) async {
      SharedPreferences.setMockInitialValues({});
      t.view.physicalSize = const Size(1200, 3600);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(_frame(screen(), const Locale('de')));
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextField).first, 'typed');
      await t.pumpAndSettle();
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(find.text(title), findsOneWidget);
      expect(find.text('Verwerfen'), findsOneWidget);
      await t.tap(find.text('Abbrechen'));
      await t.pumpAndSettle();
      expect(find.text(title), findsNothing);
      expect(find.text('typed'), findsOneWidget);
    });
  }
}
