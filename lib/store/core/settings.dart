import 'dart:convert';

enum StoredKind {
  record, choice, running, claim, rebuilt;

  bool get travels => this == record || this == choice;
}

/// New settings have one fixed key and a codec for their stored string.
/// Legacy preferences keep their original platform types below.
final class StoredSetting<T extends Object> {
  const StoredSetting(this.key, this.kind, this.decode, this.encode,
      {this.pointsAtFile = false});

  final String key;
  final StoredKind kind;
  final T? Function(String) decode;
  final String Function(T) encode;
  final bool pointsAtFile;
}

String _identity(String value) => value;
String? _decodeSnapshot(String raw) => jsonDecode(raw) as String?;

const doubleTapSetting = StoredSetting<String>(
    'gesture_double_tap', StoredKind.choice, _identity, _identity);
const legacyDoubleTap = StoredSetting<String>(
    'gesture_double_tap.capture', StoredKind.running, _decodeSnapshot, jsonEncode);

const settingsByFeature = {
  'gestures': [doubleTapSetting, legacyDoubleTap],
};

final declaredSettings = Map<String, ({String feature, StoredSetting<Object> field})>.unmodifiable({
  for (final owner in settingsByFeature.entries)
    for (final field in owner.value)
      field.key: (feature: owner.key, field: field),
});

const Map<String, String> kPrefsNotBackedUp = {
  'gesture_double_tap.capture': 'one-time recovery of an unsupported choice on this phone',
  'ui.load_memory.v1': 'anonymous presentation estimates belong to this install',
  'install_device_id': 'identifies this install; a restore must not clone it',
  'paired_remote_id': 'BLE address bonded to this phone; pair again',
  'paired_serial': 'identity mirror of the band paired to this phone',
  'paired_generation': 'hardware generation of the band paired to this phone',
  'paired_at_ms': 'when the band was paired to this phone; pair again',
  'paired_band_since': 'BLE handle of the band paired to this phone and when it took over; pair again',
  'paired_worn_on': 'wearing mirror includes a BLE handle; the device-row merge restores the choice',
  'consent_telemetry': 'consent is asked again on each install',
  'consent_health_data': 'consent is asked again on each install',
  'onboard.completed': 'setup progress belongs to this install; a restore must not skip pairing the new band',
  'onboard.skipped_pairing': 'setup progress belongs to this install; pairing is asked again',
  'onboard.saw_profile_setup': 'setup progress belongs to this install; the profile step is asked again',
  'consent_chosen': 'the consent question is asked again as a whole',
  'ai_journal_reasons': 'consent to send journal-derived text to a model host; asked again on each install',
  'coach_api_key_present': 'the keychain payload does not travel; this marker '
      'would claim a key the new phone does not hold',
  'coach_chatgpt_present': 'the secure sign-in session does not travel; '
      'sign in to ChatGPT again on this phone',
  'coach_chatgpt_client_id': 'OAuth client registered for this installation; '
      'a new sign-in registers its own client',
  'coach_chatgpt_host_id': 'identifies this phone to the sign-in service',
  'coach_chatgpt_welcomed': 'the new sign-in must show its welcome on this phone',
  'coach_base_url': 'a custom server address can carry an access key; '
      'a non-default one is reported for re-entry',
  'companion_url': 'a server address a restored file must not be able to set; '
      'it redirects announcements, updates and uploads',
  'med_slot_armed': 'which reminder ids this phone\'s OS holds and when each '
      'is due; the new phone has armed none of them',
  'habit_slot_armed': 'as med_slot_armed, for the habit reminders',
  'db.health_ok': 'when this install\'s database last passed its check; a '
      'restored stamp would skip checking the new one',
  'backup.folder': 'storage-access URI permission belongs to this phone',
  'backup.last_run_ms': 'status of this install\'s automatic backup',
  'backup.last_error': 'status of this install\'s automatic backup',
  'ble.ask_add_pending': 'transient pairing prompt pending on this phone',
  'sleep_live_start_ts': 'a bedtime tap still waiting for its wake tap; on '
      'another phone it would read as a night in progress',
  'live.session_draft': 'unfinished workout entries, including private sessions, stay local',
  'live_session_checkpoint': 'write-ahead step recovery for this phone; replay could duplicate steps',
  'telemetry_outbox': 'queued diagnostics belong to this install and its consent',
  'hr_alert.last_fired_ms': 'a presented-alert time from the old phone; '
      'restoring it silences the first alert here',
  'device_alerts.low_armed': 'low-battery latch belongs to the old band; '
      'the new band must establish its own battery state',
  'device_alerts.low_armed_mask': 'low-battery level latches belong to the '
      'old band; the new band must establish its own battery state',
  'alarm_schedule_cleared': 'records that Cancel-all ran on this phone, so an '
      'import cannot bring a cancelled alarm back',
  'alarm_epoch': 'arm belongs to the old band; the restored schedule must arm again',
  'alarm_once': 'one-time alarms are armed on the band they were set for; a '
      'restore onto another phone or band would carry alarms nothing armed',
  'alarm_remote_id': 'identifies the band that received this phone’s alarm; restored schedules arm again',
  'alarm_epoch_confirmed': 'confirmation belongs to an arm on the old band',
  'alarm_resend_epoch': 'an unanswered cancel on the old band; the restored schedule arms again',
  'alarm_set_at_ms': 'confirmation replay floor for the old band arm',
  'alarm_pending_until': 'pending confirmation window for the old band arm',
  'alarm_latch_alert': 'pending latch alert for the old band arm',
  'alarm_probe_pending': 'legacy pending hardware probe; never resume on another band',
  'alarm_fired_at': 'last fire event from the old band, not the chosen schedule',
  'alarm_fired_for_epoch': 'records that one arm already fired on the old band; '
      'a restored mark would cancel the next arm before it rings',
  'bedtime_guard_budget': 'alerts already sent tonight on this phone; a restored count '
      'would silence or repeat tonight\'s alerts',
  'smart_wake_fired_epoch': 'records that the early buzz fired for one arm on the old band; '
      'a restored latch would suppress the buzz on the next night\'s arm',
  'health_upload_last_ts': 'upload cursor for this installation',
  'health_weight_perm_asked': 'WEIGHT write access is asked per install; '
      'the new install has not asked yet',
  'health_weight_grant_seen': 'the WEIGHT grant is per install; the new '
      'install observes its own',
  'intervals_icu_auto_push': 'belongs to this phone\'s intervals.icu sign-in, '
      'which does not travel; connect again on the new phone',
  'hue_room': 'names a room on the bridge linked to this phone; link the '
      'bridge again on the new phone',
  'integration_calendar_on': 'needs calendar access granted on this phone; '
      'turn it on again here',
  'app_lock': 'the lock is tied to the biometric or passcode set up on this '
      'phone; a restored phone must not come up locked, turn it on again here',
  'voice_enabled': 'voice packs are downloaded per phone and do not travel; '
      'turn cues on again after choosing a voice here',
  'voice_active': 'names a voice pack installed on this phone; a restore does '
      'not bring the pack, so the choice would point at nothing',
  'voice_catalog_body': 'cached copy of the public voice list; refetched on '
      'the new phone',
  'voice_catalog_at_ms': 'when the cached voice list was fetched on this phone',
};

