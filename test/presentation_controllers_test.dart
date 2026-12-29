import 'dart:ui' show Locale;

import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/l10n/decimal_text.dart';
import 'package:openstrap_edge/l10n/clock_format.dart';
import 'package:openstrap_edge/l10n/locale_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  final platform =
      TestWidgetsFlutterBinding.ensureInitialized().platformDispatcher;

  setUp(() => SharedPreferences.setMockInitialValues({}));
  tearDown(() {
    ClockFormatController.debugReset();
    platform.clearAlwaysUse24HourTestValue();
    platform.clearLocalesTestValue();
  });

  test('clock_modes_keep_midnight_noon_and_wrap', () async {
    final clock = ClockFormatController.seed(ClockFormat.h24);
    addTearDown(clock.dispose);
    expect(formatClockMinute(1445), '00:05');
    await clock.setFormat(ClockFormat.h12);
    expect(formatClock(0, 5), '12:05 AM');
    expect(formatClock(12, 5), '12:05 PM');
    expect(formatClockMinute(1445), '12:05 AM');
  });

  test('system_clock_follows_platform_without_override', () {
    for (final bound in [false, true]) {
      if (bound) {
        final clock = ClockFormatController.seed(ClockFormat.system);
        addTearDown(clock.dispose);
      }
      platform.alwaysUse24HourFormatTestValue = false;
      expect(formatClock(17, 7), '5:07 PM');
      platform.alwaysUse24HourFormatTestValue = true;
      expect(formatClock(17, 7), '17:07');
    }
  });

  test('headless_locale_honors_saved_language', () async {
    platform.localesTestValue = const [Locale('en')];
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('locale_override', 'ru');
    expect(await LocaleController.presentationLanguageCode(), 'ru');
    await prefs.setString('locale_override', 'invalid');
    expect(await LocaleController.presentationLanguageCode(), 'en');
  });

  test('restore_notifies_only_bound_instances_once', () async {
    final clock = ClockFormatController.seed(ClockFormat.h24);
    final locale = LocaleController.seed('en')..useForPresentation();
    addTearDown(clock.dispose);
    addTearDown(locale.dispose);
    var clockChanges = 0;
    var languageChanges = 0;
    clock.addListener(() => clockChanges++);
    locale.addListener(() => languageChanges++);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('clock_format', 'h12');
    await prefs.setString('locale_override', 'ru');
    for (var pass = 0; pass < 2; pass++) {
      await clock.reloadFromPrefs();
      await locale.reloadFromPrefs();
      expect((clockChanges, languageChanges), (1, 1));
      expect(formatClock(17, 7), '5:07 PM');
      expect(displayFixed(1.5, 1), '1,5');
    }
    await prefs.setString('locale_override', 'en');
    final lateBootstrap = await LocaleController.bootstrap();
    expect(lateBootstrap.code, 'en');
    lateBootstrap.dispose();
    expect(await LocaleController.presentationLanguageCode(), 'ru');
    expect(displayFixed(1.5, 1), '1,5');
  });
}
