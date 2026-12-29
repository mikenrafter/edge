// Physical files, including parts. Retire each entry with its last opener.
const legacyOpeners = {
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

// These are the remaining dynamic expressions in main. Each is limited to
// its existing writer and count. The independent backup audit also checks
// the underlying builders, example keys and which values can travel.
const runtimeKeys = <(String, String, String), (int, List<String>)>{
  ('ai/briefing.dart', 'setString', '_slotKey(b.period)'): (
    1,
    ['ai.briefing.morning'],
  ),
  ('ecg/ecg_guard_store.dart', 'setBool', 'guardKey(serial)'): (
    2,
    ['ecg.guard.S1'],
  ),
  ('ecg/ecg_guard_store.dart', 'setBool', 'maverickKey(serial)'): (
    1,
    ['ecg.maverick.S1'],
  ),
  ('ecg/ecg_guard_store.dart', 'setString', 'wristKey(serial)'): (
    1,
    ['ecg.wrist.S1'],
  ),
  ('health/health_import_state.dart', 'setInt', 'what.key'): (
    1,
    ['health_import_profile_at', 'health_import_workouts_at'],
  ),
  (
    'health/health_weight_export.dart',
    'setString',
    'healthWeightAttemptsKey(id)',
  ): (
    1,
    ['health_weight_attempts:x'],
  ),
  (
    'health/health_weight_export.dart',
    'setString',
    'healthWeightExportedKey(id)',
  ): (
    1,
    ['health_weight_exported:x'],
  ),
  (
    'health/health_weight_export.dart',
    'setString',
    'healthWeightMaybeLandedKey(id)',
  ): (
    1,
    ['health_weight_maybe_landed:x'],
  ),
  (
    'health/health_weight_export.dart',
    'setString',
    'healthWeightTrimmedKey(id)',
  ): (
    1,
    ['health_weight_trimmed:x'],
  ),
  ('notify/device_alerts.dart', 'setInt', 'key'): (
    1,
    [
      'device_alerts.last_charge_event_ts',
      'device_alerts.last_charge_wall_sec',
      'device_alerts.charge_shown_day',
      'device_alerts.low_armed',
    ],
  ),
  ('notify/fired_keys.dart', 'setBool', r"'$_prefix$dedupeKey'"): (
    2,
    ['notif_fired:x'],
  ),
  ('notify/fired_keys.dart', 'setBool', r"'$_prefix$k'"): (
    1,
    ['notif_fired:x'],
  ),
  ('notify/notification_center.dart', 'setString', 'prefsKey'): (
    1,
    ['last_recovery_notif_day', 'last_stepgoal_day'],
  ),
  ('notify/notification_ids.dart', 'setInt', 'nextKey'): (
    2,
    ['notif_osnext:x'],
  ),
  ('notify/notification_ids.dart', 'setInt', 'slotKey'): (2, ['notif_osid:x']),
  ('notify/notification_ids.dart', 'setString', 'ownerKey'): (
    1,
    ['notif_osslot:x'],
  ),
  ('state/app_state.dart', 'setBoolAcked', 'key'): (2, ['band.hr_broadcast.x']),
  ('sync/paired_device.dart', 'setString', 'key'): (
    1,
    ['paired_remote_id', 'paired_serial', 'paired_generation'],
  ),
  ('ui2/nudges.dart', 'setBool', '_dismissedKey(a)'): (
    1,
    ['nudge.test.dismissed'],
  ),
  ('ui2/nudges.dart', 'setInt', '_lastShownKey(a)'): (
    3,
    ['nudge.test.last_shown_ms'],
  ),
  ('ui2/onboarding/pairing.dart', 'setBool', 'key'): (
    1,
    ['onboard.skipped_pairing', 'onboard.saw_profile_setup'],
  ),
};
