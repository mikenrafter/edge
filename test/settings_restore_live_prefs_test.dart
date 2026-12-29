// A backup restore rewrites the barcode-lookup and workout-map prefs while a
// full Settings screen is mounted; the rows must show, and flip from, the
// stored value rather than a copy taken at mount.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/data/off_lookup.dart';
import 'package:openstrap_edge/data/storage_operation.dart';
import 'package:openstrap_edge/l10n/app_localizations.dart';
import 'package:openstrap_edge/state/app_state.dart';
import 'package:openstrap_edge/l10n/clock_format.dart';
import 'package:openstrap_edge/platform/prefs.dart';
import 'package:openstrap_edge/state/units_controller.dart';
import 'package:openstrap_edge/theme/theme_controller.dart';
import 'package:openstrap_edge/ui2/activity/tiles.dart';
import 'package:openstrap_edge/ui2/profile/settings.dart';
import 'package:openstrap_edge/ui2/ui2.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _AlarmDue extends AppState {
  _AlarmDue() : super.forTesting();

  @override
  Future<String?> resetAllData() async => throw StorageRingRefusal();
}

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await Prefs.reload();
  });

  Future<void> open(WidgetTester t, AppState app, {Locale? locale}) async {
    t.view.physicalSize = const Size(390 * 3, 6000 * 3);
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    addTearDown(app.dispose);
    await t.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<AppState>.value(value: app),
        ChangeNotifierProvider(
            create: (_) => UnitsController.seed(UnitSystem.metric)),
        ChangeNotifierProvider(
            create: (_) =>
                ThemeController.seed(AppThemeChoice.light, Brightness.light)),
        ChangeNotifierProvider(
            create: (_) => ClockFormatController.seed(ClockFormat.system)),
      ],
      child: MaterialApp(
        locale: locale,
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        theme: buildTheme(Brightness.light),
        home: const MoreSettings(),
      ),
    ));
    await t.pump();
  }

  testWidgets('a refused reset explains when to retry in the chosen language', (t) async {
    const locale = Locale('es');
    final l = lookupAppLocalizations(locale);
    await open(t, _AlarmDue(), locale: locale);
    await t.tap(find.text(l.settingsResetAllDataRowTitle));
    await t.pumpAndSettle();
    await t.tap(find.text(l.settingsResetDeleteEverything));
    await t.pumpAndSettle();
    final snack = t.widget<SnackBar>(find.byType(SnackBar));
    final message = (snack.content as Text).data!;
    expect(message, contains('alarma'));
    expect(message, contains('15 minutos'));
    expect(message, isNot(contains('Bad state')));
    expect(message, isNot(startsWith(l.dataFailed(''))));
  });

  testWidgets('rows follow prefs rewritten under a mounted screen', (t) async {
    final app = AppState.forTesting();
    await open(t, app);
    expect(offLookupAllowed, isTrue);

    // what a restore does: write the pref, then the app notifies.
    await Prefs.setBoolAcked(kOffConsentKey, false);
    Prefs.setBool(kWorkoutMapPref, true);
    app.notifyListeners();
    await t.pump();

    await t.tap(find.text('Look barcodes up online'));
    await t.pump();
    // stale copy (true) would have written false again
    expect(offLookupAllowed, isTrue);

    // the restore left the map on; a stale copy (false) would write true again
    await t.tap(find.text('Map on workouts'));
    await t.pump();
    expect(workoutMapOn, isFalse);
  });
}
