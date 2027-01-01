// A settings row keeps its label whole. A value too long to share the line goes
// under the label, and every other value stays on the right edge.

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:openstrap_edge/l10n/app_localizations.dart';
import 'package:openstrap_edge/ui2/profile/profile.dart' show SetRow;
import 'package:openstrap_edge/ui2/screens/log_workout.dart' show dayLabel;
import 'package:openstrap_edge/ui2/theme.dart';

import 'support/bundled_fonts.dart';

void main() {
  setUpAll(loadFonts);

  Future<(Rect row, Rect title, Rect value)> show(
    WidgetTester t, {
    required String title,
    required String value,
    double width = 320,
    double scale = 1.3,
    bool bold = false,
  }) async {
    await t.pumpWidget(
      MaterialApp(
        theme: buildTheme(Brightness.light),
        home: MediaQuery(
          data: MediaQueryData(
            textScaler: TextScaler.linear(scale),
            boldText: bold,
          ),
          child: Scaffold(
            body: SingleChildScrollView(
              child: SizedBox(
                // The card's own margins and padding.
                width: width - 64,
                child: SetRow(
                  LucideIcons.calendar,
                  C.blue,
                  title,
                  value: value,
                  onTap: () {},
                ),
              ),
            ),
          ),
        ),
      ),
    );
    expect(t.takeException(), isNull);
    final label = t.renderObject<RenderParagraph>(find.text(title));
    expect(
      label.size.width,
      // Laid out on a pixel grid, measured off it.
      greaterThan(label.getMinIntrinsicWidth(double.infinity) - 1),
      reason: '"$title" broken inside a word at $width px, ${scale}x, '
          'bold $bold',
    );
    final row = t.getRect(find.byType(SetRow));
    final shown = t.getRect(find.text(value));
    expect(shown.right, lessThanOrEqualTo(row.right));
    return (row, t.getRect(find.text(title)), shown);
  }

  // A session of last year carries the year: the longest date the form shows.
  String lastYear(Locale locale) => dayLabel(
    DateTime(2026, 12, 30),
    now: DateTime(2027, 1, 1),
    l: lookupAppLocalizations(locale),
  );

  for (final locale in AppLocalizations.supportedLocales) {
    testWidgets('$locale: last year\'s date leaves its label whole', (t) async {
      final title = lookupAppLocalizations(locale).logWorkoutDateLabel;
      for (final width in [320.0, 360.0, 390.0]) {
        for (final scale in [1.0, 1.15, 1.3, 2.0]) {
          for (final bold in [false, true]) {
            await show(
              t,
              title: title,
              value: lastYear(locale),
              width: width,
              scale: scale,
              bold: bold,
            );
          }
        }
      }
    });
  }

  testWidgets('a value that fits stays beside its label', (t) async {
    final (row, title, value) = await show(
      t,
      title: 'Datum',
      value: lastYear(const Locale('de')),
      width: 390,
    );
    expect(value.center.dy, closeTo(title.center.dy, 1));
    // The chevron and its gap are all that follows it.
    expect(row.right - value.right, 17 + S.x2);
  });

  testWidgets('a value that does not fit goes under its label', (t) async {
    final (_, title, value) = await show(
      t,
      title: 'Datum',
      value: lastYear(const Locale('de')),
    );
    expect(value.top, greaterThanOrEqualTo(title.bottom));
    expect(value.left, title.left);
  });

  testWidgets('a long label of short words still wraps beside its value', (
    t,
  ) async {
    final (_, title, value) = await show(
      t,
      title: 'Send me a note on any night with no alarm set',
      value: '7:00 PM',
      width: 390,
    );
    expect(value.left, greaterThan(title.left));
    expect(value.center.dy, closeTo(title.center.dy, 1));
  });
}
