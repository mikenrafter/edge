import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/health/health_import_state.dart' show storeName;
import 'package:openstrap_edge/l10n/app_localizations.dart';
import 'package:openstrap_edge/l10n/date_text.dart';
import 'package:openstrap_edge/l10n/display_text.dart';
import 'package:openstrap_edge/l10n/locale_controller.dart';
import 'package:openstrap_edge/models/activity_suggestion.dart';
import 'package:openstrap_edge/stress/session_effect.dart';
import 'package:openstrap_edge/ui2/grammar.dart' show words;
import 'package:openstrap_edge/ui2/profile/settings.dart' show importLabel;
import 'package:openstrap_edge/ui2/screens/calm_breathing.dart'
    show breathingEffectLine;
import 'package:openstrap_edge/ui2/screens/log_workout.dart' show reviewMessage;
import 'package:openstrap_edge/ui2/skeleton/async_section.dart';
import 'package:openstrap_edge/ui2/streak/streak_strings.dart' show dayText;

void main() {
  final translations = [
    null,
    ...AppLocalizations.supportedLocales.map(lookupAppLocalizations),
  ];

  test('precision follows the display language without grouping', () {
    final controller = LocaleController.seed('de')..useForPresentation();
    addTearDown(controller.dispose);
    expect(displayFixed(12.36, 1), '12,4');
    expect(displayFixed(-3, 2), '-3,00');
    expect(displayFixed(1234.8, 0), '1235');
  });

  test('dates and energy units use the requested language', () {
    final german = lookupAppLocalizations(const Locale('de'));
    final russian = lookupAppLocalizations(const Locale('ru'));
    expect(dayText('2026-09-05', german), '5. Sept. 2026');
    expect(dayText('2026-09-05', null), 'Sep 5, 2026');
    expect(dayText(null, german), '');
    expect(dayText('invalid', german), 'invalid');
    expect(words(russian, 'kcal'), 'ккал');
    expect(reviewMessage(ActivityReviewException('kcal'), russian), 'ккал');
    expect(words(null, 'kcal'), 'kcal');
  });

  test('dates use the supplied language and keep absent or invalid days', () {
    for (final l in translations) {
      for (final day in [null, '', 'invalid', '2026-09-05']) {
        expect(dayText(day, l), displayDay(day, l), reason: l?.localeName);
      }
    }
  });

  test('words use the supplied language, including null', () {
    for (final l in translations) {
      for (final text in ['kcal', 'Need 5 more nights', 'unmapped text']) {
        expect(words(l, text), localizedText(l, text), reason: l?.localeName);
        expect(
          reviewMessage(ActivityReviewException(text), l),
          localizedText(l, text),
        );
      }
    }
  });

  test('the import verb reflects a previous import', () {
    for (final l in translations.nonNulls) {
      expect(importLabel(null, l), l.workoutImportFromStore(storeName));
      expect(
        importLabel(DateTime(2026), l),
        l.settingsRefreshFromStore(storeName),
      );
    }
  });

  test('breathing copy distinguishes all five measurement outcomes', () {
    for (final l in translations.nonNulls) {
      for (final (count, direction, line) in [
        (0, 0, l.breathingEffectNone(12)),
        (1, 0, l.breathingEffectSoFar(1, 11)),
        (12, 0, l.breathingEffectNoChange(12)),
        (12, -1, l.breathingEffectLower(12)),
        (12, 1, l.breathingEffectHigher(12)),
      ]) {
        final effect = BreathingEffect(
          pairs: count,
          direction: direction,
          p: count < 12 ? null : .01,
        );
        expect(breathingEffectLine(effect, l), line, reason: l.localeName);
      }
    }
  });

  testWidgets(
    'an unnamed pending region announces loading then updating in German',
    (tester) async {
      Widget page(bool refreshing) => MaterialApp(
        locale: const Locale('de'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: PendingContent(
          pending: true,
          refreshing: refreshing,
          child: const Text('hidden value'),
        ),
      );
      await tester.pumpWidget(page(false));
      await tester.pump(const Duration(seconds: 1));
      expect(find.bySemanticsLabel('Wird geladen'), findsOneWidget);
      expect(find.bySemanticsLabel('hidden value'), findsNothing);
      await tester.pumpWidget(page(true));
      expect(find.bySemanticsLabel('Wird aktualisiert'), findsOneWidget);
      expect(find.bySemanticsLabel('Wird geladen'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