/// The stored type of each backed-up key the app reads with a typed getter.
/// A row of another type is refused, not written: the getter throws on a cast
/// mismatch (int vs double included), on every launch after the restore. A
/// backed-up key missing here is written as-is; the guard test keeps this
/// table complete. Keys in [kPrefsNotBackedUp] need no entry.
const Map<String, String> kPrefTypes = {
  'activity.nap_auto_log_since_sec': 'int',
  'alarm.back_to_sleep_enabled': 'bool',
  'ai.journal_done_day': 'string',
  'ai_evening_enabled': 'bool',
  'ai_evening_min': 'int',
  'ai_journal_enabled': 'bool',
  'ai_journal_min': 'int',
  'ai_morning_enabled': 'bool',
  'ai_morning_min': 'int',
  'athlete_type.sides': 'string',
  'athlete_type.told': 'string',
  'backup.cadence': 'string',
  'band.strap_name': 'string',
  'clock_format': 'string',
  'coach_api': 'string',
  'coach_model': 'string',
  'coach_notes': 'string',
  'coach_timeout_seconds': 'int',
  'coach_use_apple': 'bool',
  'coach_use_chatgpt': 'bool',
  'count_reps': 'bool',
  'cycle_tracking_enabled': 'bool',
  'dev.mode': 'bool',
  'device_alerts.charge_shown_day': 'int',
  'device_alerts.last_charge_event_ts': 'int',
  'device_alerts.last_charge_wall_sec': 'int',
  'gesture_double_tap': 'string',
  'health_auto_import_last_ms': 'int',
  'health_auto_import_workouts': 'bool',
  'health_import_profile_at': 'int',
  'health_import_workouts_at': 'int',
  'health_sync': 'bool',
  'health_workout_import_deleted': 'stringList',
  'health_routeless_workout_uuids': 'stringList',
  'issue_reports_sent': 'string',
  'last_inactivity_ms': 'int',
  'last_recovery_notif_day': 'string',
  'last_staleness_notified_ms': 'int',
  'last_stepgoal_day': 'string',
  'local_profile_json': 'string',
  'locale_override': 'string',
  'notif_alarm_latch_failed': 'bool',
  'notif_alarm_night_check': 'bool',
  'notif_auto_detect': 'bool',
  'notif_battery_levels': 'int',
  'notif_battery_pct': 'int',
  'notif_checkin': 'bool',
  'notif_critical_override': 'bool',
  'notif_device': 'bool',
  'notif_fired_keys': 'stringList',
  'notif_health': 'bool',
  'notif_meds': 'bool',
  'notif_movement': 'bool',
  'notif_nap_detect': 'bool',
  'notif_quiet_enabled': 'bool',
  'notif_quiet_end': 'int',
  'notif_quiet_start': 'int',
  'notif_recovery': 'bool',
  'notif_relay_enabled': 'bool',
  'notif_relay_packages': 'stringList',
  'notif_relay_seen': 'stringList',
  'notif_reminders': 'bool',
  'notif_stepgoal': 'bool',
  'notif_water': 'bool',
  'notif_water_interval': 'int',
  'notif_winddown': 'bool',
  'nutrition.barcode_lookup': 'bool',
  'onboarding_choice': 'string',
  'phone_steps': 'bool',
  'phone_steps_healthstore_purged': 'bool',
  'quit.date': 'string',
  'quit.kind': 'string',
  'rough_night.ask': 'string',
  'rough_night.dismissed': 'string',
  'rough_night.no_drink': 'string',
  'share.map_tiles': 'bool',
  'share.map_tiles.carto': 'bool',
  'integration_weather_on': 'bool',
  'sleep.bedtime_guard_enabled': 'bool',
  'sleep_hmm_stages': 'bool',
  'theme_choice': 'string',
  'ui.shell_tab': 'int',
  'ui.shell_tab.v2': 'int',
  'ui.whats_new_seen_version': 'string',
  'ui.year_wrap_watched': 'int',
  'ui.wearable_show_estimates': 'bool',
  'ui.wearable_side_by_side': 'bool',
  'ui.vitals_only': 'bool',
  'ui.workouts_range': 'string',
  'units_system': 'string',
  'update_checks_enabled': 'bool',
  'whoop_import_deleted_workouts': 'stringList',
  'workout.rpe_skips': 'int',
  'workout.zone_alert_enabled': 'bool',
  'workout.zone_alert_target_zone': 'int',
  'workout.auto_pause': 'bool',
  'workout.ghost_buzz': 'bool',
  'workout.interval_buzz': 'bool',
  'workout.interval_last': 'string',
  'workout.load_carried_last': 'string',
  'habit_reminders': 'string',
  'workout.routines': 'string',
  'workout.rest_by_exercise': 'string',
  'workout.favorite_activities': 'string',
  'workout.show_map': 'bool',
  'workout.live_map': 'bool',
  'log_day_rollover_min': 'int',
  'streak.tier_shown': 'int',
  'hr_alert.target': 'int',
};

