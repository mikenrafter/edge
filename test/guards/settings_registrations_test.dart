import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/store/core/settings.dart';
import 'package:openstrap_edge/store/core/tables.dart';

import '../../tool/storage_rules/lib/legacy_preferences.dart';

// S07d after the gesture store took over its two preference opens. Removing
// one file never buys a replacement file, including a part of an old library.
const _ceiling = {
  'ai/ai_prefs.dart',
  'coach/coach_chatgpt.dart',
  'coach/coach_config.dart',
  'compute/derivation_engine.dart',
  'data/auto_backup.dart',
  'data/backup_extras.dart',
  'data/db.dart',
  'data/db_restore_open.dart',
  'ecg/ecg_guard_store.dart',
  'health/auto_workout_import.dart',
  'health/health_export.dart',
  'health/health_import_state.dart',
  'health/health_nap_export.dart',
  'health/health_weight_export.dart',
  'health/health_workout_import.dart',
  'health/phone_pedometer.dart',
  'import/whoop_import.dart',
  'integrations/calendar.dart',
  'integrations/ecg_report.dart',
  'integrations/hue.dart',
  'integrations/intervals_icu.dart',
  'integrations/weather.dart',
  'l10n/clock_format.dart',
  'l10n/locale_controller.dart',
  'notify/device_alerts.dart',
  'notify/fired_keys.dart',
  'notify/notification_center.dart',
  'notify/notification_ids.dart',
  'notify/notification_prefs.dart',
  'notify/notification_relay.dart',
  'platform/prefs.dart',
  'platform/vitals_only.dart',
  'state/app_state.dart',
  'state/units_controller.dart',
  'support/issue_report.dart',
  'sync/background_sync.dart',
  'sync/ios_bg_task.dart',
  'sync/ios_shortcut_sync.dart',
  'sync/paired_device.dart',
  'telemetry/health_uploader.dart',
  'telemetry/telemetry_service.dart',
  'theme/theme_controller.dart',
  'ui2/screens/wellness_screen.dart',
  'voice/voice_catalog.dart',
  'voice/voice_store.dart',
};

void main() {
  test('the opener ceiling shrinks with resolved physical uses', () async {
    expect(legacyOpeners.difference(_ceiling), isEmpty);
    final result = await Process.run('dart', [
      'test/guards/preference_inventory.dart',
    ]);
    expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
  });

  test('only legacy settings have dynamic keys', () {
    expect(kPrefTypeFamilies, [
      ('ai.briefing.', '', 'string'),
      ('ecg.guard.', '', 'bool'),
      ('ecg.wrist.', '', 'string'),
      ('ecg.maverick.', '', 'bool'),
      ('band.hr_broadcast.', '', 'bool'),
      ('notif_fired:', '', 'bool'),
      ('notif_osid:', '', 'int'),
      ('notif_osslot:', '', 'string'),
      ('notif_osnext:', '', 'int'),
      ('nudge.', '.dismissed', 'bool'),
      ('nudge.', '.last_shown_ms', 'int'),
      ('health_weight_exported:', '', 'string'),
      ('health_weight_attempts:', '', 'string'),
      ('health_weight_maybe_landed:', '', 'string'),
      ('health_weight_trimmed:', '', 'string'),
    ]);
    final keys = <String>{};
    for (final field in kFeatureStores.expand((store) => store.settings)) {
      expect(keys.add(field.key), isTrue, reason: field.key);
      expect(field.key, isNotEmpty);
      if (field.kind == StoredKind.choice) {
        expect(kPrefTypes[field.key], 'string');
      } else {
        expect(kPrefsNotBackedUp.containsKey(field.key), isTrue);
      }
    }
    expect(
      keys,
      containsAll(['gesture_double_tap', 'gesture_double_tap.capture']),
    );
    final folders = <(String, String)>{};
    for (final folder in kFeatureStores.expand((s) => s.files)) {
      expect(folders.add((folder.creator, folder.path)), isTrue);
      expect(folder.contents, isNotEmpty);
      expect(File('lib/${folder.creator}').existsSync(), isTrue);
    }
    expect(folders, hasLength(18));
  });
}