/// Dated or per-item key families: (prefix, suffix, stored type).
const List<(String, String, String)> kPrefTypeFamilies = [
  ('ai.briefing.', '', 'string'),
  ('ecg.guard.', '', 'bool'),
  ('ecg.wrist.', '', 'string'),
  ('ecg.maverick.', '', 'bool'),
  // Mirror of the strap's heart rate broadcast, keyed by band id. Travels:
  // the strap's own reading overwrites it on the next connect.
  ('band.hr_broadcast.', '', 'bool'),
  ('notif_fired:', '', 'bool'),
  ('notif_osid:', '', 'int'),
  ('notif_osslot:', '', 'string'),
  ('notif_osnext:', '', 'int'),
  ('nudge.', '.dismissed', 'bool'),
  ('nudge.', '.last_shown_ms', 'int'),
  // Per-scale weighing export state. Backed up, but a restore skips it (see
  // restoreBackupPrefs): it describes the old phone's Health store. A
  // same-phone reinstall can't be told apart, so it re-sends weighings and
  // may stack duplicates in Health. Accepted over never reaching a new phone.
  ('health_weight_exported:', '', 'string'),
  ('health_weight_attempts:', '', 'string'),
  ('health_weight_maybe_landed:', '', 'string'),
  ('health_weight_trimmed:', '', 'string'),
];

/// The stored type the app reads [key] with, or null when it is not known.
String? expectedPrefType(String key) {
  final exact = kPrefTypes[key];
  if (exact != null) return exact;
  for (final (prefix, suffix, type) in kPrefTypeFamilies) {
    if (key.startsWith(prefix) && key.endsWith(suffix)) return type;
  }
  return null;
}

const defaultBatteryAlertPercent = 15;
