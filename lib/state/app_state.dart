import '../pilot/alarm_pilot.dart' as pilot;
import '../pilot/wake_runtime.dart';
import '../platform/device_actions.dart';
import '../haptics/pattern_store.dart';
import '../haptics/phone_vibration.dart' show vibratePhoneFor;
import '../l10n/app_localizations.dart';
import '../pilot/alarm_pilot.dart' show selectedAlarmSchedule;
import '../pilot/pilot_flags.dart';
import '../data/sleep_block_store.dart';
import '../util/callable.dart';
import 'coalescing_runner.dart';
import 'package:flutter/foundation.dart' show debugPrintSynchronously;
import '../compute/processing_context.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'package:flutter/services.dart' show HapticFeedback;
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:openstrap_analytics/onehz.dart' as ana;
import 'package:openstrap_protocol/openstrap_protocol.dart' as proto;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter/widgets.dart';
import '../data/home_snapshot_store.dart';
import 'control_operations.dart';
import 'recalc_state.dart';
import 'artifact_warmer.dart';
import 'derive_coordinator.dart';
import 'derive_progress.dart';
export 'control_operations.dart';
export 'derive_coordinator.dart' show DeriveRunHook, RescanHook;
import '../ai/ai_prefs.dart';
import '../ai/briefing.dart';
import '../ai/briefing_engine.dart';
import '../ai/nightly_sweep.dart';
import '../coach/coach_config.dart';
import '../ble/accessory_setup.dart';
import '../ble/adapters/_registry.dart' show kBleHrs, kPolarPmd, kWhoopGen4;
import '../ble/adapters/host.dart' show BandHost;
import '../ble/adapters/whoop_gen4.dart' show WhoopFramedAdapter;
import '../ble/android_background.dart';
import '../ble/ble_engine.dart';
import '../ble/hrs_link.dart';
import '../ble/polar_pmd_link.dart';
import '../demo/demo_data_generator.dart';
import '../ble/live_step_runs.dart';
import '../ble/ble_state.dart';
import '../ble/ios_ble_restore.dart';
import '../ble/session_link.dart' show SessionLink;
import '../cloud/companion_client.dart';
import '../compute/calc_power_policy.dart';
import '../compute/derivation_engine.dart';
import '../compute/derive_perf.dart';
import '../compute/derive_outcome.dart';
import '../compute/derive_scheduler.dart';
import '../compute/quiet_level_seed.dart' show kQuietHrrSeedKey;
import '../compute/inputs/canonical.dart';
import '../compute/manual_session.dart' show supersededSuggestionIds;
import '../compute/hr_max.dart';
import '../compute/inputs/measurement_inputs.dart'
    show
        kWeighedAtMs,
        newestWeighing,
        profileWithWeighing,
        profileWithoutStaleWeighing;
import '../compute/profile.dart';
import '../data/day_label.dart';
import '../data/backup_extras.dart';
import '../data/import_reentry_store.dart';
import '../data/import_progress.dart';
import '../data/import_journal.dart';
import '../data/med_store.dart' show MedDb, MedDef;
import '../data/auto_backup.dart'
    show BackupCadence, BackupOutcome, BackupFolder, AndroidBackupStorage, runBackup;
import '../stress/breath_phases.dart';
import '../data/auto_backup.dart' as backup
    show runBackupIfDue, selectedBackupFolder, saveBackupFolder, deleteAutomaticBackups;
import 'alarm_draft.dart';
import 'alarm_schedule.dart';
import 'gesture_controller.dart';
import 'live_stream_controller.dart';
import 'sync_controller.dart';
import 'workout_controller.dart';
import '../wake/legacy_smart_wake.dart';
import '../wake/natural_wake.dart'
    show
        NaturalStageObserver,
        NaturalWakePlanner,
        kUserInteractionFreshness,
        kUserMotionHalfWindow;
import '../alarm/snooze/alarm_stop_policy.dart';
import '../alarm/snooze/snooze_controller.dart';
import '../alarm/snooze/snooze_schedule.dart';
import '../alarm/snooze/snooze_settings.dart';
import '../gestures/pattern_transcript.dart' show PatternEntry;
import '../haptics/builtin_patterns.dart';
import '../wake/wake_confirmation.dart';
import '../wake/wake_controller.dart';
import '../wake/wake_outcome.dart';
import '../wake/wake_orchestrator.dart';
import '../wake/wake_settings.dart';
import '../wake/wake_stores.dart';
import '../wake/sleep_onset.dart';
import 'package:flutter/foundation.dart' show ValueListenable, defaultTargetPlatform;
import 'capabilities.dart';
import 'feature_flags.dart';
import 'power_source.dart';
import 'locale_controller.dart';
import 'prefs.dart';
import '../ble/adapters/signals.dart' show InputSignal;
import '../sources/source_catalog.dart' show SourceService;
import '../ui2/profile/devices.dart';
import '../ui2/sources/source_views.dart' show SourceViews;
import '../data/db/input_revision_store.dart' show bumpInputRev;
import '../data/db.dart';
import '../data/finalized_day_index_maintenance.dart';
import '../data/sleep_edit_store.dart';
import '../data/sleep_editor.dart';
import '../gestures/moment_review_service.dart';
import '../data/activity_store.dart';
import 'sleep_edit_runner.dart';
import '../ecg/ble_ecg_transport.dart';
import '../ecg/ecg_controller.dart';
import '../ecg/ecg_cues.dart' show kEcgCueRule;
import '../ecg/ecg_guard_store.dart';
import '../ecg/ecg_models.dart';
import '../ecg/ecg_recovery.dart';
import '../gestures/imu_recorder.dart';
import '../gestures/imu_timing.dart';
import '../data/live_coverage_policy.dart';
import '../data/local_repository.dart';
import '../gps/gps_source.dart';
import '../gps/route_tracker.dart';
import '../gps/screen_wake.dart';
import '../data/local_repository_impl.dart';
import '../data/bundle_store.dart';
import '../notify/battery_forecast.dart';
import '../notify/buzz_sequence.dart';
import '../haptics/haptic_slots.dart'
    show isCueSlot, kRelaySlotChannel, kRelaySlotKey;

import '../platform/tasker_play.dart';
import '../notify/med_buzzer.dart';
import '../notify/notification_center.dart';
import '../notify/notification_event.dart';
import '../notify/notification_prefs.dart';
import '../notify/alert_dispatcher.dart';
import '../notify/alert_policy.dart';
import '../notify/alert_rule.dart';
import '../gestures/device_action.dart';
import '../gestures/gesture_settings.dart';
import '../health/auto_workout_import.dart';
import '../health/health_export.dart';
import '../health/phone_pedometer.dart';
import '../import/noop_import.dart';
import '../import/whoop_import.dart';
import '../gestures/ecg_tap_begin.dart';
import '../gestures/alarm_slot_probe.dart';
import '../gestures/termination_probe.dart';
import '../gestures/hardware_probe_runner.dart';
import '../gestures/gesture_failures.dart';
import '../gestures/lab_log.dart';
import '../gestures/moment_stamp.dart';
import '../gestures/strap_event.dart';
import '../gestures/tap_ack.dart';
import '../haptics/band_queue.dart';
import '../haptics/ble_haptics_port.dart';
import '../haptics/gesture_cues.dart';
import '../haptics/example_playback.dart' show HapticCancel, HapticPlayback;
import '../haptics/haptics_service.dart';
import '../haptics/wake_haptics.dart';
import '../haptics/haptic_player.dart' show HapticPlayStart;
import 'live_stream_buffer.dart';
import 'imu_packet.dart';
import '../gestures/breath_gesture.dart' show BreathGesture, BreathPacer;
import 'breathing_controller.dart';
import '../platform/tasker_bridge.dart';
import '../data/models.dart';
import '../notify/device_alerts.dart';
import '../notify/notification_relay.dart';
import '../notify/notification_service.dart';
import '../notify/tap_router.dart';
import '../settings/settings_repository.dart';
import '../notify/water_buzzer.dart';
import '../data/tracks_store.dart' show TracksStore;
import '../tracks/experiment_reminders.dart';
import '../notify/reminder_sleep_gate.dart';
import '../data/assumed_water.dart';
import 'units_controller.dart' show UnitsController;
import '../sync/background_sync.dart' show checkSyncStaleness;
import '../sync/band_ownership.dart';
import '../sync/import_gate.dart';
import '../sync/import_focus.dart';
import '../sync/high_freq_wake_window.dart';
import '../sync/ios_bg_task.dart';
import '../sync/reset_gate.dart';
import '../sync/ios_shortcut_sync.dart';
import '../sync/shortcut_sync_task.dart';
import '../sync/paired_device.dart';
import '../sync/sync_policy.dart';
import '../sync/update_background.dart';
import '../sync/update_coordinator.dart';
import '../telemetry/telemetry_service.dart';
import '../telemetry/health_uploader.dart';
import '../widget/widget_service.dart';
import '../sync/dev_log.dart';
import 'zone_alert.dart';
import 'package:uuid/uuid.dart';
export 'workout_controller.dart' show LiveWorkoutState;
import '../coach/coach_engine.dart';

import '../ble/scale_presence.dart' show ScalePresenceWatcher;
import '../ble/colmi_link.dart' show ColmiLink;
import '../ble/coros_link.dart' show CorosLink;
import '../ble/garmin_link.dart' show GarminLink;
import '../ble/miband_link.dart' show MiBand234Link;
import '../ble/oura_link.dart' show OuraLink;
import '../ble/pebble_link.dart' show PebbleLink;
import '../ble/ultrahuman_link.dart' show UltrahumanLink;

import '../compute/step_calibration_fit.dart';


import '../data/disk_space.dart' show freeDiskBytes;
import '../data/substrate_archive.dart' show SubstrateArchivePolicy;
import '../data/export_retention.dart' show purgeSharedHealthCopies;

export 'derive_coordinator.dart' show DeriveRunHook;

part 'app_state/pairing.dart';
part 'app_state/sleep_edits.dart';
part 'app_state/pilot_wake.dart';

// AppState — the single ChangeNotifier the UI listens to. Orchestrates the BLE
// engine, local DB writes (raw-first), live telemetry, and the screen data SEAM.
//
// CLOUD EXCISED: there is no backend, no auth, no upload. Records are captured
// locally (raw_records / samples / events in lib/data/db.dart) and that is the
// system of record. Screens read through `repo` (a LocalRepository — the seam to
// the future on-device analytics re-layer); they no longer talk to a server.
//
// Onboarding gate (see app.dart):
//   not paired → Pairing (LOCAL device pref)
//   else       → main Shell (auto-connect saved band, drain, go live)




// `runBackupIfDue` is also the name of the AppState method below, so the pure
// scheduler is imported under an alias rather than shadowed by it.


/// The onboarding/app gate states, in order. See [AppState.route].
/// Flow: loading → pairing → profile (only if incomplete) → shell. The profile
/// step collects age/weight/height/sex so the on-device analytics can
/// personalize (HRmax, calories, TRIMP); it's skipped once those are set.
///
/// [failed] is start-up itself failing — a state the app can BE in, with a name
/// and a retry, rather than the bare untimed spinner [loading] used to sit on
/// forever when anything in `_init` threw.
enum AppRoute { loading, failed, welcome, pairing, profile, shell }

/// The healed pairing to persist when the band reports [reportedSerial], or
/// null when nothing should change.
///
/// HEALS ONLY — it can never CREATE a pairing. The old inline form guarded on
/// `cleanSn != paired?.serial`, which is TRUE when `paired == null`, and then
/// rebuilt a PairedDevice from `paired?.remoteId ?? state.address`. BleEngine's
/// `_teardownSession` never clears `state.serial`/`state.address` (both are set
/// once in `_doConnect`), so a stale engine-state callback arriving AFTER the
/// user unpaired — e.g. the reconnect loop waking from its backoff delay and
/// calling `engine.clearReconnecting()` in its `finally`, which flips the phase
/// to idle and fires `onState` — silently re-created the pairing on disk and
/// bounced the app from Pairing straight back to the Shell. Unpair/sign-out was
/// undone with no user action at all.
PairedDevice? healedPairing(PairedDevice? current, String? reportedSerial) {
  if (current == null) return null; // nothing to heal — do NOT pair
  final clean = cleanDeviceLabel(reportedSerial);
  if (clean == null || clean == current.serial) return null;
  if (current.remoteId.isEmpty) return null;
  return PairedDevice(current.remoteId, clean, generation: current.generation);
}

/// Whether [dayId]'s night is settled enough to announce its recovery: today's
/// row goes through the same [overnightSettled] gate Home uses (#448), older
/// rows are past it.
@visibleForTesting
bool recoveryNightSettled({
  required String dayId,
  required Map<String, dynamic>? payload,
  required int dataEdgeSec,
  required int nowSec,
}) {
  if (dayId != todayLabel()) return true;
  // A no-sleep window's `value` is the string '—', not a Map.
  final sleep = payload?['sleep'];
  final window = sleep is Map ? sleep['window'] : null;
  final value = window is Map ? window['value'] : null;
  final offsetMs = value is Map ? value['offset_ms'] : null;
  return overnightSettled(
    sleepOffsetSec: offsetMs is num ? offsetMs ~/ 1000 : null,
    dataEdgeSec: dataEdgeSec,
    nowSec: nowSec,
  );
}

/// Test seam for the rollup rebuild after a backup import (an interface, not a
/// function field, so the heavy-calc guard resolves the call).
abstract interface class ImportRollupProbe {
  Future<void> finalize(Profile profile);
}

/// Publishes a WHOOP import's measured copy count on [AppState.importProgress].
class _WhoopCopyProgress implements WhoopImportProgressSink {
  _WhoopCopyProgress(this._app, this._backupsAtStart);
  final AppState _app;
  final int _backupsAtStart;
  @override
  void copied(int done, int total) {
    // A backup that started after this import owns the notifier; publish
    // nothing more, or its failure would be replaced by a stale "importing".
    if (_app._backupStarts != _backupsAtStart) return;
    if (total > 0 && done <= total) {
      _app.importProgress.value =
          ImportCopying(ImportStage.results, done, total, 1, 1);
    }
  }
}

/// The rule behind every buzz the wearer starts by hand (preview, test buzz,
/// find my strap): owner ruling 2026-11-18, these are not alerts.
const AlertRule kBuzzPreviewRule = AlertRule(
  id: 'buzz_preview',
  kind: 'buzzPreview',
  destinations: AlertRule.band,
  executionMode: AlertExecutionMode.phoneLive,
  staleAfter: Duration(seconds: 10),
  channelPolicyId: 'buzz_preview',
);

class AppState extends ChangeNotifier implements ReminderSleepRefresher {
  late final BleEngine engine;

  /// The running import's progress; the importer sets it, null when no import runs.
  final ValueNotifier<ImportProgress?> importProgress = ValueNotifier(null);

  /// The real constructor's [_init] future, so [checkPendingSiriRoute] can
  /// gate itself on it regardless of which call site reaches it first — a
  /// cold launch's very first `resumed` lifecycle callback (app.dart) can
  /// land before [_init] settles just as easily as the constructor's own
  /// unawaited call can, so the guard belongs HERE, once, not duplicated at
  /// every caller. Null under [AppState.forTesting], which never calls
  /// [_init] at all.
  Future<void>? _initDone;

  /// The primary band's route through [BandHost.commitNativeBatch] — see
  /// `WhoopFramedAdapter`'s own header for why `run()` stays unwired this
  /// wave. Constructed right after [engine] since [WhoopFramedAdapter]
  /// delegates to it.
  ///
  /// Not final: the host captures [ResetGate.generation] when it is built and
  /// refuses every commit once a reset has run since, so [resetAllData]
  /// replaces it. Kept, it would refuse every batch for the rest of the
  /// process — the drain never ACKs, and a band paired again after the reset
  /// never syncs until the app restarts.
  late BandHost _bandHost;
  PairedDevice? paired;

  // ── WHOOP MG ECG ──────────────────────────────────────────────────────────
  // The controller owns one reading's lifecycle (lib/ecg/); this object only
  // hosts it, hands it the engine through the transport adapter, and folds
  // its "capturing" into the live-consumer and pause paths.
  final EcgGuardStore _ecgGuard = PrefsEcgGuardStore();
  BleEngineEcgTransport? _ecgTransport;
  EcgController? _ecg;

  /// The ECG owner. Built on first use in the real app; injectable (or
  /// absent) under [AppState.forTesting].
  EcgController get ecg => _ecg ??= _buildEcg();

  /// Whether the paired band was ever positively identified as a WHOOP MG
  /// (a revision-1 HELLO in the MAVERICK interval). Loaded at startup from
  /// the per-serial flag and set the moment an MG identifies itself; the
  /// Health ECG entry is gated on exactly this, so saved readings stay
  /// reachable while the band is away.
  bool pairedIsMaverick = false;

  /// "Keep waveform" (ecg-features): whether a finished reading keeps its
  /// accepted waveform. Off by default: a reading stores its result, heart
  /// rate, signal quality and sample statistics only. Turning it on is the
  /// wearer's explicit choice to save the recording (invariant 14).
  bool ecgKeepWaveform = false;
  static const String _kEcgKeepWaveform = 'ecg_keep_waveform';

  Future<void> setEcgKeepWaveform(bool on) async {
    if (ecgKeepWaveform == on) return;
    ecgKeepWaveform = on;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kEcgKeepWaveform, on);
  }

  /// An ECG cue slot (`ecg.*`) as one band-only dispatcher delivery under
  /// [kEcgCueRule]. It is deliberately NOT an alert rule with preferences: the
  /// breathing alerts' on/off, phone destination and quiet hours do not apply
  /// to a reading the wearer is in the middle of, and no phone notification is
  /// ever made. It still plays through the cue slots, so the band queue and the
  /// haptic budget govern it. The wearer's pattern is read just before it plays.
  Future<void> _playEcgCue(String slot) async {
    await _gestures.loadCues();
    if (_disposed) return;
    final now = DateTime.now();
    await alertDispatcher.dispatch(
      kEcgCueRule,
      eventId: 'ecg:$slot:${now.microsecondsSinceEpoch}',
      sourceTime: now,
      historical: false,
      bandTimeout: const Duration(seconds: 10),
      bandDelivery: () async =>
          _disposed ? BuzzDelivery.rejected : gestureCues.slot(slot),
    );
  }

  EcgController _buildEcg() {
    final t = _ecgTransport ??= BleEngineEcgTransport(
      engine: engine,
      serialOf: () => paired?.serial ?? engine.state.serial,
      onRequestSync: () => engine.requestHistorySync(),
    );
    final c = EcgController(
      transport: t,
      guard: _ecgGuard,
      // A new reading within 10 minutes after a non-final one (not readable or
      // inconclusive) joins its attempt group; nothing is deleted
      // (LocalDb.saveEcgResult). The controller hands no packets unless "Keep
      // waveform" is on.
      save: (r, p) => LocalDb.saveEcgResult(
        r.toRow(),
        [for (final x in p) EcgPacketCodec.toRow(x)],
      ),
      keepWaveform: () => ecgKeepWaveform,
      // Provenance stamped on every new reading (design 04 R3). The band's
      // firmware is null until its hello arrives, and the app version is ''
      // until PackageInfo answers: both are "not recorded", never a blank
      // string stored as a version.
      firmwareVersion: () => engine.bandFirmware,
      appVersion: () => _appVersionLabel.isEmpty ? null : _appVersionLabel,
      utcOffsetMin: (ms) =>
          DateTime.fromMillisecondsSinceEpoch(ms).timeZoneOffset.inMinutes,
      onCue: (slot) => unawaited(_playEcgCue(slot)),
      busyReason: () => activeWorkout != null
          ? 'workout'
          : (breathingActive || breathingWindowOpen)
              ? 'breathing'
              : null,
      holdScreen: ScreenWake.hold,
      releaseScreen: ScreenWake.releaseOwner,
      log: _log,
    );
    // The Device lab's touch counter and ECG touch probe read the same live
    // packets (RAM only). At most one of them holds the stream.
    c.onFrame = (r) {
      hardwareProbes.onFrame(r);
    };
    return c;
  }

  /// READY-time recovery of a retained ECG guard — controller-free, before
  /// the engine publishes READY or claims history (see BleEngine.onReadyEcgRecovery).
  Future<void> _recoverEcgGuardOnReady(BleEngine e) async {
    final t = _ecgTransport ??= BleEngineEcgTransport(
      engine: e,
      serialOf: () => paired?.serial ?? e.state.serial,
      onRequestSync: () => engine.requestHistorySync(),
    );
    await ecgRecoverRetainedGuard(
      guard: _ecgGuard,
      serial: paired?.serial ?? e.state.serial,
      cleanup: t.recoveryCleanup,
      log: _log,
    );
  }

  /// SEAM: the screen data layer. Wired to [LocalRepositoryImpl] in the ctor —
  /// it reads the precomputed day_result / metric_series rows (ZERO heavy
  /// compute on read). Screens still guard on `repo == null` exactly as they did
  /// on `api`.
  LocalRepository? _repo;
  LocalRepository? get repo => _repo;
  set repo(LocalRepository? value) {
    if (_repo != null && !identical(_repo, value)) {
      unawaited(HomeSnapshotStore.invalidate());
    }
    _repo = value;
  }

  /// The on-device compute orchestrator. Kicked (light) after every drain/flush
  /// completion, and (heavy) on foreground finalize + throttled reconnect
  /// backlogs. (The old WorkManager background heavy pass was removed — see the
  /// tombstone in lib/compute/background_derivation.dart.)
  // `background` is final on the engine and picks the concurrency + per-day
  // timeout, so seeding the scheduler alone left a headless first sweep running
  // the foreground budget. Late-initialized, so this reads the value both
  // constructors have already set by the time anything touches `_derive`.
  late final DerivationEngine _derive = DerivationEngine(
    log: _log,
    background: _background,
    offloadActive: () => _deriveScheduler.offloadActive,
    isBackgrounded: () => _background,
  )
    // A pass that lands writes outside a coordinator-run derive (an import's
    // rollup, applied activity reviews, a forced re-derive) publishes through
    // the same gate: freshness, then the bump, debounced.
    ..onSettled = () async {
      if (!_disposed) {
        _deriveCoordinator.publishGate.request();
        unawaited(sleepEditRunner.start(restart:true).catchError((Object e)=>_log('[sleep edit] $e')));
      }
    };
  /// The derive orchestration: scheduler wiring, the pass itself,
  /// recalc state, per-day publish, warmer hand-off. Everything it needs from
  /// here arrives as a callback; it never sees AppState.
  late final DeriveCoordinator _deriveCoordinator = DeriveCoordinator(
    engine: () => _derive,
    profile: () => _profile,
    log: _log,
    notify: notifyListeners,
    isDisposed: () => _disposed,
    repo: () => repo,
    warmHeld: () => _liveSessionActive || _background,
    refreshPhoneStepsToday: _refreshPhoneStepsToday,
    maybeNotifyRecoveryReady: _maybeNotifyRecoveryReady,
    runHealthExport: _runHealthExport,
    healthSyncEnabled: () => healthSyncEnabled,
    telemetryConsent: () => telemetryConsent,
    healthShareConsent: () => healthShareConsent,
    maybeReclaimDiskSpace: _maybeReclaimDiskSpace,
    reminderSleep: this,
  );

  /// The scheduler that decides when a derive pass runs (owned by the
  /// coordinator; the holds and stored-data marks below feed it).
  DeriveScheduler get _deriveScheduler => _deriveCoordinator.scheduler;


  /// Profile fed to the analytics (HRmax/calories/TRIMP personalization).
  Profile get _profile => Profile.fromMap(user);

  DeviceState get device => engine.state;
  final DeviceAlerts _deviceAlerts = DeviceAlerts();

  /// Band-gesture → action mapping (double-tap, etc.). Exposed for the settings UI.
  final GestureSettings gestureSettings = GestureSettings();

  /// The band-gesture seam: the dispatcher, the repeated-double-tap
  /// session, the cues and the failure store. Assigned in both constructors,
  /// before the engine, as the dispatcher was.
  late final GestureController _gestures;

  GestureController _newGestureController() => _buildGestureController();

  GestureController _buildGestureController() => GestureController(
        settings: gestureSettings,
        haptics: haptics,
        deviceLab: deviceLab,
        alertDispatcher: () => alertDispatcher,
        log: _log,
        onMarkMoment: _markMomentFromGesture,
        onWorkoutToggle: _toggleWorkoutFromGesture,
        onSlotAction: _slotActionFromGesture,
        loadPatterns: () => SettingsRepository.instance.patterns(),
        readCueAssignments: () => Prefs.getString(Prefs.hapticsCueAssign, ''),
        readFailures: () => Prefs.getString(Prefs.gestureFailures, ''),
        writeFailures: (json) async => Prefs.setString(Prefs.gestureFailures, json),
        // A Device lab IMU recording owns the tap while it is armed or running.
        labHold: () =>
            (_imuLab?.holdsActions ?? false) || terminationProbe.holdsTaps,
      );

  /// The gestures that failed to activate, newest first, kept across
  /// restarts. Home shows the newest undismissed one; Settings lists them all.
  GestureFailureStore get gestureFailures => _gestures.failures;

  /// The gesture cues (start, follow-up, confirm, failed) over [haptics].
  GestureCues get gestureCues => _gestures.cues;

  /// The last 30 s of every live stream, per device. RAM only: live
  /// high-rate streams are never persisted (invariant 14). Fed from the live
  /// callbacks below; read by the Live devices screen.
  final LiveStreamBuffer liveStreams = LiveStreamBuffer();

  /// Startup measurements for the next IMU gesture session. There is no
  /// session or ownership change in this phase; this only receives packets
  /// that the existing live path already delivered.
  late final ImuTimingRecorder _imuTiming = ImuTimingRecorder(
    onLine: (line) {
      if (deviceLab.isSessionActive) deviceLab.addStep(line);
    },
  );

  ImuTimingRecorder get imuTiming => _imuTiming;

  /// The Device lab's bounded IMU recorder. Created on first use. It owns the
  /// IMU stream only through the `imuLab` owner ([LiveStreamController.setImuLab])
  /// and keeps its capture in RAM until the wearer saves it.
  ImuLabRecorder get imuLab => _imuLab ??= ImuLabRecorder(
        packets: _live.imuPackets,
        setStreamOwner: _live.setImuLab,
        monotonicNow: () => _live.monotonicNow,
        isConnected: () => engine.isConnected,
        context: _imuLabContext,
        lab: deviceLab,
        // The band buzzes once when motion data is usable: the wearer's cue
        // to start moving.
        playReadyCue: () async {
          await _gestures.readyCue(
              'imu_ready:${DateTime.now().microsecondsSinceEpoch}');
        },
      );
  ImuLabRecorder? _imuLab;

  /// `<version>+<build>` of this app, once package info has been read.
  String _appVersionLabel = '';

  /// The id live IMU packets carry for the band (also what the recorder keeps
  /// packets of).
  String get _liveImuDeviceId =>
      paired?.serial ?? engine.state.serial ?? LocalDb.kPrimaryDeviceId;

  ImuLabContext _imuLabContext() {
    final generation = engine.state.generation;
    return ImuLabContext(
      bandModel: engine.isMaverick
          ? 'WHOOP MG'
          : switch (generation) {
              'gen5' => 'WHOOP 5.0',
              'gen4' => 'WHOOP 4.0',
              _ => 'WHOOP (generation unknown)',
            },
      bandFirmware: engine.bandFirmware,
      deviceId: _liveImuDeviceId,
      appVersion: _appVersionLabel,
      protocolVersion: kProtocolPin,
    );
  }
  Stream<ImuPacket> get imuPackets => _live.imuPackets;
  Duration get imuMonotonicNow => _live.monotonicNow;

  @visibleForTesting
  int get debugImuDecodeCount => _live.imuDecodeCount;

  /// The live-stream seam: the owner set the engine reads, the
  /// developer live feed, mounted live-HR views, and the buffer-feeding helpers.
  /// AppState keeps the buffer, the HR trace and the frame router.
  late final LiveStreamController _live = LiveStreamController(
    buffer: liveStreams,
    isBackground: () => _background,
    activeWorkoutType: () => workoutStopPending ? null : activeWorkout?.type,
    breathing: () => breathingActive || breathingWindowOpen,
    reconcile: () => engine.reconcileLiveStreams(),
    clearRadioFallbackAndReconcile: () =>
        engine.clearRadioFallbackAndReconcile(),
    notify: notifyListeners,
    onImuPacket: _imuTiming.packet,
  );

  /// The workout seam: the live workout lifecycle, tick, route
  /// recorder, Live Activity, zone-crossing alert and the live-workout step
  /// state. The pedometer, the resting-HR anchors and the band-alert dispatcher
  /// stay here and are handed in.
  late final WorkoutController _workout = WorkoutController(
    user: () => user,
    linkDeviceFamily: () => engine.linkDeviceFamily,
    clearRadioFallbackAndReconcile: () =>
        engine.clearRadioFallbackAndReconcile(),
    nudgeLive: _nudgeLive,
    setWorkoutActive: (active) => _deriveScheduler.setWorkoutActive(active),
    notify: notifyListeners,
    log: _log,
    liveHr: () => liveHr,
    liveRaw: () => _liveRaw,
    zoneAlertTargetZone: () => zoneAlertTargetZone,
    refreshNightlyRhr: _refreshNightlyRhr,
    restingHr: () => _restingHr,
    liveRestingHr: () => _liveRestingHr,
    observedCeilingBpm: () => _observedCeilingBpm,
    rhr28: () => _rhr28,
    bumpInsights: bumpInsights,
    forceResync: forceResync,
    dismissSupersededSuggestions: _dismissSupersededSuggestions,
    healthSyncEnabled: () => healthSyncEnabled,
    exportToHealth: (row) => _healthExport.exportWorkout(row),
    dispatchBandAlert: _dispatchBandAlert,
    repo: () => repo,
    hostDisposed: () => _disposed,
    liveSensor: () {
      final from = liveHrDeviceId;
      if (from == null) return null;
      if (from == _hrsTraceId) return kBleHrs.id;
      if (from == _pmdTraceId) return kPolarPmd.id;
      return null;
    },
    requestHeavyDerive: () => _deriveScheduler.requestHeavy(storedData: true),
  );

  /// The guided-breathing seam: the session, its quiet windows,
  /// the RR buffer and the coherence recompute. AppState keeps the live-frame
  /// router that feeds it and the alert dispatcher it buzzes through.
  late final BreathingController _breathing = BreathingController(
    isConnected: () => isConnected,
    reconcileLiveStreams: () => engine.reconcileLiveStreams(),
    nudgeLive: _nudgeLive,
    repo: () => repo,
    dispatchBandAlert: _dispatchBandAlert,
    playCue: _playBreathCue,
    notify: notifyListeners,
    now: () => (_breathingNowForTesting ?? DateTime.now)(),
  );
  DateTime Function()? _breathingNowForTesting;

  /// The clock a breathing session is timed by. Tests only — the app never
  /// replaces it.
  @visibleForTesting
  DateTime Function() get breathingNow =>
      _breathingNowForTesting ?? DateTime.now;
  @visibleForTesting
  set breathingNow(DateTime Function() value) =>
      _breathingNowForTesting = value;

  /// The sync-session seam: session start, reconnect loop and
  /// supervisor, backfill timer and history burst, the foreground / background
  /// flag, the foreground lease, the manual sync and the data edge. The engine
  /// and its policies, the record ingest paths, pairing and the alarm / band
  /// prompt programming stay here and are handed in.
  late final SyncController _sync = SyncController(
    initialized: () => initialized,
    initError: () => initError,
    engine: () => engine,
    paired: () => paired,
    log: _log,
    notify: notifyListeners,
    isDisposed: () => _disposed,
    isConnected: () => isConnected,
    deriveCoordinator: () => _deriveCoordinator,
    deriveEngine: () => _derive,
    reanalyzing: () => reanalyzing,
    waitForDerivation: _waitForDerivation,
    phoneStepsEnabled: () => phoneStepsEnabled,
    syncPhoneSteps: () => syncPhoneSteps(),
    ecgOnAppPaused: () async {
      await _ecg?.onAppPaused();
    },
    nudgeLive: _nudgeLive,
    recoverOrphanedLiveSession: _recoverOrphanedLiveSession,
    resetLivePedometer: _resetLivePedometer,
    refreshHighFreqWakeWindow: _refreshHighFreqWakeWindow,
    armNextAlarmOccurrence: _armNextAlarmOccurrence,
    bumpInsights: bumpInsights,
  );

  /// The Device lab's rolling log. RAM only.
  final DeviceLabLog deviceLab = DeviceLabLog();

  /// The Device lab's hardware probes: buzz spacing and ECG touch timing,
  /// one at a time, started only from the lab.
  late final HardwareProbeRunner hardwareProbes = HardwareProbeRunner(
    lab: deviceLab,
    sendBuzz: _probeBuzz,
    sendPattern: _probePattern,
    isConnected: () => engine.isConnected,
    ecgSupported: () => engine.isMaverick,
    ecgBusy: () => ecg.isCapturing,
    beginEcg: _beginEcgForProbe,
    endEcg: () async {
      try {
        await ecg.cancel();
      } catch (_) {}
    },
    isEcgAlive: () => ecg.isCapturing,
    ledger: haptics.ledger,
    // The lab's probes play alone on the band, ahead of waiting alerts, and
    // while the lab screen is open real alerts are held.
    runLab: haptics.runLab,
    beginLab: haptics.beginLab,
    endLab: haptics.endLab,
  );

  /// The Device lab's alarm-slot probe (developer mode): can the band hold
  /// more than one alarm? It replaces the wearer's armed alarm for a few
  /// minutes and ALWAYS puts it back (`finally`), so it runs as one arm flight
  /// ([_runAlarmProbeExclusive]), restores through the normal write sink
  /// ([_restoreRealAlarm]), and leaves a pending-restore marker in prefs while
  /// it runs so a crash mid-probe is cleaned up by the next arm pass
  /// ([_recoverFromProbe]). Its own alarm events never reach
  /// [_handleAlarmEvent] ([AlarmSlotProbeRunner.swallowsEvent]).
  late final AlarmSlotProbeRunner alarmSlotProbe = AlarmSlotProbeRunner(
    lab: deviceLab,
    family: () => engine.linkDeviceFamily,
    developerMode: () => devMode,
    isConnected: () => isConnected,
    heldEpoch: () => alarmEpoch,
    armBusy: () => _armFlight != null,
    arm: (slot, when) => engine.setAlarmSlot(when, slot: slot),
    read: (slot) => engine.readAlarmSlot(slot: slot),
    clear: (slot) => engine.clearAlarmSlot(slot: slot),
    restore: _restoreRealAlarm,
    log: _log,
    ledger: haptics.ledger,
    runExclusive: _runAlarmProbeExclusive,
  );

  /// The Device lab's termination probe (developer mode): how the WHOOP 5 / MG
  /// band reports that haptics stopped (event 100, double tap 14, alarm
  /// EXECUTED). Its alarm scenarios arm the spare probe slot (never the real
  /// alarm's), run as one arm flight like [alarmSlotProbe] and put the real
  /// alarm back through [_restoreRealAlarm]; its own alarm events never reach
  /// [_handleAlarmEvent], and a tap during a run is held for it (`labHold`).
  late final TerminationProbeRunner terminationProbe = TerminationProbeRunner(
    lab: deviceLab,
    family: () => engine.linkDeviceFamily,
    developerMode: () => devMode,
    isConnected: () => isConnected,
    heldEpoch: () => alarmEpoch,
    armBusy: () => _armFlight != null,
    sendPattern: (effects, loop) =>
        _probePattern(effects, loop, (status, ms) {}),
    arm: (slot, when) => engine.setAlarmSlot(when, slot: slot),
    read: (slot) => engine.readAlarmSlot(slot: slot),
    clear: (slot) => engine.clearAlarmSlot(slot: slot),
    restore: _restoreRealAlarm,
    log: _log,
    ledger: haptics.ledger,
    runExclusive: _runAlarmProbeExclusive,
    runLab: haptics.runLab,
    clockRef: () => engine.clockRef,
  );

  /// One ordinary buzz for the buzz probe: still a dispatcher delivery (its
  /// own rule and event id), with the band's reply reported back.
  Future<bool> _probeBuzz(void Function(String? status, int ms) onReply) async {
    final now = DateTime.now();
    final r = await alertDispatcher.dispatch(
      hardwareProbeRule,
      eventId: 'probe:${now.microsecondsSinceEpoch}',
      sourceTime: now,
      historical: false,
      bandDelivery: () => deliverBuzzSequence(BuzzSequence(const [0]),
          buzz: () => engine.buzzBand(onReply: onReply),
          isConnected: () => engine.isConnected),
    );
    final sent = r.targets.contains('band');
    if (!sent) {
      // The buzz probe keeps its own pacing; its run reserved its commands in
      // the limit the alert queue shares and counts each one as it goes.
      deviceLab.addStep('Probe buzz not sent: '
          '${r.suppressionReason ?? 'no reason given'}.');
    }
    return sent;
  }

  /// One custom pattern for the pattern probe: the same dispatcher
  /// delivery as [_probeBuzz], one command.
  Future<bool> _probePattern(List<int> effects, int loop,
      void Function(String? status, int ms) onReply) async {
    final now = DateTime.now();
    final r = await alertDispatcher.dispatch(
      hardwareProbeRule,
      eventId: 'probe:${now.microsecondsSinceEpoch}',
      sourceTime: now,
      historical: false,
      bandDelivery: () async => await engine.buzzMaverickPattern(
              effects: effects, loop: loop, onReply: onReply)
          ? BuzzDelivery.complete
          : BuzzDelivery.rejected,
    );
    final sent = r.targets.contains('band');
    if (!sent) {
      deviceLab.addStep('Probe buzz not sent: '
          '${r.suppressionReason ?? 'no reason given'}.');
    }
    return sent;
  }

  /// The ECG touch probe's stream: the gesture's start path (wrist, guard,
  /// generation checks), persist off, with its own "still wanted" test.
  Future<bool> _beginEcgForProbe() => beginEcgForTap(
        isCurrent: () => hardwareProbes.running == ProbeKind.ecg,
        isCapturing: () => ecg.isCapturing,
        lookupWrist: () async {
          final serial = ecg.transport.serial;
          return serial == null ? null : await ecg.guard.wrist(serial);
        },
        begin: (wrist) =>
            ecg.begin(wrist, persist: false, trace: deviceLab.addStep),
        captureEpoch: () => ecg.captureEpoch,
        cancel: () => ecg.cancel(),
        note: deviceLab.addStep,
      );

  void _labBuzzDiagnostic(String line) {
    if (deviceLab.tracingAt(DateTime.now())) deviceLab.addStep(line);
  }

  late final AlertDispatcher alertDispatcher = AlertDispatcher(
    policy: AlertPolicy.permits,
    fallbackDestination: AlertPolicy.fallback,
    latestRule: AlertPolicy.currentRule,
    phone: () async => false,
    // The default band transport (tap ack, a water or medication buzz with no
    // saved rhythm): one short buzz, in the band queue like everything else.
    band: () async =>
        await haptics.runJob(1, (job) async {
          return await job.write(() async {
            await engine.buzz();
            return true;
          })
              ? BuzzDelivery.complete
              : BuzzDelivery.rejected;
        }) ==
        BuzzDelivery.complete,
    // The default sequence transport also serves NotificationCenter and the
    // water/medication timers; every entry path honors the rule's saved rhythm.
    bandSequence: (s) async =>
        await haptics.deliver(s) == BuzzDelivery.complete,
    bandSequenceDelivery: haptics.deliver,
    // A queued job may wait before it starts; a compiled plan outlasts the
    // taps' own estimate.
    bandQueueWait: kBandQueueWait,
    sequenceTimeout: haptics.sequenceTimeout,
    now: _wakeNow,
    isConnected: () => engine.isConnected,
    supportedTargetsAtDelivery: () => capabilities.bandAlertTargets,
    supportedBandModes: const {
      AlertExecutionMode.phoneLive, AlertExecutionMode.bandNative,
    },
    ledger: const NotificationCenterDeliveryLedger(),
  );

  @visibleForTesting
  AlertDispatcher debugAlertDispatcher({
    required Future<bool> Function() phone,
    required Future<bool> Function() band,
    required bool Function() isConnected,
    Set<String> supportedTargets = const {'phone', 'band'},
    DateTime Function()? now,
  }) => AlertDispatcher(
    phone: phone,
    band: band,
    isConnected: isConnected,
    supportedTargets: supportedTargets,
    now: now,
    ledger: MemoryAlertDeliveryLedger(),
  );

  /// The band's haptics: the queue, its ledger, the ended signal and the
  /// delivery of every rhythm. Only entered from inside an
  /// [alertDispatcher] delivery.
  late final HapticsService haptics = (_hapticsForTesting ??
      HapticsService(
        port: BleEngineHapticsPort(() => engine),
        allowLong: () => Prefs.allowLongHaptics,
        commandLimit: () => Prefs.hapticCommandLimit,
        log: _log,
        planningNow: _wakeNow,
      ));
  HapticsService? _hapticsForTesting;

  /// A rhythm the user just tapped out, played back for them. Still one
  /// dispatcher delivery (own rule, unique event), so it can neither bypass the
  /// band-support checks nor race a real alert's claim. No quiet hours: the
  /// user asked for it.
  ///
  /// [onStart] hears when each compiled command starts playing on the band, so
  /// the editor can follow along (see [HapticsService.deliver]).
  Future<bool> previewBuzzSequence(
    BuzzSequence s, {
    void Function(HapticPlayStart)? onStart,
  }) async {
    final now = DateTime.now();
    final r = await alertDispatcher.dispatch(
      kBuzzPreviewRule,
      eventId: 'preview:${now.microsecondsSinceEpoch}',
      sourceTime: now,
      historical: false,
      bandTimeout: haptics.sequenceTimeout(s),
      bandDelivery: () => haptics.deliver(s, onStart: onStart),
    );
    return r.targets.contains('band');
  }

  /// Plays an example through the same dispatcher and safe band queue. The
  /// example skips only the courtesy cap; its writes remain in the ledger.
  ///
  /// Runs under the example's [HapticCancel] (found in the zone): Stop, a newer
  /// example or leaving the page drops what is still queued and stops further
  /// writes.
  Future<bool> previewBuzzSequenceExample(BuzzSequence s) =>
      _previewBuzzSequence(s,
          ignoreCommandLimit: true,
          cancel: HapticCancel.current,
          // The example listens to the band: it says when the cue starts and
          // when the band is free of it.
          playback: HapticPlayback.current?..expectStart());

  Future<bool> _previewBuzzSequence(
    BuzzSequence s, {
    void Function(HapticPlayStart)? onStart,
    bool ignoreCommandLimit = false,
    HapticCancel? cancel,
    HapticPlayback? playback,
  }) async {
    if (cancel?.cancelled == true) return false;
    final now = DateTime.now();
    final r = await alertDispatcher.dispatch(
      kBuzzPreviewRule,
      eventId: 'preview:${now.microsecondsSinceEpoch}',
      sourceTime: now,
      historical: false,
      bandTimeout: haptics.sequenceTimeout(s),
      bandDelivery: () => ignoreCommandLimit
          ? haptics.deliverExample(s,
              cancel: cancel, playback: playback, onStart: onStart)
          : haptics.deliver(s, onStart: onStart),
    );
    return r.targets.contains('band');
  }

  /// What to tell the wearer when a buzz they started did not go out. Each
  /// reason of [AlertDeliveryOutcome.suppressionReason] says what happened; the
  /// band is blamed only when it refused or never answered.
  @visibleForTesting
  static String userBuzzFailureMessage(String? reason) => switch (reason) {
        'bandUnavailable' => 'Connect your band first.',
        'stale' => 'The buzz took too long to start. Try again.',
        'deliveryUnconfirmed' =>
          'The band did not confirm the buzz. It may still buzz.',
        'deliveryFailed' => 'The band did not take the buzz. Try again.',
        _ => 'The buzz was not sent${reason == null ? '' : ' ($reason)'}.',
      };

  /// The rhythm of alert [ruleId]'s built-in pattern, or null when it cannot
  /// be read (the registry default then applies).
  Future<BuzzSequence?> _builtInRhythm(String ruleId) async {
    try {
      final store = await SettingsRepository.instance.patterns();
      return store.bySystemKey('alert.$ruleId')?.sequence;
    } catch (_) {
      return null;
    }
  }

  Future<AlertDeliveryOutcome> _dispatchBandAlert(
    String ruleId, {
    int? pattern,
    DateTime? sourceTime,
    String? eventId,
    BuzzSequence? sequence,
    // The rule's own delivery in place of its rhythm (wake on the vocabulary).
    // It gets the rhythm that would have played, and RUN_ALARM as one queue
    // job, for a band that cannot take the plan.
    Future<BuzzDelivery> Function(
      BuzzSequence rhythm,
      Future<BuzzDelivery> Function() runAlarm,
    )? deliver,
    Duration? deliverTimeout,
    bool immediate = false,
    Set<String>? transportTargets,
  }) async {
    final time = sourceTime ?? DateTime.now();
    final prefs = await NotificationPrefs.load();
    // A rule with no rhythm of its own plays its built-in pattern (which holds
    // today's default rhythm unless the wearer customised it).
    final rhythm = pattern != null
        ? null
        : sequence ??
              prefs.alertRule(ruleId).buzzSequence ??
              await _builtInRhythm(ruleId) ??
              prefs.buzzSequenceFor(ruleId);
    return alertDispatcher.dispatch(
      prefs.alertRule(ruleId),
      eventId: eventId ?? '$ruleId:${time.microsecondsSinceEpoch}',
      sourceTime: time,
      historical: false,
      transportTargets: transportTargets,
      targetAllowed: (_) => AlertPolicy.releaseClass(prefs.alertRule(ruleId)) == AlertReleaseClass.alwaysPass ||
          !prefs.inQuietHours(DateTime.now().hour * 60 + DateTime.now().minute),
      phoneTransport: () => NotificationCenter.instance.emit(
        NotificationEvent(
          dedupeKey: eventId ?? '$ruleId:${time.microsecondsSinceEpoch}',
          category: NotifCategory.reminders,
          title: switch (ruleId) {
            'zone' => 'Heart-rate zone changed',
            'wake' => 'Wake alarm',
            'breath' => 'Session cue',
            'tasker' => 'Automation alert',
            _ => 'Alert',
          },
          body: 'Your selected alert fired.',
          date: dayLabelOf(time),
        ),
        ruleId: ruleId,
        sourceTime: time,
        phoneOnly: true,
      ),
      // A recorded rhythm can outlast the dispatcher's flat 10 s.
      bandTimeout: pattern != null
          ? null
          : deliverTimeout ?? haptics.sequenceTimeout(rhythm!),
      bandTransport: pattern != null
          ? () async {
              Future<BuzzDelivery> run() => haptics.runJob(1, (job) async {
                    return await job.write(() async {
                      await engine.buzzPattern(pattern);
                      return true;
                    })
                        ? BuzzDelivery.complete
                        : BuzzDelivery.rejected;
                  });
              final delivery = immediate ? haptics.asImmediate(run) : run();
              return await delivery == BuzzDelivery.complete;
            }
          : null,
      // The rule's own rhythm (or its registry default), played as one
      // delivery: the dispatcher's claim covers every step, and survives a
      // partial or unanswered delivery.
      bandDelivery: pattern != null
          ? null
          : deliver != null
              ? () => deliver(
                    rhythm!,
                    () => haptics.runJob(1, (job) async {
                      return await job.write(() async {
                        await engine.runAlarm();
                        return true;
                      })
                          ? BuzzDelivery.complete
                          : BuzzDelivery.rejected;
                    }),
                  )
              : () => haptics.deliver(rhythm!),
    );
  }

  /// A breathing cue slot (`breath.inhale|exhale|hold|done`) as one dispatcher
  /// delivery, or false for a slot this does not know. A 4.0 whose wearer
  /// assigned nothing to the slot plays its per-phase buzz (a pattern number)
  /// through the same dispatcher and queue, so the same rules cover it.
  /// The wearer's assignments are read here, just before the cue, as the
  /// gesture cues' are, so a change on the Haptics screen applies at the next
  /// phase. A phase cue starts immediately or is rejected, so it cannot wait
  /// for command budget, the Device lab, or another haptic job and arrive in a
  /// later phase. The session-complete cue may still wait for the band.
  Future<bool> _playBreathCue(String slot, {required bool skipIfBusy}) async {
    await _gestures.loadCues();
    if (_disposed) return true;
    if (haptics.profile == null && !_gestures.cueAssigned(slot)) {
      final pattern = switch (slot) {
        'breath.inhale' => 1,
        'breath.exhale' => 0,
        'breath.hold' => 2,
        'breath.done' => 4,
        _ => null,
      };
      if (pattern == null) return false;
      await _dispatchBandAlert(
        'breath',
        pattern: pattern,
        immediate: skipIfBusy,
      );
      return true;
    }
    await _dispatchBandAlert(
      'breath',
      deliver: (_, _) async => _disposed
          ? BuzzDelivery.rejected
          : skipIfBusy
              ? haptics.asImmediate(() => gestureCues.slot(slot))
              : gestureCues.slot(slot),
      deliverTimeout: const Duration(seconds: 10),
    );
    return true;
  }

  /// Relay selected phone-app notifications to the strap as a buzz (Android only).
  /// Exposed for the settings UI; buzzes via the live BLE engine when connected.
  late final NotificationRelay notificationRelay = NotificationRelay(
    buzz: () => engine.buzz(),
    buzzForDuration: haptics.buzzForDuration,
    // Every rhythm and matched-haptics pulse goes through the band queue.
    deliverSequence: haptics.deliver,
    sequenceTimeout: haptics.sequenceTimeout,
    // A channel or app with no rhythm of its own plays the relay's built-in.
    defaultSequence: () => _builtInRhythm('relay'),
    runBand: haptics.runJob,
    dispatcher: alertDispatcher,
    isConnected: () => engine.isConnected,
    worn: () => wearReportOf(engine.state.wristOn),
  );

  /// Fires a strap haptic at each water-reminder slot (best-effort, only when
  /// the band is connected). Armed at launch + whenever the toggle changes.
  late final WaterBuzzer _waterBuzzer = WaterBuzzer(
    buzz: () => engine.buzz(),
    dispatcher: alertDispatcher,
    isConnected: () => engine.isConnected,
    // A live app logs "Assume I drank water" at the slot itself, strap or no
    // strap. Off (the default) it logs nothing: catch-up reads the toggle.
    onSlot: (slot) async {
      final now = DateTime.now();
      await catchUpAssumedWater(now: now.isBefore(slot) ? slot : now);
    },
  );

  /// Fires a strap haptic at each scheduled medication dose (best-effort, only
  /// when the band is connected). Same trade as [_waterBuzzer]: the OS
  /// notification is what actually reminds; the buzz is the bonus half that
  /// only works with a live link. Armed from `_ensureRemindersScheduled`,
  /// which is where the med schedule is already read for the OS slots — one
  /// read feeds both surfaces, so they cannot drift apart.
  late final MedBuzzer _medBuzzer = MedBuzzer(
    buzz: () => engine.buzz(),
    dispatcher: alertDispatcher,
    isConnected: () => engine.isConnected,
  );

  /// Tasker integration bridge — listens for Android broadcast intents from
  /// Tasker and buzzes the strap. Wired in the constructor.
  late final TaskerBridge taskerBridge = TaskerBridge(
    buzzPattern: (p) => _dispatchBandAlert('tasker', pattern: p),
    playRequest: _playFromTasker,
    log: _log,
  );

  /// A `tasker_play` request as one delivery of the alert dispatcher, so it
  /// is a plain job of the band queue: held by the haptic budget (no gesture
  /// exemption), by quiet hours and by the Device lab like any alert. An
  /// unknown pattern, or a slot with nothing to play, is ignored and logged.
  Future<void> _playFromTasker(TaskerPlayRequest request) async {
    switch (request) {
      case TaskerPatternPlay(:final patternId):
        final store = await SettingsRepository.instance.patterns();
        final p = store.byId(patternId);
        if (p == null) {
          _log('[tasker] ignored tasker_play: no pattern "$patternId"');
          return;
        }
        await _dispatchBandAlert('tasker', sequence: p.sequence);
      case TaskerSlotPlay(:final slotKey):
        if (isCueSlot(slotKey)) {
          await _gestures.loadCues();
          if (_disposed) return;
          await _dispatchBandAlert(
            'tasker',
            deliver: (_, _) async => _disposed
                ? BuzzDelivery.rejected
                : gestureCues.slot(slotKey),
            deliverTimeout: const Duration(seconds: 10),
          );
          return;
        }
        final rhythm = await _alertSlotRhythm(slotKey);
        if (rhythm == null) {
          _log('[tasker] ignored tasker_play: nothing to play on "$slotKey"');
          return;
        }
        await _dispatchBandAlert('tasker', sequence: rhythm);
    }
  }

  /// What alert slot [slotKey] (`alert.<ruleId>`) plays now: the rule's own
  /// pattern, else its stored or seeded built-in.
  Future<BuzzSequence?> _alertSlotRhythm(String slotKey) async {
    if (!slotKey.startsWith('alert.')) return null;
    try {
      final id = slotKey.substring('alert.'.length);
      final own = slotKey == kRelaySlotKey
          ? (await SettingsRepository.instance.channels())[kRelaySlotChannel]
              ?.buzzSequence
          : (await NotificationPrefs.load()).alertRule(id).buzzSequence;
      if (own != null) return own;
      final store = await SettingsRepository.instance.patterns();
      return (store.bySystemKey(slotKey) ??
              store.bySystemKey(alertPresetKey(slotKey) ?? ''))
          ?.sequence;
    } catch (_) {
      return null;
    }
  }
  Sample? lastSynced;
  // The data edge (the band's own clock, epoch SECONDS, of the newest record we
  // hold) lives in [SyncController]; these are the host's reads and writes of it
  // ([_onRecord], init, [resetAllData], the engine's staleness callback).
  int? get _lastRecTs => _sync.lastRecTs;
  set _lastRecTs(int? v) => _sync.lastRecTs = v;

  /// "Delete everything" is in progress — refuse every record ingest path.
  ///
  /// Now [ResetGate], not a private field: the headless drain
  /// (`runHeadlessSync`) builds its OWN BleEngine with callbacks wired straight
  /// to LocalDb and no AppState in scope, so a flag living here could never be
  /// consulted by it. Same isolate, so one static covers both — see
  /// reset_gate.dart for why that holds and what would break it.
  bool get _resetting => ResetGate.active;
  final List<String> logLines = [];
  // A session start is in flight (the busy latch [SyncController.openSession]
  // sets and clears); screens and tests read and write it here.
  bool get busy => _sync.busy;
  set busy(bool v) => _sync.busy = v;

  String _prevConn = 'disconnected';
  // Last battery snapshot pushed to the Band Battery widget — so we only reload
  // the widget when pct/charging actually change (the engine-state hook fires
  // ~1 Hz on live HR). -2 = never pushed.
  int _widgetBattPct = -2;
  bool? _widgetBattCharging;
  String? _widgetBattName;
  int? _storedBatteryPct;

  /// Raw strapName last seen from the engine — change-gates the per-tick
  /// cleanDeviceLabel/Prefs work in [_onEngineState].
  String? _lastSeenStrapNameRaw;

  /// Band id last seen from the engine — change-gates the `device.adapter_id`
  /// write in [_onEngineState].
  String? _lastSeenGeneration;

  /// Minute-of-day last checked by [_maybeWarnOvernightBattery]'s clock
  /// pre-gate (it runs off the ~1 Hz engine-state pipeline).
  int? _lastForecastGateMin;

  /// Last time the overnight battery forecast ran. `_onEngineState` fires on
  /// every device-state update, and the forecast reads a few hundred rows, so
  /// it is throttled rather than run per tick. The user-visible fire-once
  /// guarantee comes from the dedupeKey, not from this.
  DateTime? _lastBatteryForecastAt;
  bool? _storedBatteryCharging;
  bool? _storedBatteryWristOn;
  bool initialized = false;

  /// True while the app is backgrounded (owned by [SyncController]; the
  /// constructors seed it and the rest of AppState reads it here). On iOS we
  /// KEEP the BLE connection alive in this state (see [pauseForBackground]) so
  /// the OS keeps resuming us per BLE notification and the live drain continues.
  bool get _background => _sync.background;
  set _background(bool v) => _sync.background = v;

  bool get isPaired => paired != null;

  /// Sensors paired ALONGSIDE the primary band — a chest strap, a ring.
  ///
  /// Raw `device` rows, minus the primary. Not `PairedDevice`: that type is the
  /// one band the offload engine drives, and it holds a serial, a trim cursor
  /// and a restore identity none of which a notify-class sensor has. These rows
  /// are the whole of what a sensor is (`id`, `adapter_id`, `remote_id`,
  /// `label`, `tier`), and `id` is the `device_id` its measurements carry.
  ///
  /// Read once at startup and after a pair or a forget — a `device` row only
  /// changes when the user changes it, so nothing polls this.
  List<Map<String, Object?>> _sensors = const [];
  List<Map<String, Object?>> get sensors => _sensors;

  /// Paired sensors behind a flag that is off (rule R6): listed, never
  /// ranked for a signal.
  Set<String> _flagOffSensorIds = const {};
  Set<String> get flagOffSensorIds => _flagOffSensorIds;

  StreamSubscription<String>? _deviceRowSub;

  /// Re-read the sensor rows. Call after pairing or forgetting one; also runs
  /// whenever a paired device's row changes (a sync, a battery report).
  Future<void> refreshSensors() async {
    _deviceRowSub ??=
        LocalDb.deviceRowChanged.stream.listen((_) => unawaited(refreshSensors()));
    final rows = await LocalDb.deviceRows();
    _sensors = [
      for (final r in rows)
        if (r['id'] != LocalDb.kPrimaryDeviceId) r,
    ];
    final ids = [for (final r in _sensors) r['id'] as String];
    final kept = (await flagOnOrPrimary(ids)).toSet();
    _flagOffSensorIds = {...ids}.difference(kept);
    // Same reason `_sensors` does not poll: a `signal_priority` row changes
    // only when the user changes it.
    _hrPriority =
        (await LocalDb.signalPriorities())[InputSignal.hr1Hz.name] ?? const [];
    notifyListeners();
  }

  // ── local profile (was server-side; now device-local) ───────────────────────
  // CLOUD EXCISED: the user's name/sex/age/height/weight + prefs (track_cycle,
  // step_goal, resting_hr…) used to live on the backend behind the JWT. They are
  // now a small LOCAL map persisted in shared_preferences. This is the on-device
  // profile the analytics re-layer will read for personalization. `null` until set.
  static const String _kProfile = 'local_profile_json';
  Map<String, dynamic>? user;

  // ── onboarding choice (new vs existing v2 user) ─────────────────────────────
  // 'new' | 'existing' | null (not chosen yet → the welcome screen shows). Once
  // set, the welcome screen never reappears (a returning paired user also skips
  // it). Persisted so a relaunch mid-onboarding doesn't re-prompt.
  static const String _kOnboard = 'onboarding_choice';
  String? _onboardChoice;
  String? get onboardChoice => _onboardChoice;

  /// Re-reads the stored profile into [user]. A restore writes
  /// `local_profile_json` beneath a live object whose `user` was nulled by the
  /// reset, so the derive that follows must not read the stale (empty) copy:
  /// it priced every day without age or sex.
  Future<void> _reloadProfile([SharedPreferences? p]) async {
    final SharedPreferences prefs;
    try {
      prefs = p ?? await SharedPreferences.getInstance();
      await prefs.reload();
    } on Object {
      return; // no preference store (a bare test host): keep what is loaded
    }
    final raw = prefs.getString(_kProfile);
    if (raw != null) {
      try {
        user = (jsonDecode(raw) as Map).cast<String, dynamic>();
      } catch (_) {
        /* ignore corrupt blob */
      }
    }
  }

  Future<void> _loadProfile() async {
    final prefs = await SharedPreferences.getInstance();
    await _reloadProfile(prefs);
    _onboardChoice = prefs.getString(_kOnboard);
    // The companion-URL override is loaded in _initCompanion (single source of
    // truth for every network call — announcements, OTA, telemetry, import).
    healthSyncEnabled = prefs.getBool(_kHealthSync) ?? false;
    phoneStepsEnabled = prefs.getBool(_kPhoneSteps) ?? false;
    // Steps only exist if a real pedometer measured them, so kick the phone
    // pull early. This is BEST-EFFORT and establishes no ordering: it is
    // unawaited, so a derive pass can read `live_coverage` while the sync is
    // still in flight and that day then derives without phone steps. It
    // self-heals on the next light pass.
    //
    // ROUTINE window only (2 days, ~48 platform round trips). Each hourly
    // bucket is one platform call, so the 7-day backfill window is up to 168 of
    // them; only today can still change, and only yesterday if the app did not
    // run then. The full window runs on the explicit gestures instead.
    if (phoneStepsEnabled) {
      unawaited(syncPhoneSteps());
      unawaited(_refreshPhoneStepsToday());
    }
    // Best-effort, no prompt: learn the current health-permission state so the
    // Profile toggle reflects reality on open.
    if (healthSyncEnabled) unawaited(checkHealth());
  }

  // ── companion URL (the ONE backend: announcements, OTA, telemetry, import) ──
  // Resolved by CompanionClient as: this override → build-time COMPANION_URL →
  // empty. Loaded into CompanionClient.overrideUrl in _initCompanion.

  /// The effective companion base URL (override or build-time), '' if unconfigured.
  String get companionUrl => CompanionClient.effectiveBase;

  /// True when a companion URL is configured (override or build-time).
  bool get companionConfigured =>
      CompanionClient.effectiveBase.trim().isNotEmpty;

  /// Set (or clear, with '') the runtime companion-URL override.
  Future<void> setCompanionUrl(String url) async {
    final v = url.trim();
    final prefs = await SharedPreferences.getInstance();
    if (v.isEmpty) {
      await prefs.remove(_kCompanionUrl);
      CompanionClient.overrideUrl = null;
    } else {
      await prefs.setString(_kCompanionUrl, v);
      CompanionClient.overrideUrl = v;
    }
    notifyListeners();
  }

  /// New-user path: record the choice and advance (welcome → pairing → profile).
  Future<void> chooseNewUser() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kOnboard, 'new');
    _onboardChoice = 'new';
    notifyListeners();
  }

  /// Undo the welcome choice while still unpaired, so the onboarding picker's
  /// back chevron returns to the welcome screen. The picker is the gate's root
  /// route at first run — there is nothing under it to pop — and once a choice
  /// is persisted the welcome screen (and its "bring my history first" import)
  /// would otherwise never come back short of Settings › sign out. No-op once
  /// a band is paired: the route has moved past pairing by then.
  Future<void> backToWelcome() async {
    if (_onboardChoice == null || isPaired) return;
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_kOnboard);
    _onboardChoice = null;
    notifyListeners();
  }

  /// Existing-user path: after a successful cloud import, persist the cloud
  /// profile + mark onboarding done so the gate advances to pairing → shell.
  /// [cloudProfile] is the mapped local-profile field set from CloudImporter.
  Future<void> completeCloudOnboard(Map<String, dynamic> cloudProfile) async {
    await updateProfile(cloudProfile); // persists + notifies
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kOnboard, 'existing');
    _onboardChoice = 'existing';
    notifyListeners();
  }

  /// Mark onboarding complete after a file import (welcome → import flow). No-op
  /// if a choice was already made (a returning user importing from Profile). The
  /// route then advances past `welcome` to pairing → profile → shell.
  Future<void> completeImportOnboard() async {
    if (_onboardChoice != null) return;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kOnboard, 'imported');
    _onboardChoice = 'imported';
    notifyListeners();
  }

  // ── data imports (NOOP raw CSV / Edge backup / WHOOP export) ────────────────
  // Reachable from onboarding (welcome.dart) AND from Settings › Your data
  // (ui2/profile/data.dart) — both go through `runImport`, so there is one
  // router. Each runs against the engine + local profile, then notifies so
  // every screen re-reads the freshly imported days. None of them overwrites a
  // day the band measured (LocalDb.isMeasuredDay).

  /// NOOP raw-sensor CSV → FULL 1 Hz re-derivation (memory-bounded streaming).
  Future<int> importNoopCsv(
    String path, {
    void Function(int days)? onProgress,
  }) async {
    final progressOwner = _deriveCoordinator.beginPublishedProgress();
    final backupsAtStart = _backupStarts;
    try {
      importProgress.value = const ImportPreparing(ImportPrepStep.opening);
      final res = await NoopImporter.importFile(
        path,
        _profile,
        _derive,
        onProgress: (days) {
          if (days <= 0) return;
          // The file is open and days are being derived: the line says so.
          // The importer streams, so how many days there will be is unknown;
          // only the count done is published, never a total (the line then
          // reads "Calculating…", not "day i of N").
          if (_backupStarts == backupsAtStart &&
              importProgress.value is ImportPreparing) {
            importProgress.value = const ImportCalculating();
          }
          _deriveCoordinator.publishImport(progressOwner, days);
        },
      );
      lastNoopImport = res;
      // The rows are durable — publish: freshness first (Home's getToday reads
      // it), then the revision bump that tells the screens to re-read. A bare
      // bump left Home's stamped "missing" row in place until a restart.
      await _deriveCoordinator.publishNow();
      notifyListeners();
      return res.days;
    } finally {
      try {
        _releaseCsvProgress(backupsAtStart);
      } finally {
        _deriveCoordinator.clearPublishedProgress(progressOwner);
      }
    }
  }

  /// The most recent NOOP import, so the import screen can report what the
  /// source cost us — days it presented out of order were folded in as context
  /// for the following day but never derived, and "imported N days" alone would
  /// hide that.
  NoopImportResult? lastNoopImport;

  /// The most recent vendor-CSV import, for the same reason [lastNoopImport]
  /// exists: the workouts it wrote and the days it refused to overwrite are
  /// not in the day count, and "0 days imported" alone reported an import that
  /// landed sixty sessions as a no-op.
  WhoopImportResult? lastWhoopImport;

  /// WHOOP export CSV(s) → derived-snapshot days (+ workouts). BETA.
  Future<int> importWhoopCsvs(
    List<String> paths, {
    void Function(int days)? onProgress,
  }) async {
    final backupsAtStart = _backupStarts;
    try {
      // ownership: see [_releaseCsvProgress]
      importProgress.value = const ImportPreparing(ImportPrepStep.opening);
      // A WHOOP export holds the vendor's own daily figures; storing them
      // recalculates nothing, so only the import line moves, with the number of
      // days the files held (measured once every file has been read).
      final res = await WhoopImporter.importFiles(
        paths,
        engine: _derive,
        profile: _profile,
        progress: _WhoopCopyProgress(this, backupsAtStart),
      );
      lastWhoopImport = res;
      await _deriveCoordinator.publishNow(); // see importNoopCsv
      notifyListeners();
      return res.days;
    } finally {
      _releaseCsvProgress(backupsAtStart);
    }
  }

  /// Another device's exported OpenStrap DB (.db) → merge into the local store.
  /// Returns total rows copied across tables.
  /// Set when an import landed its rows but the rollup rebuild after it threw.
  /// The days are in the database and the summaries built from them are not, so
  /// reporting only the row count would claim a success the user does not have.
  String? importRollupError;

  /// What the backup [importEdgeBackup] just finished says is left to do, read
  /// right after that import; null while it runs, after a failure, or when the
  /// summary could not be recorded (then nothing is claimed).
  ImportSummary? lastBackupSummary;

  /// What the user still has to enter again after an import. The store is the
  /// owner (lib/data/import_reentry_store.dart); this is its mirror for screens.
  final ImportReentryStore _reentry =
      ImportReentryStore.current = ImportReentryStore();
  ValueNotifier<List<String>> get importReentry => _reentry.pending;
  Future<void> dismissImportReentry() => _reentry.dismiss();
  /// Reloads the notes mirror. UI bookkeeping: a preferences failure is logged
  /// and swallowed, never allowed to fail an import (or boot) that already
  /// landed its rows.
  Future<void> loadImportReentry() async {
    try {
      await _reentry.load();
    } catch (e) {
      _log('import: re-entry notes reload failed: $e');
    }
  }

  /// Runs a multi-select import as one batch: its backups share one re-entry
  /// run identity, so a dismissal between two of them holds for the rest.
  Future<T> importBatch<T>(Future<T> Function() body) => _reentry.batch(body);

  /// Days of stored raw history (substrate archive buckets) the last backup
  /// import could NOT merge, because they are in a format this build does
  /// not read. Reported in the import report, never dropped silently.
  int lastImportArchiveSkipped = 0;

  /// Days of stored raw history the last backup import added or filled in.
  int lastImportArchiveRestored = 0;
  /// Replaces the rollup rebuild after a backup import. Tests only.
  @visibleForTesting
  ImportRollupProbe? debugFinalizeImport;

  /// How many backup imports have started. A CSV import compares it with its
  /// own start so it never undoes what a newer backup did.
  int _backupStarts = 0;

  /// The last backup import's failure. It stays until the next backup starts
  /// (or is dismissed); a CSV import that borrowed [importProgress] meanwhile
  /// hands it back when it ends.
  ImportFailed? _backupFailure;

  /// A CSV import ends: release its progress. The retained backup failure is
  /// shown again only if no backup started since the CSV began; a newer backup
  /// owns the notifier and has already retired or replaced that failure.
  void _releaseCsvProgress(int backupsAtStart) {
    if (_backupStarts != backupsAtStart) return;
    importProgress.value = _backupFailure;
  }

  /// Settings an import wrote take effect now, without a restart.
  Future<void> _adoptRestoredSettings(ImportSummary counts) async {
    lastImportNeedsReentry = counts.needsReentry;
    lastImportPrefsRestored = counts.keysWritten.length;
    lastImportPrefsRefused = counts.refusedPrefs.length;
    if (counts.keysWritten.isEmpty) return;
    await Prefs.reload();
    // Keep the active import on its report until Continue is chosen.
    await _reloadProfile();
    final prefs = await SharedPreferences.getInstance();
    CompanionClient.overrideUrl = prefs.getString(_kCompanionUrl);
    await gestureSettings.bootstrap();
    await notificationRelay.reloadFromPrefs();
    _deviceAlerts.refreshThreshold();
    await armWaterReminder();
    // Restored reminder choices take effect now; the coach and locale
    // listeners only fire when those change.
    unawaited(_ensureRemindersScheduled());
    try {
      await coachConfig?.load(trusted: true)
          .timeout(const Duration(seconds: 6));
    } catch (e) {
      _log('[import] coach settings reload failed: $e');
    }
  }

  Future<int> importEdgeBackup(String path) async {
    // Starting a new import dismisses the previous result and establishes the
    // progress owner before any asynchronous work begins.
    _backupStarts++;
    _backupFailure = null;
    lastBackupSummary = null;
    lastImportNeedsReentry = const [];
    lastImportPrefsRestored = 0;
    lastImportPrefsRefused = 0;
    importProgress.value = null;
    importRollupError = null;
    lastImportArchiveSkipped = 0;
    lastImportArchiveRestored = 0;
    // The restore copies the data, then queues one recalculation; the screen
    // shows which stage it is in. Failure stays visible until the next import
    // starts; success clears its transient Done state in finally.
    try {
      // Gzipped auto-backups (`.db.gz`) are inflated INSIDE importFromDbFile —
      // do not add it back here. Its inflate checks the gzip trailer, so a
      // truncated backup fails loudly; `gzip.decoder` returns partial output
      // without raising and would restore short while reporting success.
      // This flow requests the post-import pass, so focus spans it.
      ImportFocus.expectPass();
      final ImportSummary counts;
      try {
        counts = await LocalDb.importFromDbFile(path,
            onProgress: (p) => importProgress.value = p);
        await _adoptRestoredSettings(counts);
        await LocalDb.refitAllLiveStepGains();
      } finally {
        invalidateLiveStepCalibration();
        // A partial merge can have banked alarm/calibration rows before failing.
        await _loadAlarmSchedule();
        if (isConnected) await _armNextAlarmOccurrence();
      }
      await _reloadProfile();
      // Session drafts were built against the data before this import: their
      // generation advances (stale plans say why and cannot Save) and any
      // queue the backup carried is ignored.
      MomentReviewService.shared.datasetImported();
      // Imported day bundles carry quiet levels the seed has not priced from;
      // a marker left from before the import would keep it from ever running.
      if ((counts['day_result'] ?? 0) > 0) {
        await LocalDb.deleteComputeFreshness(kQuietHrrSeedKey);
      }
      lastImportArchiveSkipped = counts['_substrate_archive_skipped'] ?? 0;
      lastImportArchiveRestored = counts['substrate_archive'] ?? 0;
      try {
        lastBackupSummary = await lastImportSummary();
      } catch (_) {
        lastBackupSummary = null;
      }
      if (lastImportArchiveSkipped > 0) {
        _log(
          'import: $lastImportArchiveSkipped raw-history archive buckets are in '
          'a format this build cannot read; not imported',
        );
      }
      // Visible even when nothing needs recalculating.
      importProgress.value = const ImportRebuilding(0, 0, null);
      // Imported rows include derived day_result/metric_series → refresh rollups.
      var passRequested = false;
      try {
        await refreshActivityReviews();
        await _finalizeImport();
        // The imported days are recalculated by a durable heavy job on the
        // scheduler, not a pass run here: the queue waits out a band sync
        // (whose commits must land before the ACK), retries a refused or
        // partial pass, and survives the app closing. The import ends when
        // the data is in; deriveProgress shows the recalculation.
        passRequested = await _deriveImportWhenDone();
      } catch (e) {
        importRollupError = '$e';
      }
      // No pass was queued, so none will end focus: end it here.
      if (!passRequested) ImportFocus.leave();
      // The merged rows are committed whether or not the rollup rebuild threw.
      await _deriveCoordinator.publishNow(); // see importNoopCsv
      notifyListeners();
      importProgress.value = const ImportDone();
      // DAYS, not rows. `_days` is a distinct day_id count taken from the source
      // file; the caller reports "N days imported" and a row total is not that.
      return counts['_days'] ?? 0;
    } catch (e) {
      final failure = ImportFailed('$e');
      _backupFailure = failure;
      importProgress.value = failure;
      rethrow;
    } finally {
      if (importProgress.value is! ImportFailed) {
        importProgress.value = null;
      }
    }
  }

  Future<void> _finalizeImport() {
    final probe = debugFinalizeImport;
    return probe != null
        ? probe.finalize(_profile)
        : _derive.finalizeImport(_profile);
  }

  /// The post-import derive, requested only once the journal says done.
  Future<bool> _deriveImportWhenDone() => ImportJournal.requestDeriveWhenDone(
      () => _deriveCoordinator.scheduler.requestHeavy(reason: 'import', storedData: true));

  /// D38: finish an import the process died in (app start, import screen).
  /// The derive is requested only once the journal says done.
  Future<void> resumeUnfinishedImport({bool force = false}) async {
    // A newer import that starts while this one is deciding owns the progress
    // and the retained failure; this call must not write either afterwards.
    final startsAtEntry = _backupStarts;
    bool superseded() => _backupStarts != startsAtEntry;
    ImportFocus.expectPass();
    final r = await ImportJournal.resumeIfUnfinished(
      force: force,
      onProgress: (p) => importProgress.value = p,
    );
    // A resume that could not run (its saved copy is gone) or failed again
    // reports an error with resumed == false or true; both are retained, like
    // a backup failure, until the next import.
    if (r.error != null) {
      ImportFocus.leave(); // no post-import pass follows a failed resume
      if (superseded()) return;
      final failure = ImportFailed(r.error!);
      _backupFailure = failure;
      importProgress.value = failure;
      return;
    }
    if (!r.resumed) {
      ImportFocus.leave(); // nothing ran, so no pass is owed
      // Automatic retries are used up (or the saved copy is gone): nothing ran,
      // but the journal still holds why. Show it at launch and keep it until
      // the next import, instead of leaving an unfinished import silent.
      try {
        final st = await ImportJournal.current();
        // Nothing ran here, so any progress now belongs to another import.
        if (superseded() || importProgress.value != null) return;
        if (st != null &&
            st.state == ImportJournalState.failed &&
            st.error != null) {
          final failure = ImportFailed(st.error!);
          _backupFailure = failure;
          importProgress.value = failure;
        }
      } catch (_) {}
      return;
    }
    var passRequested = false;
    try {
      unawaited(gestureSettings.bootstrap());
      await _loadAlarmSchedule();
      await _reloadProfile();
      // The resume has no row counts; re-arming is harmless (the seed skips
      // days that already hold a level).
      await LocalDb.deleteComputeFreshness(kQuietHrrSeedKey);
      importProgress.value = const ImportRebuilding(0, 0, null);
      await refreshActivityReviews();
      await _finalizeImport();
      passRequested = await _deriveImportWhenDone();
      await _deriveCoordinator.publishNow();
      // The resumed import's notes were saved by its record step; the mirror
      // only needs to follow the store. A resume never clears anything.
      try {
        await _reentry.load();
      } catch (_) {}
      notifyListeners();
      importProgress.value = const ImportDone();
    } catch (e) {
      importRollupError = '$e';
    } finally {
      // No pass was queued, so none will end focus: end it here.
      if (!passRequested) ImportFocus.leave();
      if (importProgress.value is! ImportFailed) importProgress.value = null;
    }
  }

  // ── platform health export (Apple Health / Health Connect) ──────────────────
  // The shared instance, not a private one: the coach and the log-workout
  // sheet reach the exporter through `HealthExporter.exportWorkoutId` with no
  // AppState in hand, and two exporters would mean two `Health()` handles and
  // two Health-Connect availability probes doing the same work.
  final HealthExporter _healthExport = HealthExporter.shared;
  final HealthExportSingleFlight _healthExportSingleFlight =
      HealthExportSingleFlight();
  HealthLinkState healthState = HealthLinkState.unknown;
  bool healthSyncEnabled = false;
  // Shared with `HealthExporter.exportWorkoutId`, which has to honour this
  // switch from callers that never see this class.
  static const String _kHealthSync = kHealthSyncPref;

  /// "Apple Health" (iOS) or "Health Connect" (Android).
  String get healthStoreName => HealthExporter.storeName;
  bool get healthIsApple => HealthExporter.isApple;

  /// Check current permission state WITHOUT prompting (startup-safe).
  Future<void> checkHealth() async {
    healthState = await _healthExport.check();
    notifyListeners();
  }

  /// Prompt for write access (user gesture). On grant + enabled, kick a sync.
  Future<void> requestHealth() async {
    healthState = await _healthExport.request();
    notifyListeners();
    if (healthState == HealthLinkState.ready && healthSyncEnabled) {
      unawaited(healthSyncNow());
    }
  }

  /// Android: open the Play Store to install/update Health Connect.
  Future<void> installHealthConnect() => _healthExport.install();

  /// Android: open the Health Connect app/settings so the user can enable our
  /// per-app access manually. Re-checks state when they come back.
  Future<void> openHealthConnect() async {
    await _healthExport.openSettings();
  }

  /// Toggle continuous export. Enabling requests permission + does a first sync.
  ///
  /// The permission request and first sync are skipped while demo mode is
  /// active: `exportAll()`/`sessionsInRange()` carry no source filter, so a
  /// sync here would write every `source: 'demo'` day and workout straight
  /// into the user's REAL Apple Health / Health Connect store — a mutation
  /// outside this app's own database that `DemoDataGenerator.purge()` could
  /// never undo. The preference still persists, so real data syncs normally
  /// the moment there is any (pairing purges demo mode before it can produce
  /// real days for a since-enabled toggle to pick up).
  Future<void> setHealthSync(bool on) async {
    healthSyncEnabled = on;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kHealthSync, on);
    notifyListeners();
    if (on && !Prefs.getBool(Prefs.demoModeEnabled, false)) {
      await requestHealth();
      if (healthState == HealthLinkState.ready) unawaited(healthSyncNow());
    }
  }

  /// Export all finalized-but-unexported days now. Returns days written.
  Future<int> healthSyncNow() async {
    if (Prefs.getBool(Prefs.demoModeEnabled, false)) return 0;
    // Both halves of this seam matter and neither subsumes the other: the
    // export runs through the single-flight guard (main), and the phone-steps
    // sync stays gated on the user's preference (this branch).
    final n = await _runHealthExport(forceRetry: true);
    // Gate on the user's own preference. `disablePhoneSteps` deliberately does
    // NOT revoke the platform permission (that is the user's to do in
    // Settings), so an unconditional sync here would write phone rows straight
    // back after the user turned the feature off — and the ladder ranks a
    // phone span above any band span that does not look like gait, so those
    // rows would go on taking steps off the band. The exact outcome
    // `disablePhoneSteps` exists to prevent.
    // An explicit health sync is a user gesture — take the full window.
    if (phoneStepsEnabled) {
      unawaited(syncPhoneSteps(days: PhonePedometer.fullSyncDays));
    }
    return n;
  }

  Future<int> _runHealthExport({bool forceRetry = false}) =>
      _healthExportSingleFlight.run(
        () => _healthExport.exportAll(forceRetry: forceRetry),
      );

  // ── phone pedometer — the fallback tier, and the only 24/7 one ────────────
  // Not "the only real source": the strap's 100 Hz counter is measured and
  // ranks above it, but only inside a gait workout, and the gen5 on-chip
  // counter only exists on a gen5. Both are windows; this is the one that
  // covers a whole day.
  final PhonePedometer _phonePedometer = PhonePedometer();
  bool phoneStepsEnabled = false;
  static const String _kPhoneSteps = 'phone_steps';

  /// Ask the OS for this phone's own step SENSOR (user gesture).
  ///
  /// `CMPedometer` on iOS, `Sensor.TYPE_STEP_COUNTER` on Android, read straight
  /// off the device — see [PhonePedometer] for why a pocket beats a wrist here.
  /// It is the FALLBACK tier of the step ladder: our 100 Hz strap counter only
  /// runs inside a gait workout and the gen5 on-chip counter only exists on a
  /// gen5, so with a WHOOP 4 and this off a user gets steps for the workout and
  /// nothing for the other twenty-odd hours.
  ///
  /// NOT the health store, and nobody may "restore" that. This used to read
  /// `HealthDataType.STEPS`, which is a multi-writer aggregate any app can
  /// write into (an `HKStatisticsQuery` sum on iOS, a `StepsRecord` aggregate
  /// on Android) — so "real pedometer measurements only" was not enforceable
  /// while we read it. The sensor is the one writer we actually want. Nothing
  /// is uploaded and nothing is written back.
  Future<bool> requestPhoneSteps() async {
    final ok = await _phonePedometer.requestPermission();
    // PERSIST BEFORE mutating in-memory state. Setting the field first and
    // then awaiting the write leaves the two disagreeing if the write throws:
    // the toggle reads ON for this run and OFF on the next launch, and the
    // syncs below would bank phone rows the restored state says the user never
    // enabled — rows that then keep overriding the band, since `disablePhone
    // Steps` is the only thing that clears them and the user never sees the
    // toggle on to turn it off.
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kPhoneSteps, ok);
    phoneStepsEnabled = ok;
    notifyListeners();
    // The user just asked for this, so pull the full backfill window rather
    // than the cheap routine one — and then RE-DERIVE, symmetric with
    // [disablePhoneSteps]. Banking rows into `live_coverage` changes nothing a
    // screen can see: they all read scalars persisted in `day_result`/
    // `metric_series`, and the only automatic derive is drain-triggered. Grant
    // the permission with the band not connected and, without this, the step
    // tile keeps showing a dash indefinitely — indistinguishable from the
    // feature not working.
    if (ok) {
      unawaited(() async {
        await syncPhoneSteps(days: PhonePedometer.fullSyncDays);
        // Waits out any derive already running (see _reanalyzeForOverride).
        await _reanalyzeForOverride();
      }());
    }
    return ok;
  }

  /// The one switch behind every door to this preference (Settings and My
  /// devices): on turns it off, off asks the OS and turns it on.
  Future<void> togglePhoneSteps() =>
      phoneStepsEnabled ? disablePhoneSteps() : requestPhoneSteps();

  /// Turn phone steps off and DROP the counts we pulled.
  ///
  /// Leaving the rows behind would keep serving phone-sourced steps from a
  /// source the user just switched off, and the ladder in `resolveDaySteps`
  /// ranks a phone span ABOVE any band span that does not look like gait — so
  /// a stale phone row would go on taking steps off the band indefinitely.
  /// Revoking the OS motion permission is the user's to do in Settings; all we
  /// can do is stop reading and forget what we read.
  ///
  /// Clearing `live_coverage` only changes what FUTURE derives compute — the
  /// screens read scalars persisted in `day_result`/`metric_series`. So this
  /// also re-derives, exactly as `setSleepOverride` does for the equivalent
  /// case; without it the user turns the toggle off and keeps seeing
  /// phone-sourced counts.
  ///
  /// The re-derive is bounded: its scope is days that still hold raw
  /// (`rawRetentionDays`), not the whole history. Older days keep their
  /// phone-sourced value permanently — there is no substrate left to recompute
  /// them from, which is the same limit every other version bump has.
  Future<void> disablePhoneSteps() async {
    // Persist first, for the reason in [requestPhoneSteps].
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kPhoneSteps, false);
    phoneStepsEnabled = false;
    phoneStepsLastSyncedDays = null;
    phoneStepsLastTotal = null;
    phoneStepsToday = 0;
    _phoneStepsDay = null;
    // A read still in flight belongs to the old setting. Drop the shared slot
    // and bump the token so turning the feature back on starts a fresh read
    // instead of joining the stopped one, and the old read cannot clear the
    // new slot or touch state when it ends.
    _phoneStepsToken++;
    _phoneStepsSync = null;
    _phoneStepsSyncDays = 0;
    // Stop the sensor BEFORE dropping the rows: on Android the counter keeps
    // accumulating into its own on-device store, so clearing `live_coverage`
    // alone would leave this app counting a user who just asked it to stop.
    await _phonePedometer.stop();
    try {
      await LocalDb.clearPhoneCoverage();
    } catch (e) {
      debugPrint('[phone_steps] clear: $e');
    }
    notifyListeners();
    unawaited(_reanalyzeForOverride());
  }

  /// Days successfully read on the last phone-step sync, and the total banked.
  ///
  /// Surfaced in Profile because the failure mode is otherwise INVISIBLE: on
  /// iOS `requestAuthorization` returns true even when the user denies READ
  /// (HealthKit hides read denial by design), so the toggle sits on, every read
  /// comes back empty, and no step count ever appears with nothing to act on.
  int? phoneStepsLastSyncedDays;
  int? phoneStepsLastTotal;

  /// Steps the PHONE has banked for today, mirroring `liveStepsForDay`'s own
  /// source rule (phone wins only when it actually has data).
  ///
  /// No screen reads this today. It fed `todayStepsFromPhone`, the phone-vs-band
  /// precedence gate — deleted with [liveSteps], because no screen ever added a
  /// live band count on top of the day total, so there was never a double-count
  /// for it to arbitrate. The precedence rule that DOES matter is
  /// `LocalDb.liveStepsForDay`'s, which the derivation reads.
  int phoneStepsToday = 0;

  /// Which local day [phoneStepsToday] was read for. The cache is worthless
  /// past midnight, and a process here routinely lives for days (Android
  /// foreground service, iOS suspend/resume), so a day-less cache would hold
  /// yesterday's answer through the whole of today.
  String? _phoneStepsDay;

  Future<void> _refreshPhoneStepsToday() async {
    if (!phoneStepsEnabled) return;
    try {
      final day = todayLabel();
      final n = await LocalDb.phoneStepsForDay(day);
      if (_disposed || !phoneStepsEnabled || ResetGate.active) return;
      if (n != phoneStepsToday || day != _phoneStepsDay) {
        phoneStepsToday = n;
        _phoneStepsDay = day;
        notifyListeners();
      }
    } catch (_) {
      /* best-effort — the gate just falls back to showing band live steps */
    }
  }

  /// Pull the last [days] days of phone step counts into `live_coverage`.
  ///
  /// Share overlapping reads so a slower, older sensor walk cannot overwrite a
  /// newer one. A larger explicit backfill waits for the routine read, then
  /// runs its full window. A read that outlives [phoneStepsReadTimeout] is
  /// retired (it can no longer bank rows or touch state) and frees the slot.
  /// Queue derivation after the rows land: screens read
  /// day_result/metric_series, not phoneStepsToday. Best-effort; never throws.
  Future<int> syncPhoneSteps({
    int days = PhonePedometer.routineSyncDays,
  }) async {
    if (!phoneStepsEnabled || _disposed || ResetGate.active) return 0;
    final running = _phoneStepsSync;
    if (running != null) {
      if (days <= _phoneStepsSyncDays) return running;
      await running;
      return syncPhoneSteps(days: days);
    }
    final token = ++_phoneStepsToken;
    _phoneStepsSyncDays = days;
    final progress = _PhoneReadProgress();
    final future = _readPhoneSteps(days, token, progress).timeout(
      phoneStepsReadTimeout,
      onTimeout: () {
        // Only a read that still owns the slot may be retired. A timer from an
        // older read that outlived a disable and re-enable must not retire the
        // newer read that replaced it.
        if (token != _phoneStepsToken) return 0;
        debugPrintSynchronously('[phone_steps] read still running after '
            '${phoneStepsReadTimeout.inSeconds}s; abandoning it');
        // Retire the stuck read BEFORE the slot frees: a late completion must
        // not write older rows over a newer read's.
        _phoneStepsToken++;
        progress.retired = true;
        _phonePedometer.abandonInFlight();
        // Days it already stored are real: queue derivation for them, since
        // the retired read never reaches its own derive request.
        _queuePhoneDerive(progress);
        return 0;
      },
    );
    _phoneStepsSync = future;
    try {
      return await future;
    } finally {
      // Only the read that owns the slot may clear it.
      if (identical(_phoneStepsSync, future)) {
        _phoneStepsSync = null;
        _phoneStepsSyncDays = 0;
      }
    }
  }

  /// Session-triggered Health export for one just-finished workout (issue
  /// #130), for callers outside the workout lifecycle that write a `sessions`
  /// row directly. Best-effort, never throws. See
  /// [WorkoutController.exportWorkoutToHealth].
  Future<bool> exportWorkoutToHealth(String? sessionId) =>
      _workout.exportWorkoutToHealth(sessionId);

  // ── companion: anonymous telemetry + health-data contribution ────────────────
  // All anchored to a stable anonymous install id (no account). Two SEPARATE
  // consent scopes, BOTH DEFAULTING OFF, both switchable in Settings › Privacy
  // (ui2/profile/settings.dart). There is no consent screen in onboarding: the
  // one the old `lib/ui` had was deleted with that package, and for a while
  // afterwards `setHealthShareConsent` had no caller anywhere — an install
  // carrying `consent_health_data = true` from before the rebuild kept
  // uploading its whole database with no way to stop it. Nothing here may be
  // enabled except by an explicit tap; `consentChosen` records only that the
  // user has answered at least once.
  static const String _kDeviceId = 'install_device_id';
  static const String _kTelemetryConsent = 'consent_telemetry';
  static const String _kHealthShareConsent = 'consent_health_data';
  static const String _kConsentChosen = 'consent_chosen';
  static const String _kCompanionUrl = 'companion_url';

  /// Stable anonymous install id — the device_id every companion call is keyed on.
  String deviceId = '';
  bool telemetryConsent = false;
  bool healthShareConsent = false;

  /// Whether the user has been through the enrollment consent screen. Until then
  /// the toggles default ON there; an install that never saw the screen keeps the
  /// safe OFF default (we do NOT silently enable for someone who never chose).
  bool consentChosen = false;

  bool consentLoaded = false;

  /// Reads the stored consent answers and marks them loaded. The prompt waits
  /// for [consentLoaded], so a slow read never flashes it at someone who
  /// already answered.
  Future<void> loadConsent() async {
    final prefs = await SharedPreferences.getInstance();
    telemetryConsent = prefs.getBool(_kTelemetryConsent) ?? false;
    healthShareConsent = prefs.getBool(_kHealthShareConsent) ?? false;
    consentChosen = prefs.getBool(_kConsentChosen) ?? false;
    consentLoaded = true;
    notifyListeners();
  }

  bool get consentPromptDue => consentLoaded && !consentChosen;
  int termsVersion = 1; // current Terms version (refreshed from /app/status)

  /// One-time wiring of the companion layer: install id, consent flags, the band
  /// snapshot hook, and the persisted-outbox replay. Runs OFF the startup critical
  /// path (fire-and-forget, after `initialized`) and is fully guarded — it must
  /// NEVER block or break app boot.
  Future<void> _initCompanion() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      deviceId = prefs.getString(_kDeviceId) ?? '';
      if (deviceId.isEmpty) {
        deviceId = const Uuid().v4();
        await prefs.setString(_kDeviceId, deviceId);
      }
      await loadConsent();
      CompanionClient.overrideUrl = prefs.getString(_kCompanionUrl);

      final t = TelemetryService.instance;
      t.deviceId = deviceId;
      // The ONE point where Firebase collection may be switched on, and only
      // with the user's AFFIRMATIVELY LOADED consent (the prefs read above).
      // Until this runs, TelemetryService.enforceCollectionOffUntilConsent()
      // (called from main after Firebase.initializeApp) keeps every SDK off.
      t.applyConsent(telemetryConsent);
      t.consentVersion = termsVersion;
      t.bandSnapshot = _bandSnapshot;
      HealthUploader.instance.deviceId = deviceId;
      HealthUploader.instance.consentVersion = termsVersion;
      notifyListeners(); // reflect loaded consent flags in the UI

      await t.load();
      if (telemetryConsent) unawaited(t.flush()); // ship last session's records

      // Learn the live Terms version — best-effort, and ONLY for an install
      // that is actually sending something. The version exists to stamp the
      // consent records we post; someone who has consented to nothing has
      // nothing to stamp, so fetching it was a launch-time call to the
      // operator's server on behalf of a user who had opted out of all of it.
      if (telemetryConsent || healthShareConsent) {
        final status = await CompanionClient.getStatus();
        final v = status?['terms']?['version'];
        if (v is int && v > 0) {
          termsVersion = v;
          t.consentVersion = v;
          HealthUploader.instance.consentVersion = v;
        }
      }
    } catch (e) {
      _log('[companion] init failed (non-fatal): $e');
    }
  }

  /// The live band fields folded into each telemetry batch's device snapshot.
  ///
  /// NOT the band's serial. It used to be, and a hardware serial is a stable
  /// cross-install device identifier — outside what the privacy policy
  /// enumerates as the payload ("crash reports, basic device info, coarse
  /// performance timing"), and not something a crash report has ever needed.
  /// Nothing here distinguishes one band from another.
  Map<String, dynamic> _bandSnapshot() {
    final s = engine.state;
    return {
      if (s.batteryPct != null) 'band_battery_pct': s.batteryPct!.round(),
      'ble_state': s.connection,
    };
  }

  /// Toggle anonymous diagnostics (telemetry). Persists, records the consent on the
  /// server, and flips the transmission gate.
  Future<void> setTelemetryConsent(bool on) async {
    telemetryConsent = on;
    consentChosen = true;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kTelemetryConsent, on);
    await prefs.setBool(_kConsentChosen, true);
    TelemetryService.instance.applyConsent(on);
    notifyListeners();
    unawaited(
      CompanionClient.postConsent(
        deviceId: deviceId,
        scope: 'telemetry',
        granted: on,
        termsVersion: termsVersion,
      ),
    );
    if (on) unawaited(TelemetryService.instance.flush());
  }

  /// Toggle full-.db health-data contribution. Persists + records server consent.
  Future<void> setHealthShareConsent(bool on) async {
    healthShareConsent = on;
    consentChosen = true;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kHealthShareConsent, on);
    await prefs.setBool(_kConsentChosen, true);
    notifyListeners();
    unawaited(
      CompanionClient.postConsent(
        deviceId: deviceId,
        scope: 'health_data',
        granted: on,
        termsVersion: termsVersion,
      ),
    );
  }

  /// Adopts the newest weighing a paired scale banked as the profile's weight
  /// when it is newer than the last one adopted ([profileWithWeighing]) and
  /// near the current weight (another person's is not ours), then re-derives
  /// the open days from the weighing's day on: calories, BMR and the strain
  /// anchors read the weight at derive time.
  ///
  /// First, a weighing adopted from a scale whose flag is now off is undone
  /// (rule R6, [profileWithoutStaleWeighing]): the weight goes back to the
  /// one it replaced.
  ///
  /// Nothing is written once a reset has started since this began: the hook
  /// runs after a scale session the reset itself ended, and a profile written
  /// back after the preferences are cleared is the deleted install's weight.
  Future<void> adoptWeighing() async {
    final resetGen = ResetGate.generation;
    bool reset() => ResetGate.changedSince(resetGen);
    if (reset()) return;
    final staleAtMs = (user?[kWeighedAtMs] as num?)?.toInt();
    final reverted = await profileWithoutStaleWeighing(user);
    if (reset()) return;
    if (reverted != null) {
      await updateProfile(reverted, resetGeneration: resetGen);
    }
    final w = await newestWeighing(near: user?['weight_kg'] as num?);
    final next = w == null ? null : profileWithWeighing(user, w);
    if (reset()) return;
    if (next != null) await updateProfile(next, resetGeneration: resetGen);
    final fromMs = [
      if (reverted != null && staleAtMs != null) staleAtMs,
      if (next != null) w!.atMs,
    ];
    if (fromMs.isEmpty) return;
    final from = dayLabelOf(
        DateTime.fromMillisecondsSinceEpoch(fromMs.reduce(math.min)));
    final open = await LocalDb.recentDayResultsMeta(14);
    if (reset()) return;
    await rederiveDays({
      for (final r in open)
        if (r['finalized'] != 1 &&
            (r['day_id'] as String).compareTo(from) >= 0)
          r['day_id'] as String,
    });
  }

  /// Merge + persist local profile fields. Returns the updated map. Replaces the
  /// old cloud PATCH /profile (no network).
  Future<Map<String, dynamic>> updateProfile(
    Map<String, dynamic> fields, {int? resetGeneration}
  ) async {
    final generation = resetGeneration ?? ResetGate.generation;
    if (ResetGate.changedSince(generation)) throw StateError('profile write cancelled by reset');
    // After a reset `user` is null while a restore may have put the stored
    // profile back: merge into that, never over it.
    if (user == null) await _reloadProfile();
    final prefs = await SharedPreferences.getInstance();
    if (ResetGate.changedSince(generation)) {
      throw StateError('profile write cancelled by reset');
    }
    final goalBefore = user?['step_goal'];
    user = {...?user, ...fields};
    await prefs.setString(_kProfile, jsonEncode(user));
    // The profile is a catalogued input (design 06 1c): stamp the change.
    unawaited(bumpInputRev('profile', '').catchError((Object _) {}));
    // Days held open for a missing profile field re-derive on a heavy pass.
    unawaited(_reopenProfileOwedDays());
    notifyListeners();
    if (fields.containsKey('step_goal') && fields['step_goal'] != goalBefore) {
      bumpInsights();
    }
    return user!;
  }

  Future<void> _reopenProfileOwedDays() async {
    try {
      if ((await LocalDb.computeFreshnessKeys(
              DerivationEngine.kProfileRepassKeyPrefix))
          .isNotEmpty) {
        _deriveScheduler.requestHeavy(reason: 'profile', storedData: true);
      }
    } catch (_) {/* best effort: the next heavy pass picks the days up */}
  }

  // ── automatic backup ────────────────────────────────────────────────────────

  BackupCadence get backupCadence =>
      BackupCadence.fromName(Prefs.getString(Prefs.backupCadence, ''));

  BackupFolder? get backupFolder => backup.selectedBackupFolder;

  String? get lastBackupError {
    final error = Prefs.getString(Prefs.backupLastError, '');
    return error.isEmpty ? null : error;
  }

  Future<void> setBackupFolder(BackupFolder? folder) async {
    await backup.saveBackupFolder(folder);
    Prefs.setString(Prefs.backupLastError, '');
    notifyListeners();
  }

  DateTime? get lastBackupAt {
    final ms = Prefs.getInt(Prefs.backupLastRunMs, 0);
    return ms == 0 ? null : DateTime.fromMillisecondsSinceEpoch(ms);
  }

  /// Change the cadence. Switching it ON takes a backup immediately rather
  /// than waiting for the interval — otherwise nothing visible happens and the
  /// setting looks broken.
  Future<void> setBackupCadence(BackupCadence cadence) async {
    Prefs.setString(Prefs.backupCadence, cadence.name);
    notifyListeners();
    if (cadence != BackupCadence.off) await runBackupNow();
  }

  void _markBackupRun(DateTime when) {
    Prefs.setInt(Prefs.backupLastRunMs, when.millisecondsSinceEpoch);
    notifyListeners();
  }

  /// Take one now, whatever the schedule says. Returns what happened so the
  /// caller can say so — a backup that silently did not happen is the failure
  /// this feature exists to prevent.
  ///
  /// Skipped outright while demo mode is active: a backup is a snapshot of
  /// the WHOLE local database, so one taken now would carry every
  /// `source: 'demo'` row into a file `DemoDataGenerator.purge()` never
  /// touches — restoring it later, after a real pairing purged the live DB,
  /// would bring the synthetic history straight back.
  Future<BackupOutcome> runBackupNow() async {
    if (ResetGate.active) return const BackupOutcome(skipped: true);
    if (Prefs.getBool(Prefs.demoModeEnabled, false)) {
      return const BackupOutcome(skipped: true);
    }
    final outcome = await runBackup();
    _recordBackupOutcome(outcome);
    if (outcome.succeeded) _markBackupRun(DateTime.now());
    return outcome;
  }

  void _recordBackupOutcome(BackupOutcome outcome) {
    if (outcome.skipped) return;
    Prefs.setString(Prefs.backupLastError, outcome.error ?? '');
    notifyListeners();
  }

  /// Foreground hook. Silent unless it actually writes something.
  ///
  /// The timestamp is read and written INSIDE the backup lock, via these
  /// callbacks — reading it here and passing the value in would let a second
  /// resume decide against a stale timestamp while the first backup was still
  /// finishing, and start a duplicate export.
  Future<void> runBackupIfDue() async {
    if (backupCadence == BackupCadence.off) return;
    // Same reasoning as [runBackupNow] — see its doc comment.
    if (Prefs.getBool(Prefs.demoModeEnabled, false)) return;
    // Guarded: this is fired with `unawaited` from the resume hook, and
    // `markRun` notifies listeners — which throws if the state was disposed
    // during a long export, surfacing as an unhandled async error.
    try {
      await _runBackupIfDue();
    } catch (e) {
      _log('Backup failed: $e');
    }
  }

  Future<void> _runBackupIfDue() async {
    final outcome = await backup.runBackupIfDue(
      // Re-read inside the lock, not captured here: a call that waits behind a
      // running export would otherwise act on the setting as it was when it
      // queued, and someone who switched backup off in the meantime would
      // still get a copy of their health data written after disabling it.
      cadence: () => ResetGate.active ? BackupCadence.off : backupCadence,
      lastRun: () => lastBackupAt,
      markRun: (when) async => _markBackupRun(when),
    );
    _recordBackupOutcome(outcome);
    if (outcome.error != null) _log('Backup failed: ${outcome.error}');
  }

  /// Clear the local profile + unpair the band (the former "sign out", now purely
  /// local — there is no session to end).
  ///
  /// This is the PROFILE half only. "Reset all data" is [resetAllData], which
  /// calls this last; do not use this one for a destructive user action.
  Future<void> signOut() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_kProfile);
    await prefs.remove(_kOnboard);
    _onboardChoice = null;
    user = null;
    await unpair();
  }

  /// "Delete everything", and mean it.
  ///
  /// The old reset walked `availableDays()` — the non-skipped DERIVED days —
  /// and deleted those, which left about twenty tables standing: blood panels,
  /// every meal, every medication dose, every breathing session, every logged
  /// set, the rolling baselines, the raw of any day that never derived. It
  /// then removed exactly two preferences, so the install id, the consent
  /// flags, the keychain API key, the home-screen widget's copy of yesterday's
  /// readiness and every scheduled notification all survived a dialog that
  /// said they would not.
  ///
  /// Order matters and is deliberate:
  ///   0. Read the paired sensors' ids, the one step that can fail without
  ///      anything lost: it aborts the reset before the first deletion.
  ///   1. Stop the network paths FIRST. Everything below takes time, and a
  ///      derive or backup finishing mid-reset must not upload or write a
  ///      snapshot of data the user just asked to destroy.
  ///   2. The database, then the preferences, then the keychain — the reads
  ///      that could re-create state are all downstream of the writes.
  ///   3. [signOut] last, because it flips the route and the UI unwinds.
  ///
  /// Every session that persists captures [ResetGate.generation] when it
  /// starts and refuses to write once it has moved, so nothing begun before
  /// this reset writes after it. What this method can end, it ends before the
  /// gate lowers: the secondary links, any derive pass, and the primary link.
  /// Returns a cleanup error if backup copies or folder access remain;
  /// [resetLeftPairingKeys] says whether a sensor pairing key may.
  Future<String?> resetAllData() async {
    // Before anything changes, and before the gate is raised: raising it moves
    // ResetGate.generation for good, and every session that captured the old
    // one has its commits refused from then on. A reset that aborts here must
    // leave that untouched, so both steps that can abort run first.
    //
    // The paired sensors' ids. The wipe deletes the `device` rows, and those
    // ids are the only way to find each sensor's pairing key afterwards. A
    // lookup that fails aborts the reset here, while nothing is gone yet,
    // rather than wiping the rows and leaving keys behind that nothing can
    // find again.
    final secondaryIds = await _secondaryDeviceIdsForReset();
    // And any derive pass: one running now read the store before the wipe and
    // would write its results after it, and its writes are not refused by the
    // gate. Held until the gate lowers. A pass that will not finish in time
    // stops the reset here, with nothing deleted, rather than wiping
    // underneath it.
    if (!await DerivationEngine.acquireForReset()) {
      _log('[reset] a derive pass did not finish in time');
      throw StateError('a calculation is still running; nothing was '
          'deleted. Try again in a minute.');
    }
    // 0 · nothing further ENTERS the database either. The band is still
    //     connected and still draining — see [_resetting].
    ResetGate.enter();
    var primaryEnded = false;
    try {
      await HomeSnapshotStore.invalidate();
      // Wait for a running backup and remove copies while the selected folder
      // grant is still known. Queued scheduled writes see Off inside the lock.
      Prefs.setString(Prefs.backupCadence, BackupCadence.off.name);
      // 1 · nothing further leaves this phone, starting now.
      telemetryConsent = false;
      healthShareConsent = false;
      consentChosen = false;
      sleepHmmStagesEnabled = false;
      TelemetryService.instance.applyConsent(false);
      HealthUploader.instance.deviceId = null; // maybeUpload bails without one
      deviceId = '';

      String? backupCleanupError;
      try {
        await backup.deleteAutomaticBackups();
      } catch (e) {
        // An unavailable backup folder must not prevent deleting app data.
        backupCleanupError = e.toString();
        _log('[reset] backup cleanup failed: $e');
      }
      // Cleanup waits for in-flight folder saves, including on failure.
      final folderToRelease = backupFolder;

      // The secondary sensors next. signOut's unpair reaches only the primary
      // band, so an armed chest strap or an Oura offload kept writing across
      // the wipe. ResetGate already refuses their commits; this ends the
      // sessions so nothing is left running against the emptied store.
      await _stopSecondaryLinksForReset();

      // 2 · every row in every table (see LocalDb.wipeAll for why it is not a
      // hand-written table list, and for the sync_cursor decision). The reset
      // holds the derive latch from before the gate went up, so no pass that
      // read the substrate before the wipe can write its days back after it.
      MomentReviewService.shared.clearAllDrafts();
      await LocalDb.wipeAll();
      // The rows are gone; the cached fit is not. Without this a walk banked
      // after a data reset would still be corrected by the pre-reset gain.
      invalidateLiveStepCalibration();
      // The copies already handed to share sheets (exports, CSVs, issue
      // reports) are the same records in plaintext, sitting in the cache.
      await purgeSharedHealthCopies();

      // Surfaces outside the database that were still showing it. Neither
      // may stop the reset short of [signOut]: the primary band is still
      // connected and still draining, and only the end of this method
      // disconnects it.
      try {
        await NotificationService.instance.cancelAll();
      } catch (e) {
        _log('[reset] notification clear failed: $e');
      }
      try {
        await WidgetService.clear();
      } catch (e) {
        _log('[reset] widget clear failed: $e');
      }
      try {
        await coachConfig?.save(
          apiKey: '', // deletes the keychain entry
          useChatGpt: false,
          model: '',
        );
      } catch (e) {
        _log('[reset] keychain clear failed: $e');
      }
      try {
        resetLeftChatGpt = !(await coachConfig?.chatgpt.forgetAll() ?? true);
      } catch (e) {
        resetLeftChatGpt = true;
        _log('[reset] ChatGPT sign-in clear failed: $e');
      }
      // Coach chats are files, not rows, so wipeAll does not reach them.
      try {
        final left = await CoachEngine.deleteAllSavedSessions();
        if (left > 0) _log('[reset] $left coach chat files not deleted');
      } catch (e) {
        _log('[reset] coach chat delete failed: $e');
      }
      // The ring's and Mi Band's 16-byte pairing keys. iOS keeps keychain
      // items across an uninstall, and a ring still holding the old key needs
      // a factory reset before it pairs again. A delete of a key that was
      // never written is a no-op, so every non-primary id is tried for both,
      // along with any key a crash mid-pair left with no row at all.
      final keysDropped = [
        await OuraLink.dropStoredKeys(secondaryIds),
        await MiBand234Link.dropStoredKeys(secondaryIds),
      ];
      resetLeftPairingKeys = keysDropped.contains(false);

      // 3 · the whole preference namespace, not a remembered subset — same
      // reason as wipeAll. A fresh install is the state being restored, and a
      // fresh install has no preferences. The install id regenerates on the next
      // launch, which is the point: the old anonymous id must not follow the
      // user through a "delete everything".
      try {
        final prefs = await SharedPreferences.getInstance();
        final cleared = await prefs.clear();
        if (!cleared) {
          throw const FileSystemException('Preferences were not cleared');
        }
        if (Platform.isAndroid && folderToRelease != null) {
          try {
            await AndroidBackupStorage.release(folderToRelease);
          } catch (e) {
            backupCleanupError ??= e.toString();
            _log('[reset] backup folder access release failed: $e');
          }
        }
      } catch (e) {
        _log('[reset] prefs clear failed: $e');
        // The saved folder and its grant both survive; say so.
        if (Platform.isAndroid && folderToRelease != null) {
          backupCleanupError ??= e.toString();
        }
      }
      _savedAlarm = null;
      _armGeneration++;

      // 4 · the in-memory mirrors of what we just deleted. These are plain
      // fields, restored only by the profile load at launch, so leaving them
      // alone kept both features RUNNING against the wiped database for the rest
      // of the session — a re-pair without a relaunch would find phone steps
      // still on and health export still syncing, which is not "a fresh install".
      healthSyncEnabled = false;
      healthState = HealthLinkState.unknown;
      phoneStepsEnabled = false;
      phoneStepsToday = 0;
      _phoneStepsDay = null;
      // The data edge, for the same reason. It only ever moves FORWARD, so a
      // wipe that left it set meant a re-pair without a relaunch showed the
      // deleted install's "Synced through …" — and no amount of syncing the new
      // band could pull the label back to the truth.
      _lastRecTs = null;
      lastSynced = null;

      // signOut() unpairs, so by the time it returns nothing is delivering.
      await signOut();
      primaryEnded = true;
      return backupCleanupError;
    } finally {
      // THE PRIMARY LINK ENDS BEFORE THE GATE LOWERS, on every exit. Its
      // commits go through the shared [_bandHost], and the one built below
      // accepts them: a drain that was running when the reset started and
      // was still connected after it would bank the band's records into the
      // emptied store. signOut ends it on the normal path; any earlier exit
      // ends it here. The link's last foreign-transfer banks run at teardown,
      // so they are awaited too, while the gate still refuses them. A reset
      // that aborts before changing anything does so above the gate and never
      // reaches here, so the drain carries on into an intact store.
      try {
        if (!primaryEnded) await engine.disconnect();
        await engine.settleShutdownBanks();
      } catch (e) {
        _log('[reset] primary link did not close cleanly: $e');
      }
      // The old host read the generation before this reset, so it would
      // refuse every commit from now on. Built here, after the link that was
      // open during the reset has gone, the new one reads the generation this
      // reset moved to: it still refuses while the gate is up (here, or a
      // second reset on top of this one), and accepts once it lowers.
      _bandHost = _newPrimaryBandHost();
      DerivationEngine.releaseForReset();
      // Never leave ingest refused if the reset threw part-way: a half-reset
      // install that silently drops every record is worse than the race.
      ResetGate.leave();
    }
  }

  /// The single onboarding/route the UI gate is in. `_Gate` selects on THIS so it
  /// rebuilds only on a real route transition — NOT on every ~1 Hz notifyListeners
  /// (live HR, log lines), which used to repaint the whole home stack each second
  /// and starve the background BLE connection.
  AppRoute get route {
    if (initError != null) return AppRoute.failed;
    if (!initialized) return AppRoute.loading;
    // First run, fresh install: offer "existing v2 user vs new user" before we
    // ask anyone to pair. A returning (already-paired) user skips it even if the
    // choice flag predates this build.
    if (_onboardChoice == null && !isPaired) return AppRoute.welcome;
    if (!isPaired) return AppRoute.pairing;
    if (!profileComplete) return AppRoute.profile;
    return AppRoute.shell;
  }

  /// True once the profile has the fields the analytics personalization needs.
  bool get profileComplete => _profile.isComplete;

  // ── release checks ─────────────────────────────────────────────────────────
  // Notify and open a GitHub release PAGE; never download or install an APK.
  // State is install-local (UpdateStore), outside the health database/exports.
  final ReleaseChecks releaseChecks = ReleaseChecks();
  UpdateSnapshot get releaseChecksSnapshot => releaseChecks.snapshot;
  Future<UpdateCoordinator?> ensureUpdates() => releaseChecks.ensure();
  bool get updateChecksAvailable => true;
  Future<void> refreshReleaseChecks() => releaseChecks.refresh();

  Future<void> _loadVersionLabel() async {
    try {
      final info = await PackageInfo.fromPlatform();
      _appVersionLabel = '${info.version}+${info.buildNumber}';
    } catch (_) {/* the About row stays blank */}
  }

  /// Whether Cycle is shown at all.
  ///
  /// Until it is set, ON for a female profile and off otherwise. It used to be
  /// off for everyone and opt-in only in Settings, which is where nobody found
  /// it. Onboarding now asks, and an explicit choice either way always wins.
  ///
  /// Turning it off hides the tab and stops its query running. It deletes
  /// NOTHING — cycle entries already logged stay on disk and come back intact
  /// if it is switched on again.
  static const String _kCycleTracking = 'cycle_tracking_enabled';
  bool get cycleTrackingEnabled => Prefs.getBool(
      _kCycleTracking, '${user?['sex'] ?? ''}'.toLowerCase() == 'f');

  Future<void> setCycleTrackingEnabled(bool on) async {
    Prefs.setBool(_kCycleTracking, on);
    notifyListeners();
  }

  // The HR zone alert is an alert rule ('zone'): its destinations and buzz
  // pattern are in the alert prefs. Only the zone it watches lives here.

  /// The zone (1..5) the crossing alert watches. Clamped on read so a stray
  /// value can never hand [ZoneCrossingAlert] a target outside the table.
  int get zoneAlertTargetZone =>
      Prefs.getInt(Prefs.zoneAlertTargetZone, 3).clamp(1, 5).toInt();

  Future<void> setZoneAlertTargetZone(int zone) async {
    Prefs.setInt(Prefs.zoneAlertTargetZone, zone.clamp(1, 5).toInt());
    notifyListeners();
  }

  /// A tapped notification asks the shell to switch to this tab index. The shell
  /// listens; it resets to -1 after consuming. Kept off the ChangeNotifier path so
  /// a deep-link doesn't repaint the whole tree.
  final ValueNotifier<int> navRequest = ValueNotifier<int>(-1);

  /// A tapped notification may also ask for a SUB-SCREEN on top of the tab
  /// (AI briefing breakdown, journal compose). The shell listens, pushes the
  /// screen and resets to null. Same off-ChangeNotifier design as [navRequest].
  final ValueNotifier<String?> screenRequest = ValueNotifier<String?>(null);

  /// Bumped whenever stored insights change so listeners can re-query without a
  /// full ChangeNotifier repaint. The notifier lives in the DeriveCoordinator;
  /// this is the same object for the whole app lifetime.
  ValueNotifier<int> get insightsRevision => _deriveCoordinator.insightsRevision;

  /// The days a running derive pass has not finished (and whether its
  /// cross-day step is running), for the "As of" labels. A notifier of its own,
  /// NOT notifyListeners: AppState ticks at ~1 Hz with live HR and the label
  /// must not ride that.
  ValueListenable<RecalcState> get recalc => _deriveCoordinator.recalc;

  /// First usable render: revision bump -> the Home commit that consumed it.
  /// Null until a bump has been measured.
  int? get lastHomeRenderMs => _deriveCoordinator.lastHomeRenderMs;
  set lastHomeRenderMs(int? v) => _deriveCoordinator.lastHomeRenderMs = v;

  void recordHomeRender(int ms) => _deriveCoordinator.recordHomeRender(ms);

  /// The last pass that computed a day, as [DerivePerf.summary] — null until
  /// one has. Read-only, for Settings > Developer.
  Map<String, Object?>? get lastPassPerf => _deriveCoordinator.lastPassPerf;

  /// The one-time database index is holding the main writer queue.
  ValueListenable<bool> get indexMaintenanceActive =>
      LocalDb.finalizedDayIndexBuilding;

  /// Where a running derive pass is (any kind, not only a user sync); null when
  /// none runs.
  ValueListenable<DeriveProgress?> get deriveProgress =>
      _deriveCoordinator.deriveProgress;

  /// Test seams: the engine is not injectable, so a test replaces the two
  /// calls the derive pass makes on it.
  @visibleForTesting
  DeriveRunHook? get debugDeriveRun => _deriveCoordinator.debugDeriveRun;
  @visibleForTesting
  set debugDeriveRun(DeriveRunHook? v) => _deriveCoordinator.debugDeriveRun = v;

  /// The source the artifact warmer uses. Null in production: the
  /// repository's own.
  @visibleForTesting
  ArtifactSource? get debugArtifactSource =>
      _deriveCoordinator.debugArtifactSource;
  @visibleForTesting
  set debugArtifactSource(ArtifactSource? v) =>
      _deriveCoordinator.debugArtifactSource = v;
  @visibleForTesting
  RescanHook? get debugRescanRecent => _deriveCoordinator.debugRescanRecent;
  @visibleForTesting
  set debugRescanRecent(RescanHook? v) =>
      _deriveCoordinator.debugRescanRecent = v;
  @visibleForTesting
  Future<DeriveOutcome> debugRunScheduled({required DeriveJobKind kind}) =>
      _deriveCoordinator.debugRunScheduled(kind: kind);
  @visibleForTesting
  void debugSetRecalc(RecalcState s) => _deriveCoordinator.debugSetRecalc(s);

  /// The saved Calculations power mode (Settings > Data & privacy).
  CalcPowerMode get calcPowerMode => Prefs.calcPowerModeValue;

  /// Saves [m] and applies it now: the coordinator's policy (derive hold,
  /// worker cap, warming, the Eager sweep), the BLE engine's debounce tiers and
  /// the iOS background-task power request. Switching recomputes nothing.
  Future<void> setCalcPowerMode(CalcPowerMode m) async {
    Prefs.setCalcPowerMode(m);
    _applyCalcPowerMode();
    notifyListeners();
  }

  void _applyCalcPowerMode() {
    final policy = CalcPowerPolicy(calcPowerMode);
    _deriveCoordinator.policy = policy;
    engine.deriveDebouncer = policy.debouncer;
    unawaited(IosBgTask.requestExternalPower(policy.mode == CalcPowerMode.eager));
  }

  @visibleForTesting
  set debugPowerSource(PowerSource? v) =>
      _deriveCoordinator.debugPowerSource = v;

  /// The policy from the saved mode, then the power subscription. Tests only;
  /// `_initSteps` does the same.
  @visibleForTesting
  Future<void> debugAttachPower() async {
    _applyCalcPowerMode();
    await _deriveCoordinator.attachPower();
  }

  // ── wake confirmation (see lib/compute/sleep_block_policy.dart) ─────────────
  // One store and one recorder for every source of wake evidence: the app
  // opened, band movement under a touch, the strap's alarm fired events, the
  // "I'm up" acknowledgement and Natural Wake firing. The headless pass notes
  // its alarm events into the same persisted store. A note that completes the
  // double confirmation stores it and re-derives the wake day.

  /// The clock the wake-confirmation wiring reads (default `DateTime.now`).
  @visibleForTesting
  DateTime Function()? debugWakeClock;

  /// Replaces the engine call that re-derives the day a confirmation just
  /// finalized; receives the day labels.
  @visibleForTesting
  Future<int> Function(Set<String> days)? debugDeriveDays;

  DateTime _wakeNow() => (debugWakeClock ?? DateTime.now)();

  late final DbWakeConfirmationStore _wakeStore =
      DbWakeConfirmationStore(now: _wakeNow);
  late final WakeConfirmationRecorder _wakeRecorder =
      WakeConfirmationRecorder(_wakeStore);

  /// Notes and derives still running; a test waits on them.
  final Set<Future<void>> _wakeSignals = {};

  void _trackWakeSignal(Future<void> f) {
    _wakeSignals.add(f);
    f.whenComplete(() => _wakeSignals.remove(f));
  }

  /// Completes when every wake-evidence note started so far, and the derive a
  /// completed confirmation triggers, has finished.
  @visibleForTesting
  Future<void> debugWakeSignalsSettled() async {
    while (_wakeSignals.isNotEmpty) {
      await Future.wait(_wakeSignals.toList());
    }
  }

  // AppState owns this display invalidation signal. Wake rows remain the
  // durable source; Home need not wait for derivation to finish to reread them.
  int _wakeEvidenceRevision = 0;
  int get wakeEvidenceRevision => _wakeEvidenceRevision;

  /// Notes one wake event; returns the confirmed moment when it completed the
  /// double confirmation. Never throws: evidence is best-effort and must not
  /// break the alarm, the wake tick or the touch that triggered it.
  Future<int?> _noteWake(WakeEvidenceKind kind, DateTime at) {
    final run = _noteWakeUnsafe(kind, at);
    _trackWakeSignal(run.then<void>((_) {}));
    return run;
  }

  Future<int?> _noteWakeUnsafe(WakeEvidenceKind kind, DateTime at) async {
    try {
      final moment = await _wakeRecorder.note(kind, at);
      if (!_disposed) {
        _wakeEvidenceRevision++;
        notifyListeners();
      }
      if (moment != null && !_disposed) {
        _log('[wake] confirmed awake at '
            '${DateTime.fromMillisecondsSinceEpoch(moment * 1000).toIso8601String()} '
            '(${kind.name} completed it).');
        _trackWakeSignal(_deriveConfirmedWakeDay(moment));
      }
      return moment;
    } catch (e) {
      _log('[wake] noting ${kind.name} failed (nothing else is affected): $e');
      return null;
    }
  }

  /// The confirmation finalizes the night: score it now, at the confirmed
  /// moment, rather than at the next unrelated pass.
  Future<void> _deriveConfirmedWakeDay(int moment) async {
    try {
      final day = await _wakeStore.blockDayId() ??
          dayLabelOf(DateTime.fromMillisecondsSinceEpoch(moment * 1000));
      final hook = debugDeriveDays;
      if (hook != null) {
        await hook({day});
        return;
      }
      await _waitForDerivation();
      if (_disposed) return;
      await _derive.runDays(_profile, {day}, force: true);
      final error = _derive.snapshot()['last_error'];
      if (error != null) {
        _log('[wake] re-deriving $day after the confirmation failed: $error');
        return;
      }
      await _deriveCoordinator.publishNow();
    } catch (e) {
      _log('[wake] re-deriving after the confirmation failed: $e');
    }
  }

  /// The app was opened (cold start or foreground resume). Notes
  /// `WakeEvidenceKind.appOpened` at [at] (default now); returns the confirmed
  /// wake moment when that completed the double confirmation. A backgrounded or
  /// headless process has no foreground to note.
  Future<int?> noteAppOpened({DateTime? at}) async {
    if (_background) return null;
    return _noteWake(WakeEvidenceKind.appOpened, at ?? _wakeNow());
  }

  Future<void>? _movementCheck;

  /// One movement check (what a fresh touch triggers): a touch at most 5
  /// minutes old plus band motion (`userAwakeFromInteraction`) notes
  /// `bandMovement` at this instant. Coalesced: a check already running is the
  /// one that answers.
  @visibleForTesting
  Future<void> debugCheckWakeMovement() => _checkWakeMovement();

  Future<void> _checkWakeMovement() {
    return _movementCheck ??= () async {
      try {
        final now = _wakeNow();
        final touches = [
          for (final t in _recentInteractions())
            if (!t.isAfter(now) && now.difference(t) <= kUserInteractionFreshness)
              t
        ];
        if (touches.isEmpty) return;
        final newest = touches.reversed.take(3).toList();
        final from = newest.last.subtract(kUserMotionHalfWindow);
        final to = newest.first.add(kUserMotionHalfWindow);
        final samples = await loadWakeSamples(from, to.isAfter(now) ? now : to);
        if (NaturalWakePlanner.userAwakeFromInteraction(
            now: now, interactions: newest, accel: samples.accel)) {
          await _noteWake(WakeEvidenceKind.bandMovement, now);
        }
      } catch (e) {
        _log('[wake] movement check failed (nothing else is affected): $e');
      } finally {
        _movementCheck = null;
      }
    }();
  }

  /// Foreground activity (a touch, coming back to the app): restarts the idle
  /// timer that warms Home/Health artifacts after 30 s of quiet.
  void noteForegroundActivity() {
    _deriveCoordinator.noteActivity();
    _noteInteraction();
  }

  // Touches in the foreground app, for Natural Wake: a touch plus band motion
  // at the same moment is a user who is awake. RAM only, thinned to one per
  // 10 s and capped, so a drag does not fill it. Only a FOREGROUND app records
  // one: a backgrounded or locked app has no touches to report.
  final List<DateTime> _interactions = [];
  static const Duration _interactionGap = Duration(seconds: 10);
  static const int _interactionCap = 30;

  void _noteInteraction({DateTime? at}) {
    if (_background) return;
    final now = at ?? DateTime.now();
    if (_interactions.isNotEmpty &&
        now.difference(_interactions.last) < _interactionGap) {
      return;
    }
    _interactions.add(now);
    if (_interactions.length > _interactionCap) {
      _interactions.removeAt(0);
    }
    // A fresh touch is the moment band movement can corroborate a wake.
    _trackWakeSignal(_checkWakeMovement());
  }

  /// Touches within the freshness bound, oldest first.
  List<DateTime> _recentInteractions() {
    final now = DateTime.now();
    _interactions.removeWhere(
        (t) => now.difference(t) > kUserInteractionFreshness);
    return List.unmodifiable(_interactions);
  }

  @visibleForTesting
  void debugNoteInteraction(DateTime at) => _noteInteraction(at: at);

  @visibleForTesting
  List<DateTime> get debugInteractions => _recentInteractions();

  /// Why derive work is held right now, for the staleness line; null when
  /// nothing is. Read off the scheduler, which already notifies on every hold
  /// change, so a screen following it needs no database read.
  StaleHold? get staleHold => staleHoldOf(_deriveScheduler.snapshot());

  /// Warm the artifact [key] (`beats|<day>`, `circadian`, ...) in the
  /// background through the one warmer: what a screen with nothing stored asks
  /// for instead of computing in its build path. When the warm stored a result
  /// the revision moves, so screens re-read and find it fresh. No warmer (no
  /// repository) or nothing stored: no bump.
  Future<void> requestWarm(String key) => _deriveCoordinator.requestWarm(key);

  @visibleForTesting
  DeriveScheduler get debugDeriveScheduler => _deriveScheduler;
  @visibleForTesting
  set debugLastRecTs(int? epochSeconds) => _lastRecTs = epochSeconds;
  @visibleForTesting
  Future<void> debugAfterDrain({bool heavy = false, bool changedOnly = false}) =>
      _deriveCoordinator.debugAfterDrain(heavy: heavy, changedOnly: changedOnly);
  StreamSubscription<String>? _tapSub;

  /// Set when the browser could not open a tapped release page, so the shell can
  /// say so with a retry; cleared by the shell once shown.
  final ValueNotifier<ReleasePage?> releaseOpenFailed = ValueNotifier(null);

  void _handleTapRoute(String route) {
    final t = resolveTapRoute(route); // pure — lib/notify/tap_router.dart
    final page = t.release;
    if (page != null) {
      // A release tap opens the validated page and navigates nowhere.
      unawaited(openReleasePage(page));
      return;
    }
    if (t.screen != null) screenRequest.value = t.screen;
    navRequest.value = t.tab;
  }

  Future<bool> openReleasePage(ReleasePage page) async {
    final opened = await UpdateCoordinator.openRelease(page);
    if (!opened && !_disposed) releaseOpenFailed.value = page;
    return opened;
  }

  /// The engine's `onCommitBatch` (the ACK gate). See the comments inside.
  Future<void> _commitSyncBatch(List<RawRecord> raws, List<Sample?> samples,
      String? trimTokenHex,
      {List<ArchiveRecord>? archives,
      List<EcgRawPacket>? ecgRawPackets,
      String? deviceFamily}) async {
    // THROWS, never silently succeeds. This is the ACK gate: only
    // `onCommit` can bank raws + archives + trim cursor in one
    // transaction, and DrainController reads durability FROM A THROW
    // (see its safe-trim invariant). Returning quietly here would tell
    // the drain the chunk was banked, it would ACK, and the band would
    // trim flash that this reset refused to store — turning a race into
    // real data loss on a band the user may not be deleting after all if
    // the reset then fails. A throw blocks the ACK and the records stay
    // on the strap.
    try {
      if (ResetGate.active || _replacingBand) {
        throw StateError('data reset or band replacement in progress — refusing to commit');
      }
      await (debugNativeCommit ?? _bandHost.commitNativeBatch)(
          raws, samples, trimTokenHex,
          archives: archives,
          ecgRawPackets: ecgRawPackets,
          deviceFamily: deviceFamily);
    } catch (_) {
      IosShortcutSync.foregroundCommitFailed();
      rethrow;
    }
    IosShortcutSync.foregroundCommitted(samples.length);
    // The chunk is durable. PROGRESS ONLY from here: the sync panel's
    // counts. It runs after the commit and can never throw (see
    // [_reportSyncCommit]), so it cannot fail, delay or reorder the ACK.
    _reportSyncCommit(raws.length + (archives?.length ?? 0),
        raws.map((r) => r.recTs));
  }




  /// Replaces [BandHost.commitNativeBatch] inside [debugCommitSyncBatch];
  /// [AppState.forTesting] has no band host. Tests only.
  @visibleForTesting
  CommitSyncBatchSink? debugNativeCommit;
  @visibleForTesting
  CommitSyncBatchSink get debugCommitSyncBatch => _commitSyncBatch;

  // Native maintenance cannot finish in a widget test's fake clock. Tests
  // opt in with the same starter only when they exercise real asynchronous I/O.
  final Call0<Future<void>>? indexMaintenanceStarter;

  AppState({this.indexMaintenanceStarter = const FinalizedDayIndexMaintenance()}) {
    TracksStore.scheduleListener = const ExperimentReminderListener();
    final views = WidgetsBinding.instance.platformDispatcher.views;
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    final isHeadless = views.isEmpty ||
                       lifecycle == AppLifecycleState.detached ||
                       lifecycle == null ||
                       lifecycle == AppLifecycleState.paused ||
                       lifecycle == AppLifecycleState.hidden;
    _background = isHeadless;

    _gestures = _newGestureController();
    engine = BleEngine(
      onRecord: _onRecord,
      onState: (s) => _onEngineState(LocalDb.kPrimaryDeviceId, s),
      log: _log,
      // M2: the engine stamps LocalDb.kPrimaryDeviceId on each StrapEvent;
      // forward the session's real device id here once DeviceSession exists.
      onEvent: _onLiveEvent,
      onEcgEvent: (e) => _ecgTransport?.onEngineEvent(e),
      onReadyEcgRecovery: _recoverEcgGuardOnReady,
      // Gated for the same reason as [_onRecord] — this one is wired straight
      // to LocalDb, so it bypasses every check AppState makes.
      onRecordsBatch: (raws, samples) async {
        if (_resetting || _replacingBand) return; // candidate is not the primary yet
        await LocalDb.insertRecordsBatch(raws, samples, processingOrigin: ProcessingOrigin.recentSync);
      },
      // RESUMABLE SYNC: atomic commit of decoded rows + continuation cursor
      // before the HISTORY_END ACK, and a reader to seed the offload frontier
      // from the durable high-water on (re)connect. Routed through BandHost
      // (M1a) rather than calling LocalDb.commitSyncBatch directly — same
      // durable commit, same arguments, one extra await frame, and the SAME
      // failure contract: `commitNativeBatch` rethrows so
      // `DrainController.commit` still reads durability from a throw.
      onCommitBatch: _commitSyncBatch,
      // Pre-setup fallback only: the drain path archives inside commitSyncBatch.
      onArchiveRecord: (raw) async {
        if (_resetting || _replacingBand) return;
        await LocalDb.archiveRawRecord(raw);
      },
      cursorReader: (base) =>
          LocalDb.getCursorInt(LocalDb.cursorKeyFor(base, LocalDb.kPrimaryDeviceId)),
      // Debounced compute trigger: with continuous listening there's no discrete
      // "sync done", so the engine coalesces stored-record bursts and fires this
      // once a burst goes quiet. Light pass = freshness-first (TODAY when data has
      // reached today, else the latest pending day). The foreground heavy finalize
      // still runs in openSession after the backlog fully drains.
      onDataStored: _onDataStored,
      onOffloadState: (active) => _deriveScheduler.setOffloadActive(active),
      // Smart Wake Window: piggyback on the engine's own 30 s keep-alive
      // tick rather than a second timer. See _checkSmartWake's doc for the
      // safety argument (short version: this can only ever ADD an early
      // buzz — the band's already-armed SET_ALARM fallback is never touched
      // here, in any branch).
      onKeepAlive: _checkSmartWake,
      // LIVE high-rate frames (0x28/0x2B/0x33) are ephemeral — routed here for the
      // live UI / breathing session, never persisted.
      onLiveFrame: _onLiveFrame,
      // Live HR/IMU ownership (#287): the engine reads the owner set inside
      // its reconcile loop; this side only mutates owners and nudges.
      liveOwners: _live.owners,
      deriveDataStaleness: () {
        final ts = _lastRecTs;
        if (ts == null || ts <= 0) return const Duration(days: 3650);
        final at = DateTime.fromMillisecondsSinceEpoch(ts * 1000);
        return DateTime.now().difference(at);
      },
      // Foreground-aware debounce tier (see DeriveDebouncer's doc): without
      // this, a catch-up sync's data staleness dropping below the fresh/stale
      // threshold — i.e. records finally reaching "now", exactly what the
      // user is watching for — flips the debounce into its SLOWEST tier
      // (60s quiet / 5min floor) at precisely the worst moment. `_background`
      // already exists for the derive-scheduler's own foreground/background
      // gate (see pauseForBackground/openSession); reusing it here costs
      // nothing new and keeps both signals consistent with each other.
      isForegroundActive: () => !_background,
    );
    _bandHost = _newPrimaryBandHost();
    // Seed the engine's link-power state (issue #200). `setBackground` is
    // otherwise only called on TRANSITIONS, and a headless start begins
    // backgrounded — without this the very case that most needs the cheap
    // connection interval would run at the fast one until the user next
    // foregrounded the app.
    engine.setBackground(_background);
    // A band's reply to a buzz is only ever logged; the Device lab shows it
    // while a counting session is (or just was) running.
    engine.onBuzzDiagnostic = _labBuzzDiagnostic;
    // The main alarm's snooze hangs on the band reporting why an alarm stopped.
    engine.onHapticsTerminated = _onHapticsTerminated;
    // Same reasoning for the derive pacing budget: it defaults to foreground and
    // otherwise only flips on a transition, so a headless start paced its very
    // first sweep as if the app were on screen.
    _deriveScheduler.setBackground(_background);
    final impl = LocalRepositoryImpl(
      getProfileMap: () => user,
      saveProfileFields: updateProfile,
      activitiesListener: _ActivitiesRefresh(this),
      mainSleepListener: _NapExtendsSleep(this),
    );
    repo = impl;
    ImportFocus.repo = impl; // what an import-time publish reads with
    // iOS BGProcessing/BGAppRefresh wakes while the FOREGROUND app owns the band
    // skip the headless BLE path (it would fight FBP for the peripheral) — route
    // them to a catch-up pull over the existing live connection instead.
    IosBgTask.foregroundPull = foregroundCatchUp;
    IosShortcutSync.attachForeground(syncForShortcut, engine);
    taskerBridge; // force init: register the method channel handler
    // A paired sensor's live beats, into the same trace as the band's. Touches
    // no radio — `HrsLink.reading` is a plain notifier whose identity survives
    // arm/disarm, which is why one listener for the life of this object works.
    HrsLink.instance.reading.addListener(_onHrsReading);
    // Same wiring, second notify-class sensor: PMD readings otherwise never
    // reach liveHr/the live trace at all (arm/disarm alone don't feed it).
    PolarPmdLink.instance.reading.addListener(_onPmdReading);
    _workout.reconcilePending = true;
    _initDone = _init();
    // Notification taps → request a tab switch (the shell listens to navRequest).
    _tapSub = NotificationService.instance.taps.listen(_handleTapRoute);
    unawaited(NotificationService.instance.consumeLaunchRoute());
    unawaited(checkPendingSiriRoute());
  }

  /// Build the object graph WITHOUT running [_init] and without touching a
  /// single platform plugin (no DB read, no prefs load, no BLE session, no
  /// notification/widget channels), so the state machines above can be
  /// unit-tested. Tests only.
  ///
  /// [engine] lets a test substitute a BleEngine subclass (e.g. one whose
  /// stream arming throws). When supplied it is used AS GIVEN — its callbacks
  /// are the test's responsibility, not wired back into this AppState.
  /// [haptics] replaces the band haptics service every producer is handed.
  /// [breathingNow] replaces the wall clock the breathing session is timed by.
  @visibleForTesting
  AppState.forTesting(
      {BleEngine? engine,
      EcgController? ecg,
      HapticsService? haptics,
      this.indexMaintenanceStarter,
      DateTime Function()? breathingNow}) {
    _background = false;
    _breathingNowForTesting = breathingNow;
    _hapticsForTesting = haptics;
    _ecg = ecg;
    _gestures = _newGestureController();
    this.engine = engine ??
        BleEngine(
          onRecord: _onRecord,
          onState: (s) => _onEngineState(LocalDb.kPrimaryDeviceId, s),
          log: _log,
          // M2: same marker as the constructor above.
          onEvent: _onLiveEvent,
          liveOwners: _live.owners,
        );
    // Same wiring as the real constructor, and for the same reason it is safe
    // here: a ValueNotifier, no plugin.
    HrsLink.instance.reading.addListener(_onHrsReading);
    PolarPmdLink.instance.reading.addListener(_onPmdReading);
  }

  /// A Siri/Shortcuts App Intent (e.g. "start breathing") may have set a
  /// pending route in the App Group before launching/foregrounding the app —
  /// see WidgetService.consumePendingRoute + StartBreathingIntent in
  /// OpenStrapIntents.swift. Checked on cold launch (constructor, above) AND
  /// on every foreground resume (app.dart's didChangeAppLifecycleState),
  /// since `openAppWhenRun = true` may just foreground an already-running
  /// process rather than trigger a fresh launch.
  ///
  /// Waits for [_initDone] FIRST — a launch's very first `resumed` lifecycle
  /// callback can fire before [_init] has loaded `_schedule` from disk just
  /// as easily as the constructor's own unawaited call can, and
  /// [_maybeEnableTomorrowAlarmFromSiri] must never run
  /// [setScheduleDay] against the still-default placeholder schedule. Both
  /// call sites route through here, so the guard lives once, here, rather
  /// than duplicated at each of them.
  Future<void> checkPendingSiriRoute() async {
    if (_initDone != null) await _initDone;
    await _maybeEnableTomorrowAlarmFromSiri();
    final route = await WidgetService.consumePendingRoute();
    if (route != null) _handleTapRoute(route);
  }

  /// EnableTomorrowAlarmIntent (Siri/Shortcuts) latches the instant it ran;
  /// the weekday it means is resolved here against the schedule
  /// ([siriTomorrowAlarmWeekday]) at that instant, not at this launch/resume,
  /// which may be after midnight. The widget process has no BLE, so it cannot
  /// arm the band itself; this is the actual write: flip that weekday's slot
  /// on at whatever hour/minute it already has (same as tapping that slot's
  /// toggle on the Alarm screen — never invents a time), then
  /// [setScheduleDay] re-arms the band immediately when connected. On
  /// failure, re-latch the request rather than drop it — a transient
  /// DB/BLE error shouldn't silently eat a Siri command; it just retries on
  /// the next launch/resume.
  Future<void> _maybeEnableTomorrowAlarmFromSiri() async {
    final request = await WidgetService.consumeEnableTomorrowAlarmRequest();
    if (request == null) return;
    final at = request.requestedAt;
    final weekday = at != null
        ? siriTomorrowAlarmWeekday(
            _schedule, DateTime.fromMillisecondsSinceEpoch(at * 1000))
        : request.weekday!;
    try {
      await setScheduleDay(weekday: weekday, enabled: true);
    } catch (e) {
      _log('[alarm] siri enable-tomorrow failed, will retry next resume: $e');
      await WidgetService.relatchEnableTomorrowAlarm(request);
    }
  }


  /// Set in [dispose]. Async work that resumes AFTER teardown must not touch
  /// state or call notifyListeners() — see dispose()'s own note about
  /// notifying a disposed ChangeNotifier (which throws in release). Timers are
  /// cancelled there, but an already-suspended `await` cannot be, so every
  /// continuation past an await in this class needs to re-check this.
  bool _disposed = false;

  /// Central disposal guard.
  ///
  /// Setting `_disposed` and checking it at each await point only covers the
  /// paths someone remembered to guard. Several notifications reach here from
  /// places that never see that flag — the derive scheduler's `onChanged`
  /// callback, in-flight derive-pass continuations, BLE engine callbacks —
  /// and notifying a disposed ChangeNotifier throws in release. Overriding the
  /// single funnel every one of them goes through makes the guard total instead
  /// of a list of remembered sites.
  @override
  void notifyListeners() {
    if (_disposed) return;
    _trackHeldEdge();
    super.notifyListeners();
  }

  @override
  void dispose() {
    _activityReviewRetry?.cancel();
    if (IosShortcutSync.foregroundSync == syncForShortcut) {
      IosShortcutSync.foregroundSync = null;
      IosShortcutSync.foregroundEngine = null;
    }
    _disposed = true;
    // Before the ECG controller goes: a gesture in flight stops its stream
    // through it.
    _gestures.dispose();
    // Before the live controller goes: it releases the IMU owner.
    _imuLab?.dispose();
    _live.dispose();
    _ecg?.dispose();
    _ecgTransport?.dispose();
    // EVERY timer this object owns, not just three of them.
    // The breathing recompute timer and _workoutTimer used to survive dispose, and
    // each of their callbacks ends in notifyListeners() on a disposed
    // ChangeNotifier (which throws in release).
    releaseChecks.removeListener(notifyListeners);
    releaseChecks.dispose();
    releaseOpenFailed.dispose();
    _tapSub?.cancel();
    _deviceRowSub?.cancel();
    _deviceRowSub = null;
    _sync.dispose();
    _alarmGraceTimer?.cancel();
    _alarmGraceTimer = null;
    _resetQuiet();
    wake.dispose();
    _wakeOrchestrator.dispose(); // ends any Natural repeat
    _snooze?.status.removeListener(_onSnoozeStatus);
    _snooze?.dispose(); // keeps a pending snooze for the next launch
    // In-process timers are gone and the band-prompt lease is released (nothing
    // here can renew it). The persisted snooze AND the OS backstop stay: they
    // are for a process that is not running.
    if (engine.highFreqReason == kSnoozePromptReason) {
      unawaited(engine
          .applyHighFreqWakeWindow(
              enabled: false, targetWake: null, reason: kSnoozePromptReason)
          .catchError((Object _) {}));
    }
    // Both controllers cancel their timer and nothing else: a live workout is
    // not finalized, the display hold and Live Activity are not released, the
    // route recorder is not stopped and a breathing session is not ended.
    // That is today's behaviour, pinned by test/app_state_workout_dispose_test.dart
    // and tracked as a follow-up rather than changed by the move.
    breathPacer.dispose(); // before the controller: it clears the cue latch
    _breathing.dispose();
    _workout.dispose();
    // The sensor's notifier OUTLIVES this object (HrsLink is a singleton), so
    // a listener left on it is a leak that calls into a disposed
    // ChangeNotifier on the next beat.
    HrsLink.instance.reading.removeListener(_onHrsReading);
    final hrsId = _hrsTraceId;
    _hrsTraceId = null;
    if (hrsId != null) _clearLiveHrTrace(hrsId);
    PolarPmdLink.instance.reading.removeListener(_onPmdReading);
    final pmdId = _pmdTraceId;
    _pmdTraceId = null;
    if (pmdId != null) _clearLiveHrTrace(pmdId);
    BandOwnership.markForegroundIntent(false);
    _sync.releaseForegroundLease();
    _deriveCoordinator.dispose();
    unawaited(_scaleWatcher?.stop());
    _waterBuzzer.dispose();
    _medBuzzer.dispose();
    // Owned notifiers/observers. notificationRelay in particular holds a
    // WidgetsBindingObserver, a 120 s Timer.periodic and a StreamSubscription —
    // its observer accumulated on the binding across every hot restart.
    notificationRelay.dispose();
    gestureSettings.dispose();
    navRequest.dispose();
    syncOperations.dispose();
    sleepEditRunner.dispose();
    sleepOperations.dispose();
    screenRequest.dispose();
    pilotWake.dispose();
    super.dispose();
  }

  /// Arm every periodic/one-shot timer this object owns, so a test can prove
  /// [dispose] actually cancels all of them (an outstanding Timer fails a
  /// `testWidgets` case). Tests only — nothing in the app calls this.
  @visibleForTesting
  void debugArmOwnedTimers() {
    // ignore: invalid_use_of_visible_for_testing_member
    _sync.debugArmBackfillTimer();
    _alarmGraceTimer ??= Timer(const Duration(minutes: 5), () {});
    _breathing.debugArmTimer();
    _workout.debugArmTimer();
  }

  /// The live-stream owner set the engine reads right now. Tests only.
  @visibleForTesting
  LiveStreamOwners get debugLiveOwners => _live.owners();

  /// Run start-up (guarded, exactly as the constructor fires it) so a test can
  /// drive the failure path. Tests only.
  @visibleForTesting
  Future<void> debugInit() => _init();

  /// Run the orphaned-live-workout reconcile directly. Tests only — in the app
  /// it is kicked unawaited from [_init].
  @visibleForTesting
  Future<void> debugReconcileOrphanedLiveWorkout() =>
      _workout.reconcileOrphanedLiveWorkout();

  /// Run the cross-day anchor read (nightly RHR, quiet-waking level) that
  /// `_initSteps` awaits before the reconcile above. Tests only.
  @visibleForTesting
  Future<void> debugRefreshNightlyRhr() => _refreshNightlyRhr();

  /// Feed one live accel frame through the live-pedometer path exactly as
  /// [_onLiveFrame] does, with the ingest wall-clock supplied by the caller.
  /// Tests only — lets a test replay a session's frames deterministically.
  @visibleForTesting
  void debugFeedLiveAccel(
    List<double> mags, {
    int? recTs,
    required int atMs,
  }) {
    _ingestLiveMagsAt(proto.ImuFrame(recTs ?? 0, 0, mags), atMs);
    _trackCoverage(recTs);
  }

  /// Run one live frame through [_onLiveFrame] and one reading through the
  /// live-HR trace. Tests only — the Live devices buffer is fed from both.
  @visibleForTesting
  void debugOnLiveFrame(int pt, String hex, int? recTs) =>
      _onLiveFrame(pt, hex, recTs);

  @visibleForTesting
  bool debugAppendLiveHr(String deviceId, int? hr, int? atMs) =>
      _appendLiveHr(deviceId, hr, atMs);

  /// End the live-pedometer session (persist the coverage window) without a
  /// BLE disconnect. Tests only.
  @visibleForTesting
  Future<void> debugFinalizeLivePedometer() => _finalizeLivePedometer();

  /// Run one 1 Hz live-workout tick without the timer. Tests only — the tick is
  /// where a stale heart rate would be billed into zone-seconds and strain.
  @visibleForTesting
  void debugTickWorkout() => _workout.debugTickWorkout();

  /// Feed one live strap event through [_onLiveEvent], as the engine's
  /// callback does. Tests only.
  @visibleForTesting
  void debugOnLiveEvent(StrapEvent e) => _onLiveEvent(e);

  /// Feed a strap alarm-lifecycle event (56 set / 57–58 fired / 59 cleared)
  /// without going through the BLE event path. Tests only.
  @visibleForTesting
  void debugHandleAlarmEvent(int id, {int? ts, int? tsSec, String? hex, bool bodyVerified = true}) => _handleAlarmEvent(
      id, ts ?? tsSec ?? DateTime.now().millisecondsSinceEpoch ~/ 1000, hex: hex, bodyVerified: bodyVerified);

  /// Feed one `DeviceState` through [_onEngineState] for [deviceId], exactly
  /// as `BleEngine`'s `onState` callback does. Tests only — lets a test drive
  /// the per-device live-HR dedupe (M6 §11) without a real BLE stream.
  @visibleForTesting
  void debugFeedEngineState(String deviceId, DeviceState s) =>
      _onEngineState(deviceId, s);

  @override
  Future<void> refreshReminderSleep() async {
    if (_disposed || ImportFocus.active.value) return;
    try {
      final now = DateTime.now();
      final prefs = await NotificationPrefs.load();
      final sleep = await ReminderSleepGate.load(now: now);
      final due = _stillnessDueAt;
      if (sleep.reasonAt(prefs, now) != null ||
          (due != null && sleep.reasonAt(prefs, due) != null)) {
        await NotificationService.instance.cancel(NotificationService.idStillness);
        _stillnessDueAt = null;
      }
      await armWaterReminder(prefs);
      await _ensureRemindersScheduled();
      // An eligible recovery pass for held release announcements: from cache,
      // revalidated, no request.
      unawaited(releaseChecks.releaseHeld());
      if (!_disposed) bumpInsights(); // withdrawal can change totals without logging a new slot
    } catch (_) { /* Retried on the next publication or foreground refresh. */ }
  }

  /// (Re)arm the strap-buzz timer for the water reminder from the current
  /// notification prefs. Call at launch and whenever the toggle changes (the
  /// Notifications screen passes [prefs] so we skip a reload). Timers don't
  /// persist, so launch is not optional.
  Future<void> armWaterReminder([NotificationPrefs? prefs]) async {
    final p = prefs ?? await NotificationPrefs.load();
    final sleep = await ReminderSleepGate.load(now: DateTime.now());
    _waterBuzzer.configure(
      enabled: p.waterEnabled,
      slotMinutes: NotificationCenter.waterCadenceMinutes(p),
    );
    // Launch and every change of the toggle: log the slots a dead app missed.
    await catchUpAssumedWater(prefs: p, sleep: sleep);
  }

  /// "Assume I drank water": logs every reminder slot due so far that has not
  /// been logged yet (see [AssumedWater.catchUp]); each slot logs at most once,
  /// ever. Runs at launch, on resume, at each slot while the app is alive and
  /// when the toggle changes. Reads the stored prefs unless [prefs] is given;
  /// with the toggle off it writes nothing. Best-effort: a failed write is
  /// retried by the next run, so it never throws. Returns how many glasses were
  /// newly logged.
  Future<int> catchUpAssumedWater({NotificationPrefs? prefs, DateTime? now, ReminderSleepGate? sleep}) async {
    try {
      final p = prefs ?? await NotificationPrefs.load();
      final n = await AssumedWater.catchUp(
        p,
        now: now ?? DateTime.now(),
        system: await UnitsController.savedSystem(),
        sleep: sleep,
      );
      if (n > 0) bumpInsights(); // live Nutrition / Journal re-read the day
      return n;
    } catch (_) {
      return 0;
    }
  }

  /// The strap-buzz timer, for tests (its `onSlot` is the live-app hook).
  @visibleForTesting
  WaterBuzzer get debugWaterBuzzer => _waterBuzzer;

  /// Push a just-saved low-battery threshold into the device-alert pipeline.
  /// DeviceAlerts restores its threshold once per process; without this a
  /// change made in Settings would not apply until the next restart.
  Future<void> refreshBatteryThreshold(NotificationPrefs prefs) async {
    _deviceAlerts.refreshThreshold();
  }

  bool _vacuumedThisLaunch = false;

  /// Give the FILESYSTEM back the pages the retention prune freed.
  ///
  /// Deleting rows only moves pages to SQLite's freelist; the file never
  /// shrinks below its all-time high-water mark, so an install that once let a
  /// substrate backlog build (or that went through v39's two shadow-copy
  /// migrations) keeps that size forever even though the space is unused. See
  /// [LocalDb.vacuumIfBloated] for why this is a one-off VACUUM and not
  /// `auto_vacuum`.
  ///
  /// A VACUUM rewrites the whole file under an exclusive lock and wants ~2× the
  /// file size free on disk, so it runs at exactly one moment: right after a
  /// FOREGROUND heavy derive, with no live session and nothing else in flight.
  /// Never on the sync/ACK path, never backgrounded, and at most once a launch
  /// — steady state has nothing left to reclaim on a second pass.
  Future<void> _maybeReclaimDiskSpace() async {
    if (_vacuumedThisLaunch || _disposed) return;
    if (_background || busy || _liveSessionActive) return;
    _vacuumedThisLaunch = true;
    try {
      // Under the derive latch, skipped if a pass holds it: a VACUUM can
      // renumber the archive's rowids under a replay reading them.
      final freed =
          await DerivationEngine.ifIdle(-1, () => LocalDb.vacuumIfBloated());
      if (freed < 0) {
        _vacuumedThisLaunch = false; // the next heavy derive tries again
        return;
      }
      if (freed > 0) {
        _log('[db] vacuum returned ${freed >> 20} MB to the filesystem');
      }
    } catch (e) {
      // Out of disk, or another connection holds a lock. Storage hygiene —
      // nothing user-facing depends on it, and the next launch tries again.
      _log('[db] vacuum skipped: $e');
    }
  }

  /// Local push when a NEW physiological day's recovery lands (sleep window
  /// closed + recovery computed). Best-effort; fires at most once per day_id —
  /// the last-notified day is persisted so a relaunch/re-derive never re-fires.
  ///
  /// This is the user-need cadence hook from the derive-completion path: you
  /// wake into a new day and your recovery is ready.
  static const String _kLastRecoveryNotifDay = 'last_recovery_notif_day';
  Future<void> _maybeNotifyRecoveryReady() async {
    // A wipe (or merge, or rebuild) while anything below is awaited means the
    // score read above it is deleted data: say nothing and claim nothing.
    final generation = LocalDb.storeGeneration;
    try {
      final row = await LocalDb.latestDayResult();
      if (row == null || LocalDb.storeReplacedSince(generation)) return;
      final dayId = (row['day_id'] ?? row['date'])?.toString();
      if (dayId == null || dayId.isEmpty) return;
      final score = (row['readiness'] as num?)?.round();
      if (score == null) {
        return; // recovery not computed (no nocturnal HRV) → no fire
      }
      final prefs = await SharedPreferences.getInstance();
      if (prefs.getString(_kLastRecoveryNotifDay) == dayId) {
        return; // already fired
      }
      if (LocalDb.storeReplacedSince(generation)) return;
      // The day's sleep block through the read seam (the bundle store), not
      // a payload_json decode: storage is the seam's. A failed read leaves it
      // null, which the settled check below treats as not settled for today.
      Map<String, dynamic>? payload;
      try {
        payload = await (repo ?? LocalRepositoryImpl(
          getProfileMap: () => user,
        )).getDayBlock(dayId, const ['sleep']);
      } catch (_) {
        payload = null;
      }
      if (LocalDb.storeReplacedSince(generation)) return;
      // Home holds a partial night back; announcing it would also spend the
      // day's guard before the real recovery lands.
      if (!recoveryNightSettled(
        dayId: dayId,
        payload: payload,
        dataEdgeSec: await LocalDb.lastDecodedRecTs() ?? 0,
        nowSec: DateTime.now().millisecondsSinceEpoch ~/ 1000,
      )) {
        return;
      }

      // Sleep hours from the day's bundle accounting (tst), for the body copy.
      String slept = '';
      try {
        if (payload != null) {
          final acct = ((payload['sleep'] as Map?)?['accounting'] as Map?);
          final tstSec = ((acct?['value'] as Map?)?['tst_sec'] as num?)
              ?.toDouble();
          if (tstSec != null && tstSec > 0) {
            final m = (tstSec / 60).round();
            slept = ', slept ${m ~/ 60}h ${m % 60}m';
          }
        }
      } catch (_) {
        /* body just omits the slept-for clause */
      }
      if (LocalDb.storeReplacedSince(generation)) return;

      // GUARD AFTER PRESENT. Writing _kLastRecoveryNotifDay before the emit
      // burned the once-per-day guard on an event that never reached the user:
      // a band syncing at 06:40 lands the new day's recovery inside the DEFAULT
      // 22:00–07:00 quiet window, emit drops it, and the guard then blocked
      // every retry for the rest of the day. emitOncePerDay consumes the guard
      // only on a real present, so the next derive pass after 07:00 fires it.
      final fired = await NotificationCenter.instance.emitOncePerDay(
        prefsKey: _kLastRecoveryNotifDay,
        dayId: dayId,
        e: NotificationEvent(
          dedupeKey: '$dayId:recovery_ready',
          category: NotifCategory.recovery,
          priority: NotifPriority.normal,
          title: 'Your recovery is ready',
          body: 'Recovery $score$slept.',
          date: dayId,
          // kRouteRecovery, NOT the bare /today: this event sat dead for
          // months because the recovery channel was one `classOf` dropped —
          // it is the route that re-sanctions it as a prompt (and
          // recoveryEnabled that mutes it).
          route: kRouteRecovery,
        ),
      );
      if (fired) {
        _log('[notify] recovery-ready fired for $dayId (score=$score)');
      }
    } catch (e) {
      _log('[notify] recovery-ready skipped: $e');
    }
  }

  /// Foreground cadence pass. Wind-down + weekly recap are now REAL OS-scheduled
  /// notifications (see _ensureRemindersScheduled) so they fire even when the app
  /// is closed — we just re-assert that schedule here (cheap, idempotent, picks up
  /// any prefs change), then run the data-driven foreground nudges.
  Future<void> runCadenceChecks() async {
    try {
      if (!isPaired) return;
      await _ensureRemindersScheduled();
      await _maybeNotifyStepGoal();
      await _maybeNotifyInactivity();
      // Opt-in auto-import of Health workouts (off by default; self-gates on
      // permission + a 1 h throttle — see AutoWorkoutImport). Foreground
      // cadence is the trigger: workouts are not live data, and this never
      // prompts.
      unawaited(AutoWorkoutImport.maybeRun());
      await _maybeGenerateBriefing();
      unawaited(_checkSchemaHealth()); // throttled internally to 24h
      // Staleness-escalation meta-layer: the SAME check the headless path
      // runs (shared cooldown via SharedPreferences, so foreground and
      // background never double-fire) — a foreground open is exactly when a
      // background wake-source failure streak should finally surface.
      // allowPermissionPrompt:true is correct HERE (unlike the headless
      // default) — runCadenceChecks only ever runs from an active foreground
      // scene (app.dart's didChangeAppLifecycleState), so this is a genuinely
      // contextual moment to ask, per Apple's/Android's notification docs.
      unawaited(checkSyncStaleness(allowPermissionPrompt: true));
    } catch (e) {
      _log('[notify] cadence checks skipped: $e');
    }
  }

  // ── AI briefings (BYOK — see lib/ai/) ────────────────────────────────────────

  /// The BYOK provider config (owned by main.dart's provider tree). Attached
  /// once by the app widget so briefings/reminders can check `hasKey` and call
  /// the shared plumbing. A key change re-asserts the notification schedule.
  CoachConfig? coachConfig;
  void attachCoachConfig(CoachConfig c) {
    if (identical(coachConfig, c)) return;
    coachConfig = c;
    c.addListener(() => unawaited(_ensureRemindersScheduled()));
    unawaited(_ensureRemindersScheduled());
  }

  /// Re-assert the AI notification schedule (settings screens call this after
  /// a prefs change; also runs on every foreground via runCadenceChecks).
  Future<void> refreshAiReminders() => _ensureRemindersScheduled();

  /// Screens that just wrote a briefing/journal state call this so Today's
  /// AI card (which reads BriefingStore synchronously at build) repaints.
  void briefingUpdated() => notifyListeners();

  int _lastBriefingAttemptMs = 0;

  /// Opportunistic generation on foreground: iOS can't run BYOK network in the
  /// background, so the scheduled notification is only a light prompt — the
  /// real summary is generated (a) when the breakdown screen opens, and (b)
  /// HERE, on the first foreground of the morning/evening window, so the Today
  /// card + breakdown open instantly. Cached per day+period; rate-limited so a
  /// failing provider never gets hammered.
  Future<void> _maybeGenerateBriefing({DateTime? now}) async {
    final cfg = coachConfig;
    final r = repo;
    if (cfg == null || !cfg.configured || r == null) return;
    final at = now ?? DateTime.now();
    if (at.millisecondsSinceEpoch - _lastBriefingAttemptMs < 10 * 60 * 1000) {
      return; // one attempt per 10 min — never a retry storm
    }
    try {
      final ai = await AiPrefs.load();
      final minOfDay = at.hour * 60 + at.minute;
      BriefingPeriod? want;
      // The SAME resolved time the sweep notification is armed for. Reading
      // the raw `eveningMin` here would generate — and permanently cache —
      // tonight's sweep at 20:00 for a user whose slot is 21:45, off a day
      // that was not over yet.
      final eveningMin = ai.resolvedEveningMin(
        bedtimeMinOfDay: (await _readCrossdaySummary()).bedtimeMin,
      );
      if (ai.eveningEnabled && minOfDay >= eveningMin) {
        want = BriefingPeriod.evening;
      } else if (ai.morningEnabled && minOfDay >= AiPrefs.morningFloorMin) {
        want = BriefingPeriod.morning;
      }
      if (want == null || BriefingStore.read(want) != null) return;
      if (want == BriefingPeriod.morning) {
        // Don't opportunistically write (and permanently cache) a morning
        // briefing off a still-syncing/truncated overnight — e.g. the band
        // disconnected mid-sleep and the app is only foregrounded at 5am, so
        // "overnight_state" is still 'building'. Wait for it to genuinely
        // settle; the 10-min rate limit above already caps how often we check.
        final today = await r.getToday();
        final status = (today['status'] as Map?)?.cast<String, dynamic>();
        final overnightState = status?['overnight_state']?.toString();
        if (overnightState != 'ready') return;
      }
      _lastBriefingAttemptMs = at.millisecondsSinceEpoch;
      await BriefingEngine(config: cfg, repo: r).generate(want, now: at);
      _log('[ai] ${want.id} briefing generated');
      notifyListeners(); // Today card reads the store synchronously
    } catch (e) {
      _log('[ai] briefing generation skipped: $e');
    }
  }

  /// Fire once per day when the daily step ESTIMATE crosses the user's goal.
  /// Reads the latest derived `steps` series (an estimate — same tier as the
  /// Steps tile), so it never claims a precise count.
  static const String _kLastStepGoalDay = 'last_stepgoal_day';
  Future<void> _maybeNotifyStepGoal() async {
    try {
      // Same default every other step-goal reader uses — a user who never
      // opened the goal editor still sees "100% of goal" on Home.
      final goal =
          (user?['step_goal'] as num?)?.toInt() ?? kDefaultStepGoal;
      if (goal <= 0) return;
      final rows = await LocalDb.metricSeries('steps');
      if (rows.isEmpty) return;
      final last = rows.last;
      final date = last['date'] as String?;
      final steps = (last['value'] as num?)?.toInt();
      if (date == null || steps == null || steps < goal) return;
      // GUARD AFTER PRESENT — same shape as the recovery-ready fix above: the
      // guard used to be written before the emit, so a goal crossed inside
      // quiet hours (or with notifications denied) burned the day's only shot.
      await NotificationCenter.instance.emitOncePerDay(
        prefsKey: _kLastStepGoalDay,
        dayId: date,
        e: NotificationEvent(
          dedupeKey: '$date:step_goal',
          category: NotifCategory.reminders,
          // NORMAL + kRouteSteps, not low + /today: reminders-at-low was one
          // of the dropped pairs, so this achievement never once reached a
          // shade. It is a prompt now (route-keyed), muted via
          // stepGoalEnabled.
          priority: NotifPriority.normal,
          title: 'Step goal reached',
          body: 'You reached about $steps steps. Your goal is $goal.',
          date: date,
          route: kRouteSteps,
        ),
      );
    } catch (_) {
      /* best-effort */
    }
  }

  /// Sedentary desk-job posture check. HONEST LIMIT: movement/posture are only
  /// visible while the band is streaming live IMU, so this only evaluates on
  /// foreground open (issue #123 doesn't cover this branch — "recently prone"
  /// is a short rolling ~15 min window, not a monotonic idle timer, so it
  /// doesn't translate into a single OS-scheduled instant the way the
  /// "time to move" nudge below does; still foreground-only for now).
  ///
  /// WIRED under the Movement-nudge switch: this event used to emit on
  /// reminders/low with a bare `/today` route — exactly the pair `classOf`
  /// drops — so it never once reached a shade (the stillness nudge's own
  /// history, pre-schedulableIds). It now rides [kRouteMovement] at prompt
  /// class, gated by `movementEnabled`, and on a real present it also buzzes
  /// the band — safe because this only ever runs with recent live IMU, i.e. a
  /// link that was alive moments ago.
  static const String _kLastInactivityMs = 'last_inactivity_ms';
  Future<void> _maybeNotifyInactivity() async {
    try {
      if (_lastWalkMs == 0) return; // no live data
      final now = DateTime.now();
      if (now.hour < 9 || now.hour >= 21) return; // daytime only
      final nowMs = now.millisecondsSinceEpoch;

      final walkIdleMs = nowMs - _lastWalkMs;
      final recentlyProne =
          _lastProneMs > 0 && (nowMs - _lastProneMs) < 15 * 60 * 1000;
      if (walkIdleMs < 90 * 60 * 1000 || !recentlyProne) return;

      final prefs = await SharedPreferences.getInstance();
      final lastFired = prefs.getInt(_kLastInactivityMs) ?? 0;
      if (nowMs - lastFired < 2 * 60 * 60 * 1000) return; // rate-limit to /2h

      // CodeRabbit caught this as un-padded (e.g. "2026-7-5" instead of
      // "2026-07-05") — breaks the YYYY-MM-DD convention every other
      // dedupeKey/date field in this file already follows.
      final today = todayLabel();
      // GUARD AFTER PRESENT — same shape as the two above. Stamping the
      // rate-limit before the emit meant a nudge dropped by quiet hours or a
      // muted category silenced the check for the next two hours, so unmuting
      // it at 09:20 bought you nothing until 11:05.
      final fired = await NotificationCenter.instance.emit(
        NotificationEvent(
          dedupeKey: '$today:posture:${nowMs ~/ (2 * 60 * 60 * 1000)}',
          category: NotifCategory.reminders,
          // NORMAL, not low: reminders-at-low is one of the dropped pairs,
          // and prompt class requires normal priority.
          priority: NotifPriority.normal,
          title: 'Time to move',
          body:
              'You have been in a typing posture for over 90 minutes without walking.',
          date: today,
          route: kRouteMovement,
        ),
      );
      if (fired) {
        await prefs.setInt(_kLastInactivityMs, nowMs);
        // Strap haptic alongside the shade card — the WaterBuzzer trade in a
        // place that doesn't need its own timer: the live IMU feed this check
        // just read IS the proof of a recent link.
        // Band delivery is already handled by NotificationCenter.dispatcher.
      }
    } catch (_) {
      /* best-effort */
    }
  }

  // ── "Time to move" — provisional OS-scheduled nudge (issue #123) ───────────
  // Previously this was ALSO only ever evaluated on foreground open (same
  // in-memory `_lastMovementMs` this function used to read, presented via an
  // immediate NotificationCenter.emit — no wall-clock timer, so it could only
  // ever "fire" the instant the app happened to be opened). Fixed per the
  // issue's own recommended lowest-risk shape: whenever live IMU shows real
  // motion, OS-schedule a ONE-SHOT "time to move" for `now + 2h`
  // (NotificationService.scheduleOnce, same zonedSchedule plumbing wind-down/
  // weekly-recap/hydration already use) and cancel+reschedule it on every
  // subsequent movement — so it only actually fires if the user stays still,
  // uninterrupted, for the full 2h window, and it fires from the OS wall-clock
  // even while the app is closed.
  int _lastStillnessScheduleMs = 0;
  DateTime? _stillnessDueAt;
  Future<void> _rescheduleStillnessNudge(int nowMs) async {
    // Throttle: _ingestLiveMags can call this many times a second while the
    // user is actively moving — the 2h nudge window doesn't need OS-scheduler
    // churn anywhere near that tight.
    if (nowMs - _lastStillnessScheduleMs < 10 * 60 * 1000) return;
    _lastStillnessScheduleMs = nowMs;
    try {
      // Opt-in, off by default. Read here rather than cached because this runs
      // at most once every ten minutes and SharedPreferences is already in
      // memory — and because the switch has to bite on the next movement, not
      // at the next launch. It is also what makes the slot allow-listed at all
      // (NotificationService.schedulableIds): a nudge with no off switch was
      // refused there, and had never once fired.
      final prefs = await NotificationPrefs.load();
      if (!prefs.phoneDeliveryEnabled('movement')) return;
      await NotificationService.instance.cancel(NotificationService.idStillness);
      final at = NotificationCenter.stillnessNudgeAt(
          prefs, DateTime.fromMillisecondsSinceEpoch(nowMs),
          sleep: await ReminderSleepGate.load(now: DateTime.fromMillisecondsSinceEpoch(nowMs)));
      _stillnessDueAt = at;
      if (at == null) return;
      await NotificationService.instance.scheduleOnce(
        id: NotificationService.idStillness,
        category: NotifCategory.reminders,
        title: 'Time to move',
        body: "You've been still for a couple of hours.",
        at: at,
        route: '/today',
      );
    } catch (_) {
      /* best-effort */
    }
  }

  /// True while a user-initiated full re-analysis is running (drives the button's
  /// spinner). Separate from the engine's internal coalescing flag.
  bool reanalyzing = false;

  /// Human-readable progress for the Re-analyze button, e.g. "Analyzing 3/12".
  /// Empty when idle. Updated per-day as the sweep advances.
  String reanalyzeProgress = '';

  /// Force-derive [days] (a wearable was enabled, disabled or switched), then
  /// refresh. Waits out a pass already running rather than dropping the ask.
  Future<bool> rederiveDays(Set<String> days) async {
    if (days.isEmpty) return true;
    while (_derive.running) {
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
    // No `await` between the check above and the call below, and runDays
    // claims the engine before its own first `await`: nothing can start in
    // between, so this call cannot hit runDays' "already running" return.
    try {
      await _derive.runDays(_profile, days, force: true);
      // Freshness, then the bump, through the one publish path.
      await _deriveCoordinator.publishNow();
      return true;
    } catch (e) {
      _log('[derive] wearable re-derive failed: $e');
      return false;
    }
  }

  /// User-initiated "Re-analyze data": force-derive EVERY day that has raw,
  /// ignoring the derived cursor, then refresh the UI. Returns the number of days
  /// derived (for a result message). Use when screens are empty despite stored raw.
  Future<ReanalyzeOutcome> reanalyzeAll() async {
    await _waitForDerivation();
    reanalyzing = true;
    reanalyzeProgress = 'Analyzing…';
    notifyListeners();
    final pass = _deriveCoordinator.beginPass(PassOrigin.manual);
    try {
      // The user asked for a fresh answer: today's morning pin would otherwise
      // hold the old number in the ring while the re-analysis summary reports
      // the new one. The re-derive below re-pins once the night is final.
      // run() drops a call while another pass holds the latch, so wait it out
      // and release right before ours takes it (as _reanalyzeForOverride).
      do {
        while (_derive.running) {
          await Future<void>.delayed(const Duration(milliseconds: 250));
        }
        await LocalDb.releaseFrozenHeadline(LocalDb.localDayLabelNow());
      } while (_derive.running);
      var failedDays = 0;
      String? runError;
      final n = await _derive.run(
        _profile,
        heavy: true,
        onOutcome: (failed, error) { failedDays = failed; runError = error; },
        force: true,
        onScope: pass.scope,
        // Per-day callback: surface progress AND refresh the UI so each real day's
        // metrics appear as soon as it's derived (Today fills in one day at a time).
        onDayDone: (day, index, total) async {
          pass.day(day, index, total);
          reanalyzeProgress = 'Analyzing $index/$total';
          if (index == total || index == 1 || index % 3 == 0) {
            notifyListeners();
          }
        },
      );
      if (runError != null) return (days: n, failedDays: failedDays, error: runError);
      await _deriveCoordinator.publishNow();
      return (days: n, failedDays: failedDays, error: runError);
    } catch (e) {
      _log('[derive] reanalyze failed: $e');
      return (days: 0, failedDays: 0, error: '$e');
    } finally {
      pass.end();
      reanalyzing = false;
      reanalyzeProgress = '';
      notifyListeners(); // screens re-read the derived store
    }
  }

  // ── SLEEP OVERRIDE (manual entry + fallback confirm) ────────────────────────

  /// Manual sleep entry (Approach 1): the user gives the in-bed window for [date]
  /// (local YYYY-MM-DD). Stored as the source of truth, then a force re-derive
  /// restages that day FROM the window — even if it was finalized/locked.
  late final SleepCoordinator sleepOperations = SleepCoordinator(
    persist: (day,start,end) => _writeMain(day,start,end),
    derive: (day) async {
      unawaited(sleepEditRunner.start().catchError((Object e) => _log('[sleep edit] $e')));
      return {'recalculating': true};
    },
    saveSchedule: (json) async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('expected_sleep_schedule_v1', jsonEncode(json));
    },
  )..addListener(notifyListeners);

  Future<void> loadExpectedSleepSchedule() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString('expected_sleep_schedule_v1');
    if (raw != null) {
      try {
        sleepOperations.schedule = ExpectedSleepSchedule.fromJson(
          (jsonDecode(raw) as Map).cast<String, Object?>());
      } on FormatException catch (e) { _log('[schedule] $e'); }
      on TypeError { _log('[schedule] Invalid saved sleep schedule'); }
    }
  }

  /// Save the expected sleep schedule on its own — no night, no samples needed.
  /// The same pref `setOverride(useSchedule: true)` writes.
  Future<void> setExpectedSleepSchedule(ExpectedSleepSchedule next) async {
    await sleepOperations.saveSchedule(next.toJson());
    sleepOperations.schedule = next;
    await refreshReminderSleep();
    await _refreshHighFreqWakeWindow();
    notifyListeners();
  }

  @visibleForTesting
  SleepEditQueue? debugSleepEditQueue;

  late final SleepEditRunner sleepEditRunner = SleepEditRunner(
    queue:debugSleepEditQueue??const LocalSleepEditQueue(),
    effects: _AppSleepEditEffects(this),
  );

  /// The edit fence of the night being calculated, taken as its pass starts.
  /// If it has moved when the pass ends, an earlier night was edited meanwhile.
  int? _sleepEditPassFence;

  /// How long a sleep edit waits for a calculation already running before it
  /// requeues (not fails).
  @visibleForTesting
  Duration sleepEditWaitLimit = const Duration(minutes: 10);

  /// The Sources read seam over the sources that exist right now. Reads only:
  /// `device`, `device_coverage`, `signal_priority` and retained 1 Hz rows.
  SourceService get sourceService => SourceService(sources: liveSources(this));

  @visibleForTesting
  SourceService debugSourceService({
    required List<HealthSource> sources,
    DateTime Function()? now,
  }) => SourceService(sources: sources, now: now);

  @visibleForTesting
  SourceViews debugSourceViews() => const SourceViews();

  /// The Advanced "Rebuild history with this priority" action: re-derive every
  /// day that still has raw readings under the saved `signal_priority` orders.
  /// Saving an order never calls this. Returns how many days were rebuilt.
  Future<int> rebuildHistoryWithPriority() async {
    await _waitForDerivation();
    reanalyzing = true;
    notifyListeners();
    try {
      final days = (await LocalDb.decodedRecTsMaxByDay()).keys.toSet();
      final result =
          await _derive.rebuildHistoryWithPriority(_profile, days: days);
      final error = _derive.snapshot()['last_error'];
      if (error != null) throw StateError('$error');
      await _deriveCoordinator.publishNow();
      return (result['days'] as List).length;
    } finally {
      reanalyzing = false;
      notifyListeners();
    }
  }

  Future<void> _waitForDerivation({Duration limit = const Duration(minutes: 10)}) async {
    final deadline = DateTime.now().add(limit);
    while (_derive.running || reanalyzing) {
      if (DateTime.now().isAfter(deadline)) throw SyncFailureError(SyncFailure.calculationStuck);
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
  }

  /// Commits an editor plan, then wakes the durable runner for what it queued.
  Future<SleepEditorOutcome> saveSleepEditor(SleepEditorPlan plan) async {
    if (repo == null) {
      return const SleepRefused(SleepRefusalReason.unsupportedSource);
    }
    final outcome = await repo!.saveSleepEditor(plan);
    if (outcome is SleepSaved) {
      unawaited(sleepEditRunner.start().catchError((Object e) => _log('[sleep edit] $e')));
      notifyListeners();
    }
    return outcome;
  }

  Future<SleepOperationResult> recalculateSleep(String day) =>
      sleepOperations.mutate(day, () => SleepEditStore.recalculate(day));

  Future<SleepOperationResult> setSleepOverride(String date, DateTime onset, DateTime offset,
      {String source = 'manual', bool useSchedule = false}) {
    if (source != 'manual') {
      return _setConfirmedSleep(date, onset, offset, source);
    }
    return sleepOperations.setOverride(date, onset, offset, useSchedule: useSchedule).then((result) async {
      if (useSchedule) unawaited(_refreshHighFreqWakeWindow());
      return result;
    });
  }

  Future<SleepOperationResult> _setConfirmedSleep(String date, DateTime onset,
      DateTime offset, String source) => sleepOperations.mutate(date, () async {
    if (!offset.isAfter(onset)) throw ArgumentError('Wake time must follow sleep onset');
    await _writeMain(date,onset.millisecondsSinceEpoch~/1000,offset.millisecondsSinceEpoch~/1000,confirm:true);
  });

  Future<void> _writeMain(String day,int start,int end,{bool confirm=false}) async {
    final db=await LocalDb.instance;
    await db.transaction((tx) async {
      final read=await SleepBlockStore.read(tx,day);
      final main=read.entries.where((e)=>e.kind==SleepBlockKind.main).firstOrNull;
      final command=confirm?ConfirmMain(day,start,end):main==null?AddMain(day,start,end):SetIntervals(main.ref,start,end);
      requireSleepSaved(await SleepBlockStore.apply(await SleepBlockStore.plan(tx,day,[command]),tx:tx));
    });
  }

  @visibleForTesting
  SleepCoordinator debugSleepCoordinator({
    required Future<void> Function(String, int, int) persist,
    required Future<Map<String, Object?>> Function(String) derive,
    required Future<void> Function(Map<String, Object?>) saveSchedule,
  }) => SleepCoordinator(persist: persist, derive: derive, saveSchedule: saveSchedule);

  /// Confirm the HR-led fallback's proposal for [date] (Approach 2): accept the
  /// window it already computed, promoting 'auto_fallback' → 'confirmed' so the
  /// prompt stops showing. Reads the current window from the derived day.
  Future<SleepOperationResult> confirmSleep(String date) async {
    if (repo == null) return const SleepOperationResult(success: false, error: 'Sleep data is unavailable.');
    final sleep = await repo!.getDaySleep(date);
    final onset = (sleep['onset_ts'] as num?)?.toInt();
    final offset = (sleep['wake_ts'] as num?)?.toInt();
    if (onset == null || offset == null || offset <= onset) {
      return const SleepOperationResult(success: false, error: 'No detected sleep window to confirm.');
    }
    return _setConfirmedSleep(date, DateTime.fromMillisecondsSinceEpoch(onset * 1000),
      DateTime.fromMillisecondsSinceEpoch(offset * 1000), 'confirmed');
  }

  /// Reject a day's detected main sleep entirely — "this was not sleep at
  /// all", the missing counterpart to [confirmSleep] (naps already have this
  /// via `sleep_nap` source='rejected'; main-sleep sessions didn't — edge#248).
  /// Same table, same force-re-derive; `source: 'rejected'` tells
  /// `calendarDaysHeavy` (substrate.dart) to skip staging this window rather than
  /// force it, so the day re-derives with no main sleep at all. Reversible
  /// the same way as any other override: [clearSleepOverride].
  Future<SleepOperationResult> rejectSleep(String date) async {
    if (repo == null) return const SleepOperationResult(success: false, error: 'Sleep data is unavailable.');
    return sleepOperations.mutate(date,() async {
      final db=await LocalDb.instance;
      await db.transaction((tx) async {
        final read=await SleepBlockStore.read(tx,date);
        final main=read.entries.where((e)=>e.kind==SleepBlockKind.main).firstOrNull;
        requireSleepSaved(await SleepBlockStore.apply(await SleepBlockStore.plan(tx,date,
          [RemoveBlock(main?.ref??NoDetectionMainRef(date))]),tx:tx));
      });
    });
  }

  Future<SleepOperationResult> clearSleepOverride(String date) => sleepOperations.mutate(date,() async {
    final db=await LocalDb.instance;
    await db.transaction((tx) async {
      requireSleepSaved(await SleepBlockStore.apply(await SleepBlockStore.plan(tx,date,[ClearMain(date)]),tx:tx));
    });
  });

  /// Force-derive after a sleep-override change so the affected day restages from
  /// the user's window (the engine force-includes override days even if locked).
  Future<void> _reanalyzeForOverride() async {
    await _waitForDerivation();
    reanalyzing = true;
    notifyListeners();
    final pass = _deriveCoordinator.beginPass(PassOrigin.userEdit);
    try {
      await _derive.run(_profile, force: true, onScope: pass.scope, onDayDone: (d, i, t) async => pass.day(d, i, t));
      await _deriveCoordinator.publishNow();
      // The day_result rows just changed — without this no RevisionReload screen
      // re-reads, so an override/nap edit only showed up after a restart.
    } catch (e) {
      _log('[derive] sleep-override re-derive failed: $e');
      rethrow;
    } finally {
      pass.end();
      reanalyzing = false;
      notifyListeners();
    }
  }

  /// Replaces the engine's activity-review refresh. Tests only.
  @visibleForTesting
  Future<bool> Function(Profile profile)? debugRefreshActivityReviews;

  // The activity-review retry chain. Owned here: the merged DeriveCoordinator
  // has no review hooks, so the host keeps the backoff state and the resume
  // reset ([openSession]).
  Timer? _activityReviewRetry;
  int _activityReviewAttempts = 0;

  /// Apply the durable activity-review jobs (accepted/edited/discarded naps
  /// and workouts) and rebuild the cross-day rollup from them.
  Future<void> refreshActivityReviews({bool retry = false}) async {
    // Backgrounded retries would run the cross-day rollup the derive
    // scheduler defers; the resume hook picks the durable jobs back up.
    if (_disposed || (retry && _background)) return;
    _activityReviewRetry?.cancel();
    if (!retry) {
      _activityReviewAttempts = 0;
      bumpInsights();
    }
    try {
      if (await (debugRefreshActivityReviews?.call(_profile) ??
          _derive.refreshActivityReviews(_profile))) {
        _activityReviewAttempts = 0;
        bumpInsights();
        return;
      }
    } catch (e) {
      _log('[activity-review] refresh deferred: $e');
    }
    // A long derive holds the engine; back off 2s → 30s instead of polling,
    // and stop after a few minutes so a rollup that keeps failing is left to
    // the next resume or review change rather than looping all day.
    if (!_disposed && !_background && _activityReviewAttempts < 10) {
      final delay = Duration(
          seconds: math.min(30, 2 << math.min(_activityReviewAttempts, 4)));
      _activityReviewAttempts++;
      _activityReviewRetry =
          Timer(delay, () => unawaited(refreshActivityReviews(retry: true)));
    }
  }

  Future<void> reanalyzeForNapEdit() => sleepEditRunner.start(restart:true);

  Future<List<Map<String, dynamic>>> dataHistoryDays() =>
      LocalDb.dataHistoryDays();

  Future<int> dataFileBytes() => LocalDb.databaseFileBytes();

  Future<String> exportDaysDb(Set<String> dayIds) =>
      LocalDb.exportDaysDb(dayIds);

  Future<int> deleteDays(Set<String> dayIds) async {
    // Drafts and queued choices for these days go FIRST (and their generation
    // advances), so a plan an open route still holds is refused even if its
    // days are recreated: deletion cannot be undone by a stale Save.
    MomentReviewService.shared.clearDayDrafts(dayIds);
    // A pass holding pre-delete input must finish before its days are removed.
    final deleted = await DerivationEngine.whileIdle(
      () => LocalDb.deleteDays(dayIds),
    );
    if (deleted > 0) await _deriveCoordinator.publishNow();
    lastSynced = await LocalDb.latestSample();
    // Deleting days is a durable write like any other, so the screens holding a
    // cached read have to be told. `notifyListeners()` alone leaves a
    // RevisionReload screen showing days that are gone until some unrelated
    // bump or a restart — and this is the one write where the stale copy is of
    // data the user explicitly asked to destroy.
    notifyListeners();
    return deleted;
  }

  /// Debounced "new data stored" callback from the engine (continuous listening has
  /// no discrete sync end). The engine already coalesced the burst; we run a single
  /// LIGHT derive over the affected day(s).
  ///
  /// This is also THE reliable place to refresh `_lastRecTs` (the "last data"
  /// freshness banner reads it). `SyncController._runSyncBurst`'s own before/after frontier
  /// check can race the async commit — HISTORY_END's commit+ACK sometimes
  /// lands just after `engine.runSync()` already returned, so that
  /// checkpoint-based refresh can miss a burst entirely. This callback fires
  /// on EVERY successful persist path (foreground burst, background/headless
  /// drain, live-triggered store) after the write is durable, so it can't
  /// race it.
  void _onDataStored() {
    // Synchronously, before the async read below: this is the moment records
    // became durable, and it is the only path that sees every commit.
    _markSyncActivity();
    unawaited(() async {
      final recTsHw = await LocalDb.getRecordFrontier();
      if (recTsHw != null && recTsHw > (_lastRecTs ?? 0)) {
        _lastRecTs = recTsHw;
      }
      notifyListeners();
      _deriveScheduler.markStoredData();
      // Durable input can change sleep/alarm reminders. Refresh their shared
      // inputs without making the history-commit callback wait.
      unawaited(_ensureRemindersScheduled());
    }());
  }

  // Live (foreground / kept-alive) event path: persist every event, then let the
  // gesture dispatcher act on it. Headless drain (background_sync) persists only —
  // it must never replay an old tap as a live action.
  void _onLiveEvent(StrapEvent e) {
    if (_resetting || _replacingBand) return; // candidate is not confirmed yet
    unawaited(
      LocalDb.insertStrapEvent(e).catchError(
        (Object err) => _log('[event] persist failed: $err'),
      ),
    );
    // The engine's callbacks outlive this object: nothing past the persist runs
    // for an event that arrives after dispose.
    if (_disposed) return;
    // M3: gesture dispatch and the alarm handler stay unscoped — neither is
    // device-scoped in M3's scope, and a double-tap on either band should
    // still run its actions.
    // The alarm-slot probe's own alarm events are evidence for it, never for
    // the real alarm: a fired probe alarm here would be read as the wearer's
    // alarm being spent and wipe it.
    alarmSlotProbe.onBandEvent(e);
    terminationProbe.onBandEvent(e);
    if (!alarmSlotProbe.swallowsEvent(e) &&
        !terminationProbe.swallowsEvent(e)) {
      _handleAlarmEvent(e.eventId, e.tsEpoch,
          hex: e.hex, bodyVerified: e.profile == proto.BandProfile.gen4);
    }
    // handle() never throws; the outcomes are logged per action by the
    // dispatcher. They also decide the acknowledgement buzz, which goes through
    // alertDispatcher (live-only, short deadline) and never straight to the
    // engine.
    // The Device lab's IMU recorder sees the tap first: an armed one takes it
    // (and the dispatcher, told by its hold, runs nothing).
    try {
      _imuLab?.onBandEvent(e);
    } catch (err) {
      // A lab tool must never stop the tap reaching the dispatcher.
      _log('[imu-lab] tap handling failed: $err');
    }
    // While Natural Wake is repeating, a double tap is the wearer's dismissal:
    // it stops the repeat (stamped for [_latestBandDoubleTap]) and is consumed,
    // so it does not also run their configured tap actions. Outside a repeat
    // nothing changes. No acknowledgement buzz: it would play over the stop.
    //
    // The main alarm's snooze comes FIRST: once the native alarm has fired and
    // stopped, its dismiss window and re-alarm own the double taps whatever the
    // Natural repeat flag still says (the repeat only notices T between awaited
    // deliveries, so the flag can outlive T).
    final snooze = _snooze;
    if (e.eventId == proto.EventId.doubleTap &&
        snooze != null &&
        _snoozeOn &&
        snooze.consumesDoubleTaps) {
      // The tap's time and liveness are measured in PHONE time (ClockRef).
      final tap = _snoozeTapTime(e);
      if (!tap.live) {
        // A tap replayed from the band's flash is history, never a dismissal;
        // the gesture path below drops it as it always has.
        _log('[snooze] a replayed double tap does not count.');
      } else if (!_noteSnoozeTap(e.identity)) {
        _log('[snooze] the same double tap delivered again: counted once.');
        hardwareProbes.onBandEvent(e);
        haptics.onBandEvent(e);
        return;
      } else {
        _log('[snooze] band double tap: counted toward the dismissal.');
        snooze.onBandDoubleTap(tap.at, identity: e.identity).catchError(
            (Object err) => _log('[snooze] counting a double tap failed: $err'));
        hardwareProbes.onBandEvent(e);
        haptics.onBandEvent(e);
        return;
      }
    }
    if (e.eventId == proto.EventId.doubleTap && _naturalRepeating()) {
      _bandDoubleTapAt = DateTime.now();
      _log('[wake] band double tap during Natural Wake: dismissing the repeat.');
      hardwareProbes.onBandEvent(e);
      haptics.onBandEvent(e);
      return;
    }
    final handled = _gestures.handle(e);
    hardwareProbes.onBandEvent(e);
    // The band's "ended" event releases the next compiled command and the
    // next queued job; a late one (the band delivers old events in bursts)
    // must not.
    haptics.onBandEvent(e);
    // An action that finished after dispose, or a cue load that did, must not
    // buzz the band for a tap whose owner is gone: checked on resuming, after
    // the load and again inside the deferred band delivery.
    unawaited(handled.then((outcomes) async {
      if (_disposed) return;
      deviceLab.addEntry(DeviceLabEntry.fromEvent(e, outcomes: outcomes));
      if (haptics.profile != null) {
        await _gestures.loadCues();
        if (_disposed) return;
      }
      // The ack is the haptic of a gesture whose action already ran, so it is
      // an already-started gesture haptic: it always plays (never rejected for
      // the window), is never late, and is not counted past the command limit.
      await haptics.asGesture(
          'ack:${e.identity}:${e.receivedAt.microsecondsSinceEpoch}',
          started: true,
          () => haptics.asLabWork(() => ackTap(alertDispatcher, e, outcomes,
              bandDelivery: haptics.profile == null
                  ? null
                  : () async {
                      if (_disposed) return BuzzDelivery.rejected;
                      return gestureCues.confirm();
                    })));
    }));
  }

  /// Why start-up failed, or null if it did not. Drives [AppRoute.failed].
  ///
  /// The message is whatever actually threw, verbatim. It is not translated
  /// into a friendlier guess: if the app does not know why it could not start,
  /// it says what it does know rather than inventing a cause.
  String? initError;

  /// The database had to be rebuilt on this launch — see [LocalDb.lastRebuild].
  /// Non-null means the old file is parked on disk and only what
  /// `salvaged` lists came back. The user has to be TOLD; a rebuild the user
  /// never hears about is indistinguishable from data quietly vanishing.
  DbRebuild? get dbRebuild => LocalDb.lastRebuild;

  bool _retryingInit = false;

  /// Run start-up again after [AppRoute.failed]. Every step in [_initSteps] is
  /// idempotent (prefs/DB reads, and `openSession` is guarded by `busy`), so a
  /// retry that partially succeeded before simply redoes it.
  Future<void> retryInit() async {
    if (initialized || _retryingInit) return;
    _retryingInit = true;
    initError = null;
    notifyListeners(); // back to the spinner while this runs
    try {
      await _init();
    } finally {
      _retryingInit = false;
    }
  }

  /// [_initSteps], with the guard that turns a start-up failure into a state
  /// the app can be in and get out of.
  ///
  /// This is fired UNAWAITED from the constructor, so before the guard any
  /// throw — a corrupt prefs blob, a DB read, the derive scheduler's job
  /// recovery — became an unhandled async error that skipped `initialized =
  /// true` and reached nothing but Crashlytics. The user got `AppRoute.loading`
  /// forever: a bare spinner with no timeout, no message and no retry, on every
  /// single launch. `main.dart` already wraps every OTHER start-up step exactly
  /// like this.
  Future<void> _init() async {
    NotificationCenter.instance.dispatcher = alertDispatcher;
    unawaited(_initSnooze());
    try {
      await _initSteps();
    } catch (e, st) {
      _log('[init] FAILED: $e');
      TelemetryService.instance.recordNonFatal(e, st, reason: 'app_init_failed');
      // A throw AFTER `initialized` is a late, non-fatal step (the background
      // BLE arm at the tail) — the shell is already usable, so it must not
      // throw the user onto an error screen.
      if (!initialized) {
        initError = '$e';
        notifyListeners();
      }
    }
  }

  Future<void> _initSteps() async {
    paired = await PairedDevice.load();
    final pairedSerial = paired?.serial;
    pairedIsMaverick = pairedSerial != null &&
        await _ecgGuard.isRememberedMaverick(pairedSerial);
    ecgKeepWaveform = (await SharedPreferences.getInstance())
            .getBool(_kEcgKeepWaveform) ??
        false;
    await loadExpectedSleepSchedule();
    await refreshSensors();
    await _loadProfile();
    await _refreshNightlyRhr();
    // Wearable flags (rule R6): the workout sensors admitted in sessions, and
    // a flag or active-wearable change re-derives the days it moves.
    await refreshSessionSensorSources();
    onWearableDaysChanged = rederiveDays;
    // A wearable's sync queues the derive of every pending day it banked.
    BandHost.onWearableStored = () => _deriveScheduler
        .requestHeavy(reason: 'wearable_sync', storedData: true);
    // A scale's newest weighing becomes the profile's weight: after each
    // session, and now for one a background pass took.
    SessionLink.onSessionDone = _AdoptSessionWeighing(this);
    // In the background: its re-derive must not hold the shell's launch.
    unawaited(adoptWeighing().catchError(
        (Object e) => debugPrint('[AppState] adoptWeighing failed: $e')));
    unawaited(ActivityStore(await LocalDb.instance).migrateLegacy().catchError((Object e) => _log('[activity migration] $e')));
    unawaited(sleepEditRunner.start(restart: true).catchError((Object e) => _log('[sleep edit restart] $e')));
    await _deriveScheduler.init();
    // After the scheduler: the power hold re-arms it on release. A failure here
    // leaves the calm default (balanced, nothing held) and must not fail init.
    try {
      _applyCalcPowerMode();
      await _deriveCoordinator.attachPower();
    } catch (e) {
      _log('[init] power mode not applied: $e');
    }
    // Headless wakes don't roll up; openSession picks pending reviews up.
    if (!_background) unawaited(refreshActivityReviews());
    lastSynced = await LocalDb.latestSample();
    // The true data-edge frontier is the `rec_ts_hw` sync cursor, NOT
    // lastDecodedRecTs() (MAX(rec_ts) FROM decoded_onehz). decoded_onehz only
    // gets a row when a record decodes to the FULL 1 Hz shape (R24-family);
    // historical R10 "lite" records (hr-only, no accel/optical) decode fine
    // but land in `samples` instead — so on an R10-lite-heavy backlog,
    // decoded_onehz's max freezes while the strap is genuinely, successfully
    // syncing, and "last data" reads as stuck/stale. `rec_ts_hw` advances for
    // every record commitSyncBatch durably persists, decoded_onehz-eligible
    // or not, so it's the honest frontier (same one RecordGate/backfill
    // policies already trust).
    _lastRecTs =
        await LocalDb.getRecordFrontier() ?? lastSynced?.tsEpoch;
    await LocalDb.refreshComputeFreshness();
    final alarmPrefs = await SharedPreferences.getInstance();
    _savedAlarm = persistedAlarmEpoch(alarmPrefs, paired?.remoteId);
    _smartWakeFiredForEpoch = alarmPrefs.getInt('smart_wake_fired_epoch');
    final firedSec = alarmPrefs.getInt('alarm_fired_at');
    if (firedSec != null) {
      _alarmFiredAt = DateTime.fromMillisecondsSinceEpoch(firedSec * 1000);
    }
    _syncQuietWindow(); // a restart inside the window: the alarm is known now
    // Seed the confirmation machine from what the last session (foreground OR
    // headless — background_sync.dart writes the same two keys) actually
    // learned, so a relaunch doesn't forget a confirmed headless arm and
    // wrongly read it as unconfirmed, nor trust an arm that never confirmed.
    if (_savedAlarm != null) {
      _seedAlarmFromPrefs(_savedAlarm!, alarmPrefs);
      // Resume the not-confirmed alert a killed process was still holding.
      final saved = _savedAlarm!;
      final resume = alarmLatchAlertResumeDelay(
          alarmPrefs.getStringList('alarm_latch_alert'),
          savedEpoch: saved,
          confirmed: _alarm.confirmed,
          nowMs: DateTime.now().millisecondsSinceEpoch);
      if (resume != null) {
        _alarmGraceTimer = Timer(resume, () {
          if (!_disposed) unawaited(_notifyAlarmLatchFailed(saved));
        });
      }
    }
    await _loadAlarmSchedule();
    await _seedAlarmScheduleFromLegacyIfNeeded();
    // Band-gesture mapping: load the saved action + query native capabilities so the
    // settings UI knows what this platform supports. Best-effort, non-blocking.
    unawaited(gestureSettings.bootstrap());
    // Notification relay (Android only; inert + invisible elsewhere). Best-effort.
    unawaited(notificationRelay.bootstrap());
    // DB integrity check — see _checkSchemaHealth doc. Best-effort, non-blocking.
    unawaited(_checkSchemaHealth());
    // Rehydrate/finalize any workout left `status='live'` by a killed previous
    // run (issue: "can't stop workout, only delete"). Best-effort, non-blocking.
    unawaited(_workout.reconcileOrphanedLiveWorkout());
    // An import the process died in keeps sync shut until its resume finishes
    // (below). Read BEFORE any session opens, so the first connect cannot drain.
    await ImportGate.probe();
    initialized = true;
    notifyListeners();
    // An import the process was killed in resumes here and is never silent
    // (D38). Off the critical path; the copy runs in SQLite, not on this isolate.
    await loadImportReentry();
    unawaited(resumeUnfinishedImport());
    // Companion (anonymous telemetry + health-data contribution) — best-effort,
    // OFF the critical path so it can never block/break boot. Guarded internally.
    unawaited(_initCompanion());
    // arm the water-reminder strap buzz (timers don't persist)
    unawaited(armWaterReminder());
    // App status (OTA pointer + admin alert banner) — best-effort, non-blocking.
    unawaited(_loadVersionLabel());
    releaseChecks.addListener(notifyListeners);
    // Only Android checks on its own; elsewhere the screen explains.
    if (Platform.isAndroid) unawaited(releaseChecks.ensure());
    // Register the recurring wall-clock nudges as real OS-scheduled notifications
    // (wind-down, weekly recap) so they fire even when the app is closed.
    if (isPaired) unawaited(_ensureRemindersScheduled());
    // SECOND FRAMED BAND (iOS 18+): the ASK picker must run with NO
    // CBCentralManager alive in the process. This is the only such moment —
    // `main()`'s two flutter_blue_plus calls (setOptions/setLogLevel) return
    // before the plugin's lazy central init, and the block below is the first
    // start-up code that creates one. DO NOT move this later, and do not add a
    // radio call above it.
    if (Prefs.getBool(Prefs.kAskAddPendingKey, false)) {
      await _provisionAdditionalAccessory();
    }
    if (isPaired) {
      if (_background) {
        await _sync.startBackgroundSession();
      } else {
        openSession();
      }
    }
    unawaited(_checkPendingTaskerBuzz());
  }

  // Single-flight guard for _checkPendingTaskerBuzz — it's now invoked both
  // from _init() and from every "became connected" transition
  // (_onEngineState), so an overlapping call (e.g. a connect landing while
  // the _init()-triggered call is still in its bounded wait) must no-op
  // rather than race a second concurrent buzz/clear.
  bool _taskerBuzzCheckInFlight = false;

  Future<void> _checkPendingTaskerBuzz() async {
    if (!Platform.isAndroid || _taskerBuzzCheckInFlight) return;
    _taskerBuzzCheckInFlight = true;
    try {
      final pending = await TaskerBridge.peekPendingBuzz();
      if (pending == null) return;
      if (!pending.isFresh(DateTime.now())) {
        _log('[tasker] dropping stale pending buzz (pattern=${pending.pattern}, '
            'requestedAtMs=${pending.requestedAtMs})');
        await TaskerBridge.clearPendingBuzz();
        return;
      }
      // Same bounded reconnect grace as main. A fresh request remains queued
      // after timeout; the connection transition retries it. Never replace its
      // source time with now or discard a timestamped request as legacy.
      for (var i = 0; i < 40 && !engine.isConnected; i++) {
        if (_disposed || ResetGate.active || !Prefs.taskerConnectionOn) return;
        await Future<void>.delayed(const Duration(milliseconds: 500));
      }
      if (!engine.isConnected || _disposed || ResetGate.active ||
          !Prefs.taskerConnectionOn) { return; }
      if (!pending.isFresh(DateTime.now())) {
        _log('[tasker] pending buzz went stale waiting for a connection');
        await TaskerBridge.clearPendingBuzz();
        return;
      }
      await _dispatchBandAlert('tasker', pattern: pending.pattern);
      await TaskerBridge.clearPendingBuzz();
    } finally {
      _taskerBuzzCheckInFlight = false;
    }
  }

  /// One-shot: release the restore central, show the ASK picker for an additional
  /// accessory, re-create the restore central around the new band, and re-arm the
  /// primary. The flag is cleared in `finally` — a cancelled or failed picker must
  /// not re-open the sheet on every launch forever.
  ///
  /// NOT surfaced from any UI in M4 (see devices.dart's addFramedBand) — this is
  /// plumbing + its test only, since no second framed band exists to provision
  /// against yet.
  Future<void> _provisionAdditionalAccessory() async {
    try {
      if (!await AccessorySetup.isSupported()) return;
      // NOT disarm(): that clears the persisted band list too, and a process death
      // between here and `provisioned` below would leave the primary with no
      // restore key and no error anywhere. See ios_ble_restore.releaseCentralForPicker.
      await IosBleRestore.releaseCentralForPicker();
      final remoteId = await AccessorySetup.showPicker(addAnother: true);
      // Recreates the restore central and appends to the band list.
      await IosBleRestore.provisioned(remoteId);
      // Arm policy is unchanged: the PRIMARY is what gets background restore.
      // The new band is provisioned and connectable in the foreground.
      final p = paired;
      if (p != null) await IosBleRestore.arm(p.remoteId);
      // NO FAMILY CLAIM. `AccessorySetup.showPicker` offers both the WHOOP 4.0
      // and the WHOOP 5.0/MG display items and hands back only an
      // `ASAccessory.bluetoothIdentifier` — nothing here knows which one the
      // user chose. Stamping `gen4` filed a WHOOP 5 under gen4's decode
      // constants; a null `adapter_id` is the honest answer until discovery
      // reads the service and says. That also means no `HrsLink.mintDeviceId`
      // call is possible yet (its prefix IS the family), so the row keeps a
      // provisional id.
      await LocalDb.upsertDevice(
        id: 'whoop:$remoteId',
        remoteId: remoteId,
      );
    } catch (e) {
      debugPrint('[ask] additional accessory not provisioned: $e');
      // The restore central is gone at this point if the picker threw after the
      // release. Put it back for the primary, or overnight sync silently stops.
      final p = paired;
      if (p != null) await IosBleRestore.provisioned(p.remoteId);
    } finally {
      Prefs.setBool(Prefs.kAskAddPendingKey, false);
    }
  }

  bool _remindersDeferred = false;

  /// (Re)register standing scheduled reminders per the user's prefs. Idempotent;
  /// safe to call repeatedly (cancels + re-schedules). Best-effort.
  late final CoalescingRunner _reminderRunner =
      CoalescingRunner(_ReminderScheduleWork(this));
  Future<void> _ensureRemindersScheduled() => _reminderRunner.run();

  Future<void> _scheduleRemindersOnce() async {
    if (_disposed) return;
    // Scheduling reads the database for its inputs; an import has it to itself.
    // Run once when the import ends.
    if (ImportFocus.active.value) {
      if (!_remindersDeferred) {
        _remindersDeferred = true;
        void again() {
          if (ImportFocus.active.value) return;
          ImportFocus.active.removeListener(again);
          _remindersDeferred = false;
          unawaited(_ensureRemindersScheduled());
        }

        ImportFocus.active.addListener(again);
      }
      return;
    }
    try {
      final prefs = await NotificationPrefs.load();
      // ONE crossday read feeds every schedule that hangs off the rollup:
      // the Sleep Coach bedtime (check-in, wind-down, nightly sweep) AND the
      // weekly lookback's finding. Two separate baseline reads were how this
      // used to be written; the second one is also where the weekly finding
      // silently never got computed at all.
      final cd = await _readCrossdaySummary();
      final meds = await _medScheduleToday(prefs);
      await NotificationCenter.instance.scheduleStandingReminders(
        prefs,
        bedtimeMinOfDay: cd.bedtimeMin,
        weeklyFinding: prefs.remindersEnabled
            ? NotificationCenter.weeklyLookbackFinding(cd.recent)
            : null,
        checkInDoneToday: await _checkInDoneToday(),
        medDefs: meds.defs,
        medDosesToday: meds.doses,
        armedTonight: _alarmArmedTonight,
        expectedTonight: scheduleExpectsAlarmTonight(
          fillDefaultAlarmSchedule([for (final r in await LocalDb.alarmScheduleRows()) AlarmScheduleEntry.fromRow(r)]), DateTime.now()),
      );
      // The strap-buzz half of the medication reminder, off the SAME schedule
      // read the OS dose slots above were armed from — one read feeds both
      // surfaces. Three answers, matching the scheduler's own rule: the
      // switch OFF is an explicit choice and CLEARS the armed buzzes (a timer
      // left standing would buzz for doses the user has muted); a real
      // (possibly empty) schedule re-arms from it; only a FAILED read while
      // enabled preserves, because cancelling would disarm doses that are
      // still real.
      if (!prefs.medsEnabled) {
        _medBuzzer.configure(slotInstants: const []);
      } else if (meds.defs != null) {
        final instants = <DateTime>[];
        for (final s in NotificationCenter.medPromptSlots(
            prefs, meds.defs!, meds.doses)) {
          final at = NotificationCenter.medSlotInstant(s);
          if (at != null) instants.add(at);
        }
        _medBuzzer.configure(slotInstants: instants);
      }
      // AI slots. The nightly sweep is armed only when today actually produced
      // a finding — see [_sweepHeadlineNow], which is also where the body of
      // that notification comes from.
      final ai = await AiPrefs.load();
      await NotificationCenter.instance.scheduleAiReminders(
        prefs,
        ai,
        aiConfigured: coachConfig?.hasKey ?? false,
        bedtimeMinOfDay: cd.bedtimeMin,
        journalDoneToday: BriefingStore.journalDoneToday(),
        sweepHeadline: await _sweepHeadlineNow(),
      );
      // Morning reminders for a running N-of-1 experiment (cleared when none).
      await ExperimentReminders.refresh(prefs);
    } catch (e) {
      _log('[notify] schedule reminders skipped: $e');
    }
  }

  /// Everything the reminder scheduler needs from the crossday rollup, in ONE
  /// read: the Sleep Coach's recommended bedtime (local
  /// minutes past midnight, or null when not yet learned) and the per-day
  /// `recent[]` rows the weekly lookback's finding summarizes. Read in one
  /// place because three schedules hang off it — check-in, wind-down, nightly
  /// sweep, weekly lookback — and a second copy of this parse is a second
  /// thing to get wrong.
  Future<
      ({double? bedtimeMin,
      List<Map<String, dynamic>> recent})> _readCrossdaySummary() async {
    try {
      final cd = await LocalDb.baseline('crossday');
      final m = cd?['payload_json'];
      if (m is! String) {
        return (bedtimeMin: null, recent: const <Map<String, dynamic>>[]);
      }
      final j = jsonDecode(m);
      if (j is! Map) {
        return (bedtimeMin: null, recent: const <Map<String, dynamic>>[]);
      }
      final coach = (j['sleep_coach'] as Map?)?.cast<String, dynamic>();
      final bt = coach?['bedtime'];
      final v = bt is Map ? bt['value'] : null;
      final bedtime =
          (v is Map ? (v['bedtime_min_of_day'] as num?) : null)?.toDouble();
      // Same rows `DerivationEngine._runNotifications` consumes for the daily
      // exception — {date, rhr, unsettled, illness, anomaly, temp}.
      final rawRecent = j['recent'];
      final recent = <Map<String, dynamic>>[
        if (rawRecent is List)
          for (final r in rawRecent)
            if (r is Map) r.cast<String, dynamic>(),
      ];
      return (bedtimeMin: bedtime, recent: recent);
    } catch (_) {
      // No rollup → no learned bedtime and an empty week: every consumer
      // has its own honest silence for that.
      return (bedtimeMin: null, recent: const <Map<String, dynamic>>[]);
    }
  }

  /// Whether today's self-report is already written — the check-in prompt's
  /// "do not ask for something already logged" gate.
  ///
  /// NOT `BriefingStore.journalDoneToday()`, which reads a flag that
  /// `markJournalDone` would set and nothing anywhere calls: it is false for
  /// every user on every day. The journal rows are the truth.
  /// NULL, NOT FALSE, when the journal could not be read. The scheduler reads
  /// `false` as "today is known to be unanswered" and arms the prompt on it —
  /// so a transient read failure asked a user who had already written their
  /// rating how their day was. Null is the answer it already has a branch for:
  /// leave the check-in exactly as it is and let the next pass decide.
  Future<bool?> _checkInDoneToday() async {
    try {
      return NotificationCenter.checkInDone(
          await LocalDb.journalMetricsForDay(todayLabel()));
    } catch (_) {
      return null;
    }
  }

  /// The medication schedule + today's recorded doses. Two indexed reads, only
  /// on the path that will use them.
  ///
  /// NULL `defs` means UNREAD — the switch is off, or the read threw — and is
  /// not the same answer as an empty list, which means "this user has no
  /// medications". The scheduler cancels the armed doses on the second and
  /// preserves them on the first; returning `[]` for a failed read handed it
  /// the wrong one of those.
  Future<({List<MedDef>? defs, Map<String, Map<int, Map<String, Object?>>> doses})>
      _medScheduleToday(NotificationPrefs prefs) async {
    const empty = <String, Map<int, Map<String, Object?>>>{};
    if (!prefs.medsEnabled) return (defs: null, doses: empty);
    try {
      final db = await LocalDb.instance;
      return (
        defs: await MedDb.defs(db),
        doses: await MedDb.dosesForDay(db, todayLabel()),
      );
    } catch (_) {
      return (defs: null, doses: empty);
    }
  }

  /// The Sleep Coach bedtime the reminders are timed from (minutes after
  /// midnight), or null before one is learned. Read-only; the alarms hub uses it
  /// to show the check-in time the scheduler will really use.
  Future<double?> reminderBedtimeMin() async => (await _readCrossdaySummary()).bedtimeMin;

  String? _sweepHeadline;
  String _sweepDay = '';
  int _lastSweepScanMs = 0;

  /// Today's strongest sweep finding, or null when nothing stands out — which
  /// is most days, and is the answer that keeps tonight's notification silent.
  ///
  /// Pure-Dart and offline: no model is involved in DECIDING there is something
  /// to say, only in phrasing it afterwards. Not run before midday (the day is
  /// not in yet) and at most hourly, because this sits on the foreground
  /// cadence path and it is seven trend queries.
  Future<String?> _sweepHeadlineNow({DateTime? now}) async {
    final r = repo;
    final at = now ?? DateTime.now();
    final day = todayLabel(at);
    if (day != _sweepDay) {
      _sweepDay = day;
      _sweepHeadline = null;
      _lastSweepScanMs = 0;
    }
    if (r == null || at.hour < 12) return null;
    if (_lastSweepScanMs != 0 &&
        at.millisecondsSinceEpoch - _lastSweepScanMs < 60 * 60 * 1000) {
      return _sweepHeadline;
    }
    _lastSweepScanMs = at.millisecondsSinceEpoch;
    try {
      // Composed without a BuildContext, so the older-calculation note takes
      // its language the way every such notification does: the wearer's
      // override, else the OS, else English.
      final strings = await LocaleController.currentStrings();
      _sweepHeadline = sweepHeadline(
          sweepFindings(await collectSweepSeries(r, at)),
          olderNote: strings.olderVersionSweepFinding);
    } catch (e) {
      _log('[ai] sweep scan skipped: $e');
    }
    return _sweepHeadline;
  }

  @visibleForTesting
  Future<String?> debugSweepHeadlineNow({DateTime? now}) =>
      _sweepHeadlineNow(now: now);

  @visibleForTesting
  void debugLog(String line) => _log(line);

  void _log(String line) {
    debugPrint('[OpenStrap] $line');
    // Everything AppState logs was always persisted (the old sync log), so it
    // still is, developer mode or not; developer mode adds the headless detail.
    DevLog.write(line, always: true);
    logLines.insert(0, line);
    if (logLines.length > 200) logLines.removeLast();
  }

  /// `LocalDb.schemaHealth()` (real `PRAGMA integrity_check` + schema
  /// presence check) was previously fully implemented but never called
  /// anywhere in the app — corruption or schema drift could accumulate
  /// silently forever with nothing to notice it. Wired here: once at
  /// startup, and at most once per [_schemaHealthCheckInterval] thereafter
  /// via the existing foreground cadence (runCadenceChecks) so it doesn't
  /// need its own timer infrastructure. Best-effort, never blocks boot.
  static const Duration _schemaHealthCheckInterval = Duration(hours: 24);
  DateTime? _lastSchemaHealthCheckAt;

  Future<void> _checkSchemaHealth({bool force = false}) async {
    final last = _lastSchemaHealthCheckAt;
    if (!force &&
        last != null &&
        DateTime.now().difference(last) < _schemaHealthCheckInterval) {
      return;
    }
    _lastSchemaHealthCheckAt = DateTime.now();
    try {
      // The result is LOGGED, not stored: the field that used to hold it had
      // no reader, and a failing integrity check needs a human looking at the
      // log, not a widget nobody built.
      final health = await LocalDb.schemaHealth();
      if (health['ok'] != true) {
        _log('[db] schemaHealth FAILED: $health');
      }
    } catch (e) {
      _log('[db] schemaHealth check skipped: $e');
    }
  }

  /// Say that the DURABLE data changed, so every screen reading it re-reads.
  ///
  /// Public because the writers are not all in here: the log-workout sheet
  /// writes a session, and an import writes days, sessions and journal rows.
  /// `notifyListeners` is NOT that signal — it also ticks at ~1 Hz with live
  /// HR, so screens listen to this instead and re-read only when something
  /// actually landed.
  void bumpInsights() => _deriveCoordinator.bumpInsights();

  /// Called when the app goes to the background. The connection is kept up (iOS
  /// keeps an app alive in the background only while it holds a subscribed BLE
  /// link); see [SyncController.pauseForBackground] for the whole reasoning.
  Future<void> pauseForBackground() {
    // Memory only: every one of these rebuilds from the database or a full
    // recompute, so nothing a screen or a derive shows can change.
    _derive.trimForBackground();
    BundleStore.shared.invalidateAll();
    return _sync.pauseForBackground();
  }

  // ── live HR / IMU ownership (#287) ──────────────────────────────────────────
  //
  // The owner set, the developer feed and the live-HR view count live in
  // [LiveStreamController] (policy notes there); AppState delegates.

  /// A feature session (workout, breathing, ECG capture) is running — the
  /// "nothing else in flight" bar the one-off VACUUM waits for. ECG matters
  /// here specifically: a VACUUM takes an exclusive DB lock and rewrites the
  /// whole file, and an ECG capture in progress is actively writing captured
  /// packets — the two must never overlap.
  bool get _liveSessionActive =>
      (activeWorkout != null && !workoutStopPending) ||
      breathingActive ||
      breathingWindowOpen ||
      (_ecg?.isCapturing ?? false);

  /// A screen that displays the live heart rate is on screen: own the HR
  /// stream while it is. Pair with [releaseLiveHrView] in `dispose`.
  void retainLiveHrView() => _live.retainLiveHrView();

  void releaseLiveHrView() => _live.releaseLiveHrView();

  void setMovementSamplingWindow(bool active) =>
      _live.setMovementSamplingWindow(active);

  /// The developer live feed is on for [deviceId] (the band only).
  bool isLiveFeedOn(String deviceId) => _live.isLiveFeedOn(deviceId);

  Future<void> startLiveFeed(String deviceId) => _live.startLiveFeed(deviceId);

  Future<void> stopLiveFeed(String deviceId) => _live.stopLiveFeed(deviceId);

  /// An owner input changed: let the engine converge (see
  /// [LiveStreamController.nudge]).
  void _nudgeLive() => _live.nudge();

  // Historical singles only now (live frames go through _onLiveFrame and are
  // never persisted). Just write the raw record (+ optional decoded sample).
  Future<void> _onRecord(Sample? sample, RawRecord raw) async {
    if (_resetting || _replacingBand) return; // candidate is not the primary yet
    final ts = raw.recTs ?? sample?.tsEpoch;
    // AFTER the write, and gated on the write SAYING it wrote. `_lastRecTs` is
    // the DATA EDGE — what is banked — and it only ever moves forward, so
    // advancing it first meant a failed insert advertised a record the
    // database does not hold, for the rest of the process. Now surfaced on
    // Home ("Synced through …"), where claiming data we do not have is the one
    // thing the line must not do. `insertRecord` returns false rather than
    // throwing if it ever stops committing; today it can only return true or
    // throw, and reading the result costs nothing to keep that honest.
    final inserted = await LocalDb.insertRecord(raw, sample, processingOrigin: ProcessingOrigin.recentSync);
    if (inserted && ts != null && ts > 0 && ts > (_lastRecTs ?? 0)) {
      _lastRecTs = ts;
    }
  }

  // Ephemeral live high-rate frame (0x28/0x2B/0x33) — NOT persisted. The
  // breathing session taps the RR-bearing frames (0x28 compact HR, 0x2B R10)
  // into its in-memory buffer. Cheap-bounded; cleared at each session start.
  void _onLiveFrame(int pt, String hex, int? recTs) {
    // NOTE: deliberately do NOT advance _lastRecTs from live frames. Live frames
    // (0x28/0x2B/0x33) are ephemeral and NEVER persisted, and they carry the
    // CURRENT wall-clock time — so bumping _lastRecTs here pinned the "last data"
    // label to "now" while the app was connected, hiding whether the overnight
    // HISTORICAL backlog had actually synced. "Last data" must reflect the newest
    // STORED record (the data edge), which only _onRecord advances.
    // `breathingWindowOpen` is the quiet window either side of the
    // paced block — the same buffer, held open across the pacing's own start
    // and stop so a "before" and an "after" exist at all.
    // A 0x2B envelope also carries gen5 Maverick's rev-21 100 Hz IMU record
    // (byte[1] != 10) — realtimeRr already yields no beats from it, but it
    // should not occupy the breathing R-R buffer at all (edge#286).
    final isRrBearing = pt == 0x28 || (pt == 0x2B && _isR10Record(hex));
    if (isRrBearing) _live.bufferLiveRr(hex);
    if (isRrBearing) _breathing.tapFrame(hex);
    final sixAxis = pt == 0x2B
        ? _live.decodeAndFanoutImu(
            packetType: pt,
            hex: hex,
            deviceId: _liveImuDeviceId,
            connectionGeneration: engine.linkGeneration,
            includeAccel: !_imuStreamSeen,
          )
        : null;
    // LIVE STEP COUNTER. Gen4: dedicated 0x33 IMU (~10 frames/s × 10 samples)
    // is preferred; full R10 (0x2B) is only a fallback when 0x33 isn't flowing.
    // Gen5 live IMU is the 0x2B six-axis packet the adapter decoded above.
    // Once gen4 0x33 is seen we ignore 0x2B for pedometer input to avoid
    // double-counting the same motion from two stream formats.
    if (pt == 0x33) {
      _imuStreamSeen = true;
      final f = _safeFrameAccel(hex);
      if (f != null) {
        _live.bufferLiveImu(f);
        _ingestLiveMags(f);
        _trackCoverage(recTs);
      }
    } else if (pt == 0x2B && !_imuStreamSeen) {
      // Gen5 Maverick live IMU is 0x2B (100 Hz planar), not top-level 0x33.
      // A frame the six-axis adapter rejected (a short gen4 R10 has accel but
      // no gyro block) still feeds accel consumers exactly as it did before.
      final f = sixAxis == null
          ? _safeFrameAccel(hex)
          : (sixAxis.feedsAccelConsumers ? sixAxis.toAccelFrame() : null);
      if (f != null) {
        if (sixAxis == null) _live.bufferLiveImu(f);
        _ingestLiveMags(f);
        _trackCoverage(recTs);
      }
    }
    _live.bufferLiveExtras(pt, hex);
  }

  /// True iff a live inner packet's record-type byte ([1]) is 10 (R10, the
  /// only R-R-bearing record a 0x2B envelope carries).
  bool _isR10Record(String hex) {
    if (hex.length < 4) return false;
    try {
      return int.parse(hex.substring(2, 4), radix: 16) == 10;
    } catch (_) {
      return false;
    }
  }

  proto.ImuFrame? _safeFrameAccel(String hex) {
    try {
      // The dedicated accel-only 0x33 path, and the fallback for a 0x2B frame
      // the six-axis adapter did not accept. Full 0x2B packets are decoded
      // once by ImuPacketAdapter above.
      return proto.frameAccel(hex);
    } catch (_) {
      return null;
    }
  }

  // ── live pedometer (foreground 100 Hz R10 accel) ────────────────────────────
  // Real step counting via the LOCKED AN-2554 pedometer (analytics `pedometer`),
  // the same algorithm + ×1.11 gain the backend calibrated on a 100-step walk.
  // AN-2554's gain was calibrated on PER-MINUTE contiguous signals, so we count
  // in 60 s chunks: each full minute is committed into `_committedRaw`, and the
  // still-filling partial minute is re-counted each frame for a live readout.
  // AN-2554's CONFIRM=8 regularity gate reads 0 at rest (rejects fidgeting).
  final List<double> _magMin = []; // current minute's magnitude signal
  int _committedRaw = 0; // raw (pre-gain) steps from completed minutes
  bool _imuStreamSeen = false; // prefer the 0x33 IMU stream once it appears
  static const int _minuteSamples = 6000; // 60 s @ 100 Hz — calibration chunk
  int _lastWalkMs = 0; // last time steps were accumulated
  int _lastProneMs = 0; // last time the wrist was in a flat/typing posture
  int _lastLiveUiNotifyMs = 0;
  // The band's record timestamp on the FIRST live frame of this session — the
  // ANCHOR, and only the anchor. It keeps every span this session banks in the
  // same base as `decoded_onehz.rec_ts` (what `coverageWindowsOverlapping`
  // compares against). It is never a duration: in practice every live frame of
  // a session repeats the same `recTs`, so its own extent is 0. Duration comes
  // from what we ingested — see [_bandTsAt].
  //
  // The session-END record timestamp used to be tracked alongside it, for the
  // hull [deriveLiveCoverageWindow] built. Nothing reads a hull any more.
  int? _liveCoverStartTs;
  int? _liveFirstIngestMs; // phone clock at the first ingested live frame
  int? _liveLastIngestMs; // …and at the last one
  void _trackCoverage(int? recTs) {
    if (recTs == null || recTs <= 0) return;
    _liveCoverStartTs ??= recTs;
  }

  /// The spans of THIS session in which the pedometer actually counted — what
  /// gets banked, one `live_coverage` row each. See [GaitRuns]: a session hull
  /// says "a live link was up", which is not a step measurement and is not
  /// something a source ladder can rank.
  final GaitRuns _gaitRuns = GaitRuns();

  /// Map a phone-clock instant onto the BAND's record-time base, the base
  /// `live_coverage` rows live in.
  ///
  /// Same rule [deriveLiveCoverageWindow] uses: the band's first record
  /// timestamp is the ANCHOR (it places the session on the band's timeline),
  /// the phone clock supplies the DURATION (the band repeats one record
  /// timestamp for a whole live session, so it cannot). Null before anything
  /// has been ingested — there is no session to place.
  int? _bandTsAt(int nowMs) {
    final first = _liveFirstIngestMs;
    if (first == null) return null;
    final band = _liveCoverStartTs;
    final anchor = (band != null && band > 0) ? band : first ~/ 1000;
    return anchor + (nowMs - first) ~/ 1000;
  }

  /// Record one completed pedometer chunk — [samples] of signal that finished
  /// arriving at [endMs] (phone clock) and produced [rawSteps].
  void _addGaitChunk(int endMs, int samples, int rawSteps) {
    if (rawSteps <= 0 || samples <= 0) return;
    final endTs = _bandTsAt(endMs);
    final floorTs = _bandTsAt(_liveFirstIngestMs ?? endMs);
    if (endTs == null || floorTs == null) return;
    _gaitRunsGeneration ??= ResetGate.generation;
    _gaitRuns.addChunk(
      endTs: endTs,
      // The chunk covers the time it SAMPLED, not the wall time it took to
      // dribble in over a flaky link — see live_step_runs.dart.
      seconds: (samples / kLiveSampleRateHz).round(),
      rawSteps: rawSteps,
      floorTs: floorTs,
    );
  }

  /// Steps counted on the live 100 Hz stream this connected session (real,
  /// gain-applied). Used for cadence calibration. 0 when not streaming.
  ///
  /// The still-filling partial minute is dropped once the stream has been
  /// MEASURED below [kMinLiveSampleRateHz] — a count off a stream that slow is
  /// 60-90% short, so it is absent rather than wrong.
  ///
  /// ponytail: the rate used here is the last COMPLETED chunk's, so the first
  /// minute of a too-slow session can still show a live readout before the
  /// first measurement lands. It is never banked (the commit path measures its
  /// own chunk, below). Measure the partial too only if a rate that low is ever
  /// seen on real hardware.
  int get _liveRaw {
    if (_magMin.isEmpty) return _committedRaw;
    final hz = _liveHz;
    if (hz != null && hz < kMinLiveSampleRateHz) return _committedRaw;
    return _committedRaw + ana.pedometer(_magMin);
  }

  // ── the two safety gates on this tier — see live_step_runs.dart ────────────
  /// Phone-clock instant the current chunk's first sample arrived AFTER, i.e.
  /// the previous frame's arrival. The span from here to the frame that
  /// completes the chunk is exactly the wall time those samples took.
  int? _chunkStartMs;

  /// Measured samples/second of the last completed chunk. Null until one
  /// completes — nothing has been measured yet.
  double? _liveHz;
  bool _liveHzLogged = false;

  /// Set when the last completed chunk was refused for running under the floor.
  bool _liveTooSlow = false;

  /// Why the strap contributed no steps right now, or null when it did.
  ///
  /// Never a number and never a zero: both gates make a window ABSENT, and this
  /// is the sentence that says which one did it. A workout screen or a per-day
  /// source view reads this instead of drawing a bare dash.
  String? get liveStepsAbsentReason {
    final t = activeWorkout?.type;
    if (t != null && !isGaitStepType(t)) {
      return 'The strap counts steps only while you are on foot, '
             'because a wrist reads arm rhythm as strides. '
             'Your phone counts these minutes.';
    }
    if (_liveTooSlow) {
      final hz = _liveHz;
      final rate = hz == null
          ? ''
          : ' (${hz.toStringAsFixed(0)} Hz, needs '
              '${kMinLiveSampleRateHz.toStringAsFixed(0)})';
      return 'The strap sent motion too slowly to count steps$rate.';
    }
    return null;
  }

  // The session-total getter that used to feed persistence is gone with the
  // session-hull row it wrote. What persists is per-run now ([_bankGaitRuns]),
  // and the gain is applied there; a second, session-level application was
  // exactly the silent x1.23 this path should not be able to express.

  // The per-workout step state (raw base, saw-samples latch, per-minute steps
  // for cadence) is owned by [WorkoutController]; the pedometer below reaches
  // it through three narrow calls.

  /// Steps for the active workout, or NULL when nothing gait-capable was ever
  /// measured for it (issue #183).
  int? get workoutStepsMeasured => _workout.workoutStepsMeasured;

  /// Whether the sensors are still recording a stopped workout's tail.
  @visibleForTesting
  bool get strapTailRunning => _workout.strapTailRunning;

  /// How long a stopped workout's sensors stay armed; a test shortens it.
  @visibleForTesting
  Duration get strapTailFor => _workout.strapTailFor;
  @visibleForTesting
  set strapTailFor(Duration d) => _workout.strapTailFor = d;

  /// Asks for the derive that reads a banked tail.
  @visibleForTesting
  void Function() get onStrapTailBanked => _workout.onStrapTailBanked;
  @visibleForTesting
  set onStrapTailBanked(void Function() f) => _workout.onStrapTailBanked = f;

  void _ingestLiveMags(proto.ImuFrame f) =>
      _ingestLiveMagsAt(f, DateTime.now().millisecondsSinceEpoch);

  // `nowMs` is passed in (rather than read here) so the coverage bookkeeping
  // this method feeds is drivable from a test without a fake clock.
  void _ingestLiveMagsAt(proto.ImuFrame f, int nowMs) {
    final mags = f.mags;
    if (mags.isEmpty) return;
    // `e` is this frame's 1 Hz-equivalent ENMO (mean |a| − 1 g), read below by
    // the stillness nudge and the posture check. Computed for EVERY frame:
    // those two are about wear and movement, not about steps, so neither gate
    // below may switch them off. It no longer feeds a cadence calibration —
    // that was deleted along with the 1 Hz step estimator that was its only
    // consumer (kAlgoVersion v55).
    var magSum = 0.0;
    for (final m in mags) {
      magSum += m;
    }
    final e = (magSum / mags.length) - 1.0;

    // GATE 1 — gait activities only. See kGaitStepTypeKeys. No active session
    // is countable (passive wear is the case the ladder was built for); a
    // session that is not locomotion on foot is not.
    final w = activeWorkout;
    if (w == null || isGaitStepType(w.type)) {
      // Survives `_resetLivePedometer()` — see
      // [WorkoutController.noteWorkoutSample].
      if (w != null) _workout.noteWorkoutSample(nowMs);
      // The chunk's clock starts at the PREVIOUS frame's arrival (this one is
      // when its samples landed), so the span measured at commit is exactly the
      // wall time this chunk's samples took. `_liveLastIngestMs` is still the
      // previous frame here — it is advanced below.
      _chunkStartMs ??= _liveLastIngestMs ?? nowMs;
      // Append this frame's |a|(g) samples (gravity INCLUDED — AN-2554's
      // dynamic threshold rides the ~1 g baseline).
      _magMin.addAll(mags);
    } else if (_magMin.isNotEmpty) {
      // Drop the partial minute rather than splice non-gait signal onto gait
      // signal and count the seam. Up to 60 s of real walking is lost at the
      // moment a non-gait session starts; absent beats a fabricated seam, and
      // the pedometer re-seeds `dynVal` from each chunk's own mean anyway.
      _magMin.clear();
      _chunkStartMs = null;
    }
    // Phone-clock extent of the ingested stream — the only observation that
    // reports how long this session actually ran (the band's record timestamp
    // typically repeats). Used as a DURATION only; see [_bandTsAt].
    _liveFirstIngestMs ??= nowMs;
    if (_liveLastIngestMs == null || nowMs > _liveLastIngestMs!) {
      _liveLastIngestMs = nowMs;
    }
    // Any real movement pushes the "Time to move" nudge back out. 0.02 g over
    // baseline is clearly dynamic movement, not resting jitter. (The posture
    // nudge is the sibling below, and keys off `_lastWalkMs` instead.)
    if (e > 0.02) {
      unawaited(_rescheduleStillnessNudge(nowMs));
    }

    // Feature 3: Live Posture Tracking (detect desk-job pronation)
    // Only trust orientation when not highly dynamic (e < 0.05).
    if (e.abs() < 0.05 && f.ys != null && f.zs != null && f.ys!.isNotEmpty) {
      final my = f.ys!.reduce((a, b) => a + b) / f.ys!.length;
      final mz = f.zs!.reduce((a, b) => a + b) / f.zs!.length;
      final rollDeg = math.atan2(my, mz) * 180.0 / math.pi;
      if (rollDeg.abs() > 135) {
        _lastProneMs = nowMs; // flat wrist / typing posture
      }
    }

    // Commit each completed minute into the raw total (matches the gain's
    // per-minute calibration), then keep counting the next partial minute.
    var committedThisTick = false;
    while (_magMin.length >= _minuteSamples) {
      final minute = _magMin.sublist(0, _minuteSamples);
      _magMin.removeRange(0, _minuteSamples);
      // GATE 2 — the MEASURED rate of the samples in this chunk, not
      // kLiveSampleRateHz. See achievedSampleRateHz / kMinLiveSampleRateHz.
      final hz = achievedSampleRateHz(_minuteSamples, _chunkStartMs, nowMs);
      _chunkStartMs = nowMs;
      if (hz != null) {
        _liveHz = hz;
        if (!_liveHzLogged) {
          _liveHzLogged = true;
          // The number STEPS_ALGO §5 says is documented nowhere. Once per
          // connected session, so it finally gets recorded somewhere.
          _log(
            '[steps] live IMU measured ${hz.toStringAsFixed(1)} Hz '
            '(floor ${kMinLiveSampleRateHz.toStringAsFixed(0)} Hz)',
          );
        }
      }
      _liveTooSlow = hz == null || hz < kMinLiveSampleRateHz;
      if (_liveTooSlow) {
        // ABSENT, never zero: nothing committed, nothing banked, no minute
        // handed to sessionCadenceSpm. `liveStepsAbsentReason` says why.
        continue;
      }
      final before = _committedRaw;
      final minuteSteps = ana.pedometer(minute);
      _committedRaw += minuteSteps;
      if (_committedRaw > before) _lastWalkMs = nowMs;
      // A counting minute is a COVERED minute; a silent one is not, and does
      // not extend the run in progress. This is what keeps a 20-minute walk
      // inside a ten-hour connected session from claiming ten hours.
      _addGaitChunk(nowMs, _minuteSamples, minuteSteps);
      // A completed chunk is exactly 60 s, so its count is a steps-per-minute
      // reading — session cadence is a summary of these, not a second decode.
      // Workout-scoped: gen4's R10 is live-only, so there is no 24/7 cadence.
      _workout.addWorkoutMinuteSteps(minuteSteps);
      committedThisTick = true;
    }
    // Checkpoint once a minute (only on an actual commit, not every frame) so
    // a killed process doesn't lose the whole session — only whatever hasn't
    // completed a minute yet. See _recoverOrphanedLiveSession.
    if (committedThisTick) unawaited(_checkpointLiveSession());
    if (nowMs - _lastLiveUiNotifyMs >= 1000) {
      _lastLiveUiNotifyMs = nowMs;
      notifyListeners(); // live readout re-counts the partial minute on read
    }
  }

  /// Reset the live step counter for a fresh connected session.
  ///
  /// This zeroes the connection-lifetime raw counter (`_liveRaw`). If a
  /// workout is active, its raw base was snapshotted from a *previous*
  /// (now-stale) `_liveRaw` value — left untouched, `workoutStepsMeasured` would
  /// compute a negative delta on the next BLE disconnect/reconnect blip,
  /// clamp to 0, and visibly reset the walk's step count instead of counting
  /// monotonically. Rebase it here so the already-accrued workout steps
  /// carry through the reset.
  void _resetLivePedometer() {
    _workout.rebaseWorkoutSteps();
    _magMin.clear();
    _committedRaw = 0;
    _lastLiveUiNotifyMs = 0;
    _imuStreamSeen = false;
    // The measured rate is a property of THIS link — a reconnect must re-measure
    // rather than carry a verdict (or a "too slow" note) across the gap.
    _chunkStartMs = null;
    _liveHz = null;
    _liveHzLogged = false;
    _liveTooSlow = false;
    _liveCoverStartTs = null;
    _liveFirstIngestMs = null;
    _liveLastIngestMs = null;
    _gaitRuns.clear();
    _gaitRunsGeneration = null;
  }

  /// End-of-session: bank the REAL 100 Hz step spans into `live_coverage`.
  ///
  /// ONE ROW PER GAIT RUN, not one per session. The single row this replaces
  /// spanned the whole connected hull, so it claimed the still hours between
  /// two walks as measured coverage — see live_step_runs.dart for the
  /// measurement off the owner's own export that killed it.
  ///
  /// No cadence calibration any more — its only consumer was the deleted 1 Hz
  /// `dailyStepEstimate` (see kAlgoVersion v55).
  Future<void> _finalizeLivePedometer() async {
    // The still-filling partial minute is real signal that was about to be
    // discarded: count it over the time it actually sampled — but only if that
    // time says it arrived fast enough to count (GATE 2). The tail has its own
    // measurable span, so it is measured on its own rather than inheriting the
    // last chunk's rate.
    final tailHz = achievedSampleRateHz(
      _magMin.length,
      _chunkStartMs,
      _liveLastIngestMs,
    );
    if (_magMin.isNotEmpty &&
        _liveLastIngestMs != null &&
        tailHz != null &&
        tailHz >= kMinLiveSampleRateHz) {
      _addGaitChunk(_liveLastIngestMs!, _magMin.length, ana.pedometer(_magMin));
    }
    final runs = _gaitRuns.runs;
    // Collected under this generation, not the one current now (see
    // [_gaitRunsGeneration]). Nothing collected: nothing to bank either way.
    final resetGeneration = _gaitRunsGeneration ?? ResetGate.generation;
    _resetLivePedometer();
    // CLAIM(orphan-checkpoint-preserved): no live runs means nothing was banked;
    // retain a killed session's checkpoint for recovery after the next connect.
    if (runs.isEmpty) return;
    try {
      await _bankGaitRuns(runs, resetGeneration: resetGeneration);
    } catch (_) {
      // Reset cancelled this session; disconnect finalization is unawaited.
      if (!ResetGate.changedSince(resetGeneration)) rethrow;
      return;
    }
    if (ResetGate.changedSince(resetGeneration)) return;
    // The session ended cleanly and is now durably recorded — the checkpoint
    // that would otherwise let a killed-process session recover is no longer
    // needed.
    await _clearLiveSessionCheckpoint();
  }

  /// Persist [runs] as `live_coverage` rows under the STRAP source.
  ///
  /// `ana.StepParams.gain` is applied HERE and nowhere else on the persistence
  /// path — the runs carry the raw count exactly as `pedometer()` returns it,
  /// and this is the daily-sum layer `calcSteps` documents as the gain's home.
  /// Applying it at both ends shipped a silent x1.23.
  Future<void> _bankGaitRuns(List<LiveStepRun> runs, {int? resetGeneration}) async {
    final generation = resetGeneration ?? ResetGate.generation;
    if (runs.isEmpty || ResetGate.changedSince(generation)) return;
    final calibration = await _liveStepCalibrationRuns();
    // The same credited count is checkpointed below; recovery banks it verbatim.
    final rows = <({int startTs, int endTs, int steps, String day})>[];
    for (final run in runs) {
      final steps = creditedStepsForRun(
        rawSteps: run.rawSteps,
        seconds: run.seconds,
        runs: calibration,
        fallbackGain: ana.StepParams.gain,
      );
      if (steps <= 0) continue;
      rows.add((
        startTs: run.startTs,
        endTs: run.endTs,
        steps: steps,
        day: dayLabelOf(DateTime.fromMillisecondsSinceEpoch(run.startTs * 1000)),
      ));
    }
    await LocalDb.addLiveCoverageRuns(rows,
        source: kStepSourceStrap, resetGeneration: generation);
  }

  // Whatever accrued via _committedRaw/_magMin between minute-commits is
  // in-memory ONLY — if the OS kills the app (backgrounded walk, phone
  // reboot) mid-session, none of it was ever going to reach
  // _finalizeLivePedometer, so it just vanished with no trace and no
  // fallback (the 1 Hz estimator only backfills minutes a coverage row
  // says are UNCOVERED). Checkpoint the committed total once a minute so
  // the next session start can recover it instead of losing it outright.
  static const String _kLiveSessionCheckpoint = 'live_session_checkpoint';

  Future<void> _checkpointLiveSession() async {
    if (_gaitRuns.isEmpty) return;
    // The runs were collected under THEIR generation, not the one current now:
    // a reset that began or finished since must not have its deleted steps
    // written back (and recovered after the next connect). Refused up front
    // and again after the reads below.
    final resetGeneration = _gaitRunsGeneration ?? ResetGate.generation;
    if (ResetGate.changedSince(resetGeneration)) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final calibration = await _liveStepCalibrationRuns();
      if (ResetGate.changedSince(resetGeneration)) return;
      await prefs.setString(
        _kLiveSessionCheckpoint,
        // Runs are stored gain-applied, i.e. exactly the numbers
        // [_bankGaitRuns] would have written — recovery banks them verbatim, so
        // this path has one gain application too. Rewritten whole each minute
        // (the open run keeps growing), never appended to.
        jsonEncode({
          'runs': [
            for (final r in _gaitRuns.runs)
              [
                r.startTs,
                r.endTs,
                // The SAME single application as [_bankGaitRuns], because
                // recovery banks these numbers verbatim. A second formula here
                // would be a second application of the gain.
                creditedStepsForRun(
                  rawSteps: r.rawSteps,
                  seconds: r.seconds,
                  runs: calibration,
                  fallbackGain: ana.StepParams.gain,
                ),
              ],
          ],
        }),
      );
    } catch (e) {
      _log('[steps] checkpoint skipped: $e');
    }
  }

  Future<void> _clearLiveSessionCheckpoint() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_kLiveSessionCheckpoint);
    } catch (_) {
      // best-effort
    }
  }

  /// Recover a checkpoint left behind by a session that never reached
  /// [_finalizeLivePedometer] (the process was killed, not a clean
  /// disconnect) — folds the committed steps into `live_coverage` just like
  /// a normal session end, so a killed background walk doesn't just vanish.
  /// Call this BEFORE starting a fresh session ([_resetLivePedometer]).
  /// Single-flight: two entry points can now call this (openSession's full
  /// connect and the background cold-launch branch). Interleaving them would
  /// let both read the checkpoint before either removed it, and
  /// `live_coverage` is an append-only SUM with no window uniqueness — the
  /// duplicate would silently inflate the day's real steps.
  Future<void>? _orphanRecovery;

  Future<void> _recoverOrphanedLiveSession() =>
      _orphanRecovery ??= _recoverOrphanedLiveSessionOnce().whenComplete(() {
        _orphanRecovery = null;
      });

  Future<void> _recoverOrphanedLiveSessionOnce() async {
    final resetGeneration = ResetGate.generation;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_kLiveSessionCheckpoint);
      if (raw == null || raw.isEmpty) return;
      // Durable-FIRST, like everywhere else in this codebase (commit-before-ACK
      // is the same rule): the checkpoint is only dropped once its steps are
      // banked, so a kill anywhere in here re-runs the recovery rather than
      // losing the bout. Replay is safe because of the coverage-window check
      // below and because this method is single-flight. The one exception is a
      // checkpoint that can never be recovered — dropped immediately so it
      // can't be retried on every single connect forever.
      Future<void> drop() => prefs.remove(_kLiveSessionCheckpoint);
      final m = jsonDecode(raw);
      if (m is! Map) return await drop();
      // `runs` is the current shape. A checkpoint written by the PREVIOUS build
      // carries a single session-hull window instead; it is recovered as one
      // run, through the derivation that wrote it, so an in-flight walk is not
      // lost to the upgrade.
      final spans = <List<int>>[];
      final storedRuns = m['runs'];
      if (storedRuns is List) {
        for (final r in storedRuns) {
          if (r is! List || r.length < 3) continue;
          final s = (r[0] as num).toInt();
          final e = (r[1] as num).toInt();
          final n = (r[2] as num).toInt();
          if (n > 0 && e > s) spans.add([s, e, n]);
        }
      } else {
        final steps = (m['steps'] as num?)?.toInt() ?? 0;
        final startTs = (m['cover_start_ts'] as num?)?.toInt();
        final endTs = (m['cover_end_ts'] as num?)?.toInt();
        if (steps > 0 && startTs != null && endTs != null && endTs > startTs) {
          final window = deriveLiveCoverageWindow(
            steps: steps,
            samples100Hz: (m['samples'] as num?)?.toInt() ?? 0,
            bandStartTs: startTs,
            bandEndTs: endTs,
            firstIngestMs: (m['first_ingest_ms'] as num?)?.toInt(),
            lastIngestMs: (m['last_ingest_ms'] as num?)?.toInt(),
          );
          if (window != null) spans.add([window.startTs, window.endTs, steps]);
        }
      }
      if (spans.isEmpty) return await drop();
      var recovered = 0;
      for (final s in spans) {
        // The clean-shutdown path writes coverage BEFORE clearing the
        // checkpoint, so a kill in that gap leaves a checkpoint whose runs are
        // already banked — and `live_coverage` has no uniqueness on the window,
        // so replaying it would silently inflate the day. Skip what is already
        // recorded.
        if (await LocalDb.hasLiveCoverageWindow(s[0], s[1])) continue;
        final day = dayLabelOf(
          DateTime.fromMillisecondsSinceEpoch(s[0] * 1000),
        );
        await LocalDb.addLiveCoverage(
          s[0],
          s[1],
          s[2],
          day,
          source: kStepSourceStrap,
          resetGeneration: resetGeneration,
        );
        recovered += s[2];
      }
      await drop();
      if (recovered == 0) {
        _log('[steps] orphan checkpoint already banked — not re-adding');
      } else {
        _log('[steps] recovered $recovered orphaned step(s) '
            'from a killed session');
      }
    } catch (e) {
      _log('[steps] orphan recovery skipped: $e');
    }
  }

  /// "Charge it now or lose tonight" — the one battery warning that is about
  /// DATA rather than about the battery.
  ///
  /// A band that dies at 03:00 costs the whole night: no nocturnal HRV, no
  /// stages, no recovery score in the morning, and a hole in the rolling
  /// baselines that quietly degrades baseline-relative metrics for days. The
  /// band has been reporting battery every few minutes and we have been
  /// persisting it all along, so the drain rate needed to see this coming was
  /// already on disk.
  ///
  /// Deliberately conservative. It fires only in the evening run-up to bedtime
  /// (while there is still time to act), only when the projection actually
  /// lands under the reserve, and never on an abstention — an unknown rate must
  /// stay silent, because the user can always read the battery number
  /// themselves and a false "you're fine" is worse than no message at all.
  Future<void> _maybeWarnOvernightBattery() async {
    try {
      final now = DateTime.now();
      final last = _lastBatteryForecastAt;
      if (last != null && now.difference(last) < const Duration(minutes: 15)) {
        return;
      }
      // Clock-only pre-gate: this runs off _onEngineState, which fires ~1 Hz
      // during live HR — and the 15-min stamp above is (deliberately) written
      // only once the evening-window check passes, so outside the window every
      // tick fell through to the prefs load below. One check per wall-clock
      // minute is plenty; the first tick of a minute still runs the full path,
      // so the first evening forecast is delayed by <1 min at most.
      final gateMin = now.hour * 60 + now.minute;
      if (gateMin == _lastForecastGateMin) return;
      _lastForecastGateMin = gateMin;

      final prefs = await NotificationPrefs.load();
      final nowMin = now.hour * 60 + now.minute;
      if (!BatteryForecaster.inEveningWindow(nowMin, prefs.quietStartMin)) {
        return;
      }
      // Stamped only once the cheap checks have PASSED, so the throttle governs
      // the expensive work (a few hundred rows off `band_battery`) rather than
      // the clock check. Stamping earlier meant a tick that arrived just before
      // the evening window opened would push the first real forecast back by up
      // to another 15 minutes for no reason.
      _lastBatteryForecastAt = now;

      final rows = await LocalDb.recentBandBatterySamples(limit: 400);
      final samples = <BatterySample>[
        for (final r in rows)
          if (r['battery_pct'] != null && r['ts'] != null)
            BatterySample(
              tsSec: (r['ts'] as num).toInt(),
              pct: (r['battery_pct'] as num).toDouble(),
              charging: (r['charging'] as num?)?.toInt() == 1,
            ),
      ];

      const forecaster = BatteryForecaster();
      final wakeAt = BatteryForecaster.nextWakeTime(now, prefs.quietEndMin);
      final f = forecaster.forecast(samples: samples, now: now, wakeAt: wakeAt);
      if (!forecaster.willNotSurvive(f)) return;

      final day = todayLabel(now);
      await NotificationCenter.instance.emit(
        NotificationEvent(
          dedupeKey: '$day:battery_overnight',
          category: NotifCategory.device,
          title: 'Charge your strap before bed',
          body: BatteryForecaster.describe(f, wakeAt: wakeAt),
          date: day,
          route: '/profile',
        ),
        // This runs off the BLE state pipeline, which is headless on both
        // platforms — the same reason DeviceAlerts' sink passes false. An OS
        // authorization prompt with no foreground scene to show it in is a
        // prompt the user never sees and cannot answer.
        allowPermissionPrompt: false,
      );
    } catch (e) {
      // A forecast is a nicety; it must never take down the state update that
      // carries the actual band data.
      _log('[battery-forecast] skipped: $e');
    }
  }

  /// The last readings the live stream delivered, newest last.
  ///
  /// Lives here rather than in the widget that draws it: `lib/ui2` is
  /// presentation, and a `Timer.periodic` inside a card is both a design-system
  /// violation (see the ungated-Duration rule) and a trace that resets every
  /// time the screen is opened. The engine already pushes state at about 1 Hz
  /// while streaming, so appending here is the natural sampling point.
  static const int liveHrTraceMax = 90;

  /// A RECORD PER SAMPLE, not a bare bpm. Two devices streaming at once is two
  /// signals, and a flat `List<int>` drew them as one line with one headline
  /// (final-plan §5.2). The `deviceId` is what lets the card show exactly ONE
  /// device's trace — never a merge, never an average, never two traces on one
  /// card.
  ///
  /// STILL NEVER PERSISTED (invariant 1). RAM, capped at [liveHrTraceMax] PER
  /// DEVICE.
  final List<({int at, int hr, String deviceId})> _liveHrTrace = [];

  /// Last delivered stamp PER DEVICE — what the old scalar was always trying
  /// to be. Two devices reporting in the same second are two samples; one
  /// device reporting the same stamp twice is one.
  final Map<String, int> _liveHrTraceAt = {};

  /// One device's recent readings, newest last, bpm only — the shape
  /// `LiveHrCard` already draws. Null [deviceId] means [liveHrDeviceId], the
  /// device the priority order says wins.
  List<int> liveHrTrace([String? deviceId]) {
    final id = deviceId ?? liveHrDeviceId;
    if (id == null) return const [];
    return [for (final e in _liveHrTrace) if (e.deviceId == id) e.hr];
  }

  /// Bumped on every appended sample. A `select` on the trace's LENGTH stops
  /// firing the moment the buffer is full — length is pinned at
  /// [liveHrTraceMax] from then on — so a card watching length would draw the
  /// first 90 readings and then freeze while the numbers kept arriving. This is
  /// the thing that actually changes.
  int liveHrTraceRev = 0;

  /// The devices' priority order for `hr1Hz`, highest first. Loaded once and
  /// refreshed with the device rows — a `signal_priority` row changes only when
  /// the user changes it, which is the same reason `_sensors` does not poll.
  List<String> _hrPriority = const [];

  bool _isStreaming(String id) {
    final at = _liveHrTraceAt[id];
    return at != null &&
        DateTime.now().millisecondsSinceEpoch - at <= liveHrMaxAge.inMilliseconds;
  }

  /// THE DEVICE WHOSE LIVE TRACE IS SHOWN, or null when nothing is streaming.
  ///
  /// The resolver's rule — exclusive ownership — applied to the live axis. Not
  /// merged, not averaged, not interleaved. Resolved from [_hrPriority] against
  /// the in-memory dedupe map, so it costs no query and works while the app is
  /// mid-stream with no derived day in sight.
  String? get liveHrDeviceId {
    final override = _liveHrDeviceOverride;
    if (override != null && _isLive(override)) return override;
    for (final id in _hrPriority) {
      if (_isLive(id)) return id;
    }
    // No priority row for any streaming device: fall through to the physics
    // ladder, which is precedence rule 3 (final-plan §4.5). `rankSources`
    // already answers it and needs no table.
    for (final s in rankSources(liveSources(this))) {
      final id = s.isBand ? LocalDb.kPrimaryDeviceId : s.deviceId;
      if (id != null && _isLive(id)) return id;
    }
    return null;
  }

  /// Streaming, and not a workout sensor whose flag is off. Rule R6: a
  /// flag-off strap is never the live device, so it scores nothing in a
  /// workout (peak, zones, strain, calories all read [liveHr]).
  bool _isLive(String id) =>
      _isStreaming(id) &&
      !(id == _hrsTraceId &&
          !LocalDb.sessionSensorSources.contains(kBleHrs.id)) &&
      !(id == _pmdTraceId &&
          !LocalDb.sessionSensorSources.contains(kPolarPmd.id));

  /// TWO OR MORE DEVICES HAVE DELIVERED A LIVE READING INSIDE [liveHrMaxAge]
  /// — i.e. are streaming, not merely paired.
  ///
  /// Read off the in-memory dedupe map, which is the only place that knows.
  /// No query, and nothing persisted (invariant 1).
  /// A flag-off strap is not counted ([_isLive]): its pill would set an
  /// override [liveHrDeviceId] refuses, a tap that does nothing.
  bool get liveHrMultiDevice {
    if (_liveHrTraceAt.length < 2) return false;
    var live = 0;
    for (final id in _liveHrTraceAt.keys) {
      if (_isLive(id) && ++live >= 2) return true;
    }
    return false;
  }

  /// Whether the card's pill may switch to [id] ([_isLive]).
  bool liveHrSelectable(String id) => _isLive(id);

  /// The user's tap on the card's pill. Session-only and deliberately NOT
  /// persisted: it is "show me the other one for a moment", not a preference.
  /// A preference is `signal_priority`, and the way to set one is the metric
  /// screen's "Prefer this device" or the priority editor.
  String? _liveHrDeviceOverride;
  void showLiveHrFrom(String? deviceId) {
    _liveHrDeviceOverride = deviceId;
    liveHrTraceRev++; // the card watches this, not the map
    notifyListeners();
  }

  /// ONE SAMPLE PER DELIVERED READING PER DEVICE. Keyed on (device, stamp):
  /// keyed on the stamp alone, a second band reporting in the same second was
  /// dropped and which one survived depended on notification arrival order.
  ///
  /// The ONE way a reading enters the trace, whichever radio delivered it —
  /// the band's engine state or a `HrsLink` sensor's notifier. A second
  /// append path is a second dedupe rule, and the pair of them is what makes
  /// `liveHrMultiDevice` disagree with the chart. Returns true when it took
  /// the sample, i.e. when a listener has something new to draw.
  bool _appendLiveHr(String deviceId, int? hr, int? at) {
    if (hr == null || hr <= 0 || at == null || at == _liveHrTraceAt[deviceId]) {
      return false;
    }
    _liveHrTraceAt[deviceId] = at;
    _liveHrTrace.add((at: at, hr: hr, deviceId: deviceId));
    // The same reading for the Live devices graph: the band's and every paired
    // sensor's beats arrive here, so this is the one tap for the 'hr' stream.
    _live.bufferLiveHr(deviceId, at, hr);
    // The cap is PER DEVICE, so a second band cannot evict the first band's
    // trace by streaming faster.
    // ponytail: reverse scan is O(n) at n <= 90 * devices, once per
    // delivered reading (~1 Hz). A per-device ring buffer is the upgrade if
    // a device count ever makes that matter, which two bands does not.
    var n = 0;
    for (var i = _liveHrTrace.length - 1; i >= 0; i--) {
      if (_liveHrTrace[i].deviceId != deviceId) continue;
      if (++n > liveHrTraceMax) {
        _liveHrTrace.removeAt(i);
        break;
      }
    }
    liveHrTraceRev++;
    return true;
  }

  /// Forget one device's live trace. A dropped link ends a session; the next
  /// one is not a continuation of it, and splicing the two draws a line across
  /// a gap that never happened.
  bool _clearLiveHrTrace(String deviceId) {
    if (!_liveHrTraceAt.containsKey(deviceId)) return false;
    _liveHrTrace.removeWhere((e) => e.deviceId == deviceId);
    _liveHrTraceAt.remove(deviceId);
    liveHrTraceRev++;
    return true;
  }

  /// The HRS sensor whose samples are in the trace right now. Remembered
  /// because [HrsLink.disarm] drops its host BEFORE it clears the reading, so
  /// the disarm tick cannot name the device it is ending.
  String? _hrsTraceId;

  /// Same as [_hrsTraceId], for the second notify-class sensor. Both can be
  /// armed at once (`kMaxConcurrentSecondaryLinks` is 2), each keyed under
  /// its own `device_id` in `_liveHrTrace`, so one trace id each is enough —
  /// no shared state between the two listeners.
  String? _pmdTraceId;

  /// A paired heart-rate sensor's reading, into the SAME trace the band's
  /// engine state feeds.
  ///
  /// Without this the multi-device live axis is structurally dead in
  /// production: `_onEngineState` only ever runs for the primary band, so
  /// `_liveHrTraceAt` never held a second key, `liveHrMultiDevice` was always
  /// false and `liveHrDeviceId` could never name the strap that was actually
  /// measuring. NOT a second persistence path — nothing here writes; the
  /// sensor's own rows are banked by `BandHost` (invariant 1 unchanged).
  ///
  /// Oura is deliberately absent: the ring has no live link and delivers no
  /// live reading at all, so it has nothing to select between.
  void _onHrsReading() {
    if (_disposed) return;
    final r = HrsLink.instance.reading.value;
    final id = HrsLink.instance.deviceId ?? _hrsTraceId;
    if (id == null) return;
    if (r == null) {
      // Disarmed. Same rule as the band's disconnect below.
      _hrsTraceId = null;
      if (_clearLiveHrTrace(id)) notifyListeners();
      return;
    }
    // `HrsReading()` with no bpm is the armed-but-searching state, not a
    // measurement — it is never billed as one.
    _hrsTraceId = id;
    final atSec = r.atSec ?? DateTime.now().millisecondsSinceEpoch ~/ 1000;
    if (_appendLiveHr(id, r.bpm, atSec * 1000)) notifyListeners();
  }

  /// Same wiring as [_onHrsReading], for `PolarPmdLink` — a second, parallel
  /// live-reading source, not a widening of the first (see that link's own
  /// doc). Without this a Polar sensor's PPI-derived beats arm/disarm the
  /// link but never reach `liveHr`, workout zones, or the live trace.
  void _onPmdReading() {
    if (_disposed) return;
    final r = PolarPmdLink.instance.reading.value;
    final id = PolarPmdLink.instance.deviceId ?? _pmdTraceId;
    if (id == null) return;
    if (r == null) {
      _pmdTraceId = null;
      if (_clearLiveHrTrace(id)) notifyListeners();
      return;
    }
    _pmdTraceId = id;
    final atSec = r.atSec ?? DateTime.now().millisecondsSinceEpoch ~/ 1000;
    if (_appendLiveHr(id, r.bpm, atSec * 1000)) notifyListeners();
  }

  void _onEngineState(String deviceId, DeviceState s) {
    if (_resetting || _replacingBand) return;
    _appendLiveHr(deviceId, s.liveHr, s.liveHrAt);
    // Bank the name the moment the band says it, so it survives the
    // disconnect. Written through `cleanDeviceLabel` for the same reason the
    // BLE side reads through it: a garbled response must never become the
    // remembered name. Change-gated on the RAW value first (same pattern as
    // _widgetBattName below): this handler fires ~1 Hz during live HR, and
    // cleanDeviceLabel's regex work per tick is pure waste when the name
    // hasn't moved.
    // WHICH band this is, the moment the link says so — service discovery is
    // the only place it is ever known, and `_persistPaired` runs before any
    // session exists. Without this `device.adapter_id` (schema 49) is
    // structurally blank for everyone who paired once, and every per-family
    // metric abstains for a reason that is our bookkeeping, not the band's.
    // Change-gated: this handler fires ~1 Hz during live HR.
    if (s.connection != _quietSeenConnection) {
      _quietSeenConnection = s.connection;
      _syncQuietWindow(); // a link that came back inside the window
    }
    if (s.generation != null && s.generation != _lastSeenGeneration) {
      _lastSeenGeneration = s.generation;
      unawaited(LocalDb.upsertDevice(adapterId: s.generation));
    }
    if (s.strapName != _lastSeenStrapNameRaw) {
      _lastSeenStrapNameRaw = s.strapName;
      final nm = cleanDeviceLabel(s.strapName);
      if (nm != null && nm != Prefs.getString(_kStrapName, '')) {
        Prefs.setString(_kStrapName, nm);
      }
    }
    // Battery-low / charging OS notifications (edge-triggered + de-duped inside).
    _deviceAlerts.onDeviceState(
      batteryPct: s.batteryPct,
      charging: s.charging,
      chargingTs: s.chargingTs,
    );
    final roundedPct = s.batteryPct?.round();
    if (roundedPct != _storedBatteryPct ||
        s.charging != _storedBatteryCharging ||
        s.wristOn != _storedBatteryWristOn) {
      _storedBatteryPct = roundedPct;
      _storedBatteryCharging = s.charging;
      _storedBatteryWristOn = s.wristOn;
      final nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      unawaited(
        LocalDb.insertBandBatterySample(
          ts: nowSec,
          // `_onEngineState` drives the PRIMARY band's engine, so this is the
          // real originating device, not a placeholder.
          deviceId: LocalDb.kPrimaryDeviceId,
          batteryPct: roundedPct?.toDouble(),
          charging: s.charging,
          wristOn: s.wristOn,
          source: 'device_state',
        ),
      );
    }
    // A fresh battery reading is exactly when the overnight forecast is worth
    // re-running — and only then, so this costs nothing on idle ticks.
    unawaited(_maybeWarnOvernightBattery());
    // Heal a stale/garbled persisted serial: once the band reports a clean serial
    // (HELLO body, fixed offset), persist it so the disconnected display stops
    // showing any old "?*" junk left by a previous build. HEAL ONLY — see
    // [healedPairing]: this must never CREATE a pairing.
    final healed = healedPairing(paired, s.serial);
    if (healed != null) {
      paired = healed;
      unawaited(PairedDevice.save(healed.remoteId, healed.serial,
          generation: s.generation));
    }
    // Pin the discovered generation onto the pairing record (HEAL ONLY — same
    // rule as the serial above: never CREATE a pairing here). A known-device
    // reconnect skips scanning, and the official gen5 connect order differs
    // before discovery, so the next connect needs this persisted hint.
    final p = paired;
    if (p != null &&
        (s.generation == 'gen4' || s.generation == 'gen5') &&
        s.generation != p.generation) {
      paired =
          PairedDevice(p.remoteId, p.serial, generation: s.generation);
      unawaited(
          PairedDevice.save(p.remoteId, p.serial, generation: s.generation));
    }
    // WHOOP MG identity, remembered per serial so the ECG entry survives a
    // disconnect. Set only from a positive revision-1 MAVERICK hello — never
    // from the family, the name or a command's acceptance.
    final mgSerial = paired?.serial;
    if (!pairedIsMaverick && engine.isMaverick && mgSerial != null) {
      pairedIsMaverick = true;
      unawaited(_ecgGuard.rememberMaverick(mgSerial));
    }
    // Keep the lock-screen Band Battery widget current — only when it changed.
    final battPct = roundedPct ?? -1;
    if (battPct != _widgetBattPct ||
        s.charging != _widgetBattCharging ||
        s.strapName != _widgetBattName) {
      _widgetBattPct = battPct;
      _widgetBattCharging = s.charging;
      _widgetBattName = s.strapName;
      unawaited(
        WidgetService.pushBattery(
          s.batteryPct == null ? null : battPct,
          s.charging,
          s.strapName,
        ),
      );
    }
    if (_prevConn != 'disconnected' && s.connection == 'disconnected') {
      // Live stream ended → bank this bout's step window into `live_coverage`
      // and reset the counter. (No cadence calibration is involved: it was
      // removed with the 1 Hz step estimator at v55/v56.)
      unawaited(_finalizeLivePedometer());
      // A new connection is a new live-HR session: without this the trace
      // buffer spliced readings from before the drop (or from a previously
      // paired band) onto the next session's chart as one continuous line.
      // THIS device only — a second device's trace is a separate session.
      _clearLiveHrTrace(deviceId);
      _sync.onLinkDropped();
      // A band-paced breathing session ends cue-less (banked per the usual
      // 60 s rule); nothing is left to receive its cues.
      unawaited(breathPacer.onDisconnect().catchError((_) {}));
      // A lab recording on the dropped link ends with what it has.
      _imuLab?.onDisconnected();
    }
    if (_prevConn != 'connected' && s.connection == 'connected') {
      // A Tasker BUZZ_STRAP that arrived while disconnected/dead only gets a
      // bounded wait inside _checkPendingTaskerBuzz (called from _init()) —
      // if that timed out before this connection landed, nothing else was
      // going to retry it before a full process restart (see PR #89 review).
      // Re-check on every fresh "became connected" transition instead; the
      // method no-ops instantly if nothing's pending, and is single-flight
      // guarded against overlapping with its own in-progress wait.
      unawaited(_checkPendingTaskerBuzz());
    }
    _prevConn = s.connection;
    notifyListeners();
  }

  // ── pairing (LOCAL only) ────────────────────────────────────────────────────
  /// [remoteId] / [generation]: only the band the user chose ([BleEngine.scan]).
  Future<BluetoothDevice?> scanForBand({String? remoteId, String? generation}) =>
      engine.scan(remoteId: remoteId, generation: generation);

  /// True on iOS 18+, where pairing must go through the AccessorySetupKit picker so
  /// the band is provisioned for iOS-26 background relaunch (TN3115). False on Android
  /// and iOS < 18 — those use the service-filtered scan flow ([scanForBand]/[pairWith]).
  Future<bool> accessorySetupSupported() => AccessorySetup.isSupported();

  /// iOS 18+ pairing: show the ASK picker, persist the provisioned band by its
  /// CoreBluetooth UUID (== flutter_blue_plus remoteId), then open the session. Throws
  /// if the user cancels or no accessory is provisioned. The picker is skipped (returns
  /// the known id) if a WHOOP is already provisioned via ASK.
  Future<void> pairViaAccessorySetup({String? serial}) async {
    final remoteId = await AccessorySetup.showPicker();
    // CRITICAL ORDERING: the ASK picker has now provisioned the accessory. Only NOW is it
    // safe for the native restore central (BleRestoreManager) to exist — it was deferred
    // at launch on a fresh install so showPicker could run with no CBCentralManager alive.
    // Create it here, BEFORE _persistPaired → openSession touches flutter_blue_plus.
    await IosBleRestore.provisioned(remoteId);
    await _persistPaired(remoteId, serial);
  }

  Future<void> pairWith(BluetoothDevice d, {String? serial}) async {
    await _persistPaired(d.remoteId.str, serial);
  }

  // ── Android background keep-alive (battery-optimization exemption) ──────────
  /// Whether the app is exempt from battery optimizations (always true on iOS).
  Future<bool?> isIgnoringBatteryOptimizations() =>
      AndroidBackground.isIgnoringBatteryOptimizations();

  /// Fire the system "ignore battery optimizations" request dialog (Android).
  Future<void> requestIgnoreBatteryOptimizations() =>
      AndroidBackground.requestIgnoreBatteryOptimizations();

  /// True when this device's OEM (Xiaomi/Huawei/Honor/Oppo/Vivo/OnePlus) is
  /// known to gate background survival behind an extra autostart/protected-
  /// apps allowlist the stock battery-optimization exemption doesn't cover.
  /// Always false on iOS.
  Future<bool> needsOemAutostartSettings() =>
      AndroidBackground.needsOemAutostartSettings();

  /// Open this OEM's autostart allowlist screen (falls back to the app's
  /// standard settings page if none exists on this device).
  Future<void> openOemAutostartSettings() =>
      AndroidBackground.openOemAutostartSettings();

  Future<void> unpair() async {
    _pairingEpoch++;
    _unpairing = true;
    try {
      await _unpairBand();
    } finally {
      // After the disconnect (and its state callbacks) completed: nothing of
      // the forgotten band's alarm may be left in the quiet machinery.
      _unpairing = false;
      _resetQuiet();
    }
  }

  // ── alarm + strap name (require a live connection) ──────────────────────────
  bool get isConnected => device.connection == 'connected';

  // ── capabilities ─────────────────────────────────────────────────
  /// What the screens may show, hide or disable right now: the one place the
  /// band, platform, flags and dev mode are read for that purpose. main.dart
  /// provides it to the tree; a new value is built on every call and compares
  /// equal when no input moved, so a provider can skip the rebuild.
  Capabilities get capabilities => Capabilities(CapabilityInputs(
        platform: defaultTargetPlatform,
        generation: device.generation,
        ecgPaired: pairedIsMaverick,
        ecgLive: engine.isMaverick,
        connected: isConnected,
        devMode: devMode,
        flagsOff: {
          for (final f in FeatureFlag.values)
            if (!FeatureFlags.isOn(f)) f,
        },
        updateChecksBuild: updateChecksAvailable,
        healthShareBuild: kHealthDataContributionEnabled,
        healthShareConsent: healthShareConsent,
      ));

  /// Developer mode. Held in Prefs; set here so the capabilities move with it.
  bool get devMode => Prefs.getBool(Prefs.devMode, false);

  void setDevMode(bool on) {
    Prefs.setBool(Prefs.devMode, on);
    notifyListeners();
  }

  /// How old a live HR reading may be and still be a reading of NOW.
  ///
  /// CALIBRATION KNOB. The foreground stream delivers roughly 1 Hz, so this is
  /// about ten missed frames: long enough to ride out a radio hiccup, short
  /// enough that a band which stopped reporting is not still being billed as a
  /// live measurement. Widen it if real straps turn out to gap more than this
  /// under load.
  static const Duration liveHrMaxAge = Duration(seconds: 10);

  /// The band's heart rate RIGHT NOW, or null when there isn't one.
  ///
  /// `DeviceState.liveHr` on its own is only "the last value the engine saw":
  /// nothing clears it on an unintentional drop (only an applied HR OFF does),
  /// so it keeps reading like a measurement long after
  /// the band is gone. Freshness rather than connection alone is the test,
  /// because it also covers the connected-but-stalled stream, which no
  /// disconnect hook can see. Every live consumer must read THIS.
  int? get liveHr {
    final id = liveHrDeviceId;
    if (id != null) {
      // The newest sample from the device that won, which is by construction
      // inside `liveHrMaxAge` (that is what `_isStreaming` tested).
      //
      // THE BAND'S CONNECTION IS NOT THE GATE HERE. `liveHrDeviceId` can name
      // a chest strap or a ring driven by `HrsLink` over its own GATT link,
      // and `isConnected` reads the PRIMARY band's engine state. Gating on it
      // meant that starting a workout with the strap on and the band on its
      // charger returned null from a device that was streaming: `_tickWorkout`
      // then banked no zone seconds, no strain and no calories from a real
      // measurement. `_isStreaming` is already the stricter freshness test.
      for (var i = _liveHrTrace.length - 1; i >= 0; i--) {
        if (_liveHrTrace[i].deviceId == id) return _liveHrTrace[i].hr;
      }
    }
    // The fallback below IS the band's, so it keeps the band's gate.
    if (!isConnected) return null;
    // FALLBACK: nothing in the trace yet — a caller that sets `DeviceState`
    // directly without going through `_onEngineState` (every existing test,
    // and any future path that bypasses the engine callback). The original
    // single-device freshness check on `device.liveHr` itself, so behaviour
    // stays byte-identical for anything that never reaches the trace.
    final at = device.liveHrAt;
    if (at == null) return null;
    final age = DateTime.now().millisecondsSinceEpoch - at;
    if (age > liveHrMaxAge.inMilliseconds) return null;
    return device.liveHr;
  }
  // The locally-set value is authoritative: the band has no independent alarm
  // source (its alarm is always what the app last wrote, and SET_ALARM is
  // HW-verified), while the GET_ALARM readback format is unconfirmed and was
  // clobbering the display (see the parked block in ble_engine._onDecoded).
  // device.alarmEpoch = this-session optimistic set; _savedAlarm = persisted.
  int? get alarmEpoch => device.alarmEpoch ?? _savedAlarm;
  /// The band's advertising name, LAST KNOWN when the link has not answered.
  ///
  /// `DeviceState.strapName` only exists after a connect and a GET round-trip,
  /// and [PairedDevice] persists the remote id and serial but never this — so
  /// every cold start, and every minute spent disconnected, showed the generic
  /// "WHOOP band" instead of whatever the user named their strap. A name the
  /// band told us once does not stop being true while the radio is off.
  static const String _kStrapName = 'band.strap_name';
  String? get strapName {
    final live = device.strapName;
    if (live != null && live.isNotEmpty) return live;
    final saved = Prefs.getString(_kStrapName, '');
    return saved.isEmpty ? null : saved;
  }
  int? _savedAlarm;

  // ── weekly alarm schedule (replaces a single next-occurrence value) ────────
  // The 7-day schedule lives in `alarm_schedule` (lib/data/db.dart); this cache
  // is always exactly 7 entries (see fillDefaultAlarmSchedule) so the UI can
  // render every weekday row unconditionally, and [_armNextAlarmOccurrence]
  // never has to special-case a weekday nobody has touched.
  List<AlarmScheduleEntry> _schedule = fillDefaultAlarmSchedule(const []);
  List<AlarmScheduleEntry> get alarmSchedule => _schedule;

  List<pilot.PilotAlarm> _pilotAlarms=[];
  pilot.PilotAlarm? _pilotFiredAlarm;
  bool get _pilotWakeOn=>PilotFlag.alarmScreen.enabled&&PilotFlag.wakeMethods.enabled;
  @visibleForTesting
  Call2<pilot.PilotAlarm,DateTime,Future<bool>>? debugPilotAppFire;
  pilot.PilotAlarm? _pilotForWake(DateTime at)=>_pilotAlarms.where((a)=>a.enabled&&a.type==pilot.PilotAlarmType.sleep&&
    pilot.pilotPreviousAt(a,at.add(const Duration(seconds:1)))==at).firstOrNull;
  late final PilotWakeRuntime pilotWake=_createPilotWake();

  Future<void> refreshPilotAlarms({bool sourceChanged=false}) async {
    if(sourceChanged){await _endSnooze('pilot settings changed');await pilot.PilotSnoozeSlot.clear();pilotWake.acknowledge();_pilotFiredAlarm=null;}
    await _loadAlarmSchedule();
    await _armNextAlarmOccurrence();
    notifyListeners();
  }

  Future<void> _loadAlarmSchedule() async {
    try {
      _schedule = await selectedAlarmSchedule(() async => fillDefaultAlarmSchedule([
        for(final r in await LocalDb.alarmScheduleRows()) AlarmScheduleEntry.fromRow(r),
      ]),at:_wakeNow());
      _pilotAlarms=PilotFlag.alarmScreen.enabled?await pilot.PilotAlarmStore.load():[];
    } catch (e) {
      _log('[alarm] schedule load failed: $e');
      if(PilotFlag.alarmScreen.enabled){_schedule=[];rethrow;}
    }
    try {
      if(!PilotFlag.alarmScreen.enabled)await wake.reload();
    } catch (e) {
      _log('[wake] reload failed: $e');
    }
  }

  /// One-time 49→50 seed: a legacy single-alarm value with nothing yet in
  /// `alarm_schedule` becomes that weekday's slot. Safe to call on every
  /// launch — it is a no-op the moment ANY row exists, and after Cancel-all
  /// (which deletes the rows) `_savedAlarm` is null, so a schedule the user
  /// cleared stays cleared rather than resurrecting the old value.
  Future<void> _seedAlarmScheduleFromLegacyIfNeeded() async {
    try {
      if (_savedAlarm == null) return;
      final rows = await LocalDb.alarmScheduleRows();
      if (rows.isNotEmpty) return;
      final seed = seedEntryFromLegacyEpoch(_savedAlarm!);
      if (_disableInFlight != null) return; // the cancel clears it anyway
      await LocalDb.setAlarmScheduleDay(
        weekday: seed.weekday,
        hour: seed.hour,
        minute: seed.minute,
        enabled: seed.enabled,
      );
      await _loadAlarmSchedule();
    } catch (e) {
      _log('[alarm] legacy schedule seed failed: $e');
    }
  }

  /// Change one weekday's slot and re-arm immediately when connected —
  /// waiting for the next connect/sync would leave the band holding the OLD
  /// schedule while the screen already claims the new one.
  Future<bool> setScheduleDay({
    required int weekday,
    int? hour,
    int? minute,
    bool? enabled,
    int? smartWindowMinutes,
  }) async {
    for (var d = _disableInFlight; d != null; d = _disableInFlight) {
      await d;
    }
    final current = _schedule.firstWhere(
      (e) => e.weekday == weekday,
      orElse: () => AlarmScheduleEntry(
          weekday: weekday,
          hour: defaultAlarmHour,
          minute: defaultAlarmMinute,
          enabled: false),
    );
    final next = current.copyWith(
      hour: hour,
      minute: minute,
      enabled: enabled,
      smartWindowMinutes: smartWindowMinutes,
      // The pre-split row still sets "Smart Wake" through this parameter. Once
      // the Natural Wake explanation is settled that IS the Natural window;
      // while it is pending only the legacy window moves, so nothing starts
      // running estimated-REM behaviour before the user has seen why.
      naturalWindowMinutes: smartWindowMinutes != null &&
              !wake.upgradeExplanationPending
          ? normalizeWakeWindow(smartWindowMinutes)
          : null,
    );
    await _persistScheduleEntry(next);
    notifyListeners();
    if (!isConnected) return false;
    return !(await _armNextAlarmOccurrence()).failed;
  }

  Future<void> _persistScheduleEntry(AlarmScheduleEntry next) async {
    if(PilotFlag.alarmScreen.enabled)throw StateError('Edit pilot alarms in Labs while the alarm pilot is on');
    for (var d = _disableInFlight; d != null; d = _disableInFlight) {
      await d;
    }
    // The user chose a slot: the schedule is no longer "cancelled".
    await (await SharedPreferences.getInstance())
        .remove('alarm_schedule_cleared');
    await LocalDb.setAlarmScheduleDay(
      weekday: next.weekday,
      hour: next.hour,
      minute: next.minute,
      enabled: next.enabled,
      smartWindowMinutes: next.smartWindowMinutes,
      naturalWindowMinutes: next.naturalWindowMinutes,
      gradualWindowMinutes: next.gradualWindowMinutes,
      gradualPattern: next.gradualPattern.name,
      gradualCadenceSec: next.gradualCadenceSec,
    );
    await _loadAlarmSchedule();
    // A new Natural window changes how early collection must start.
    if (isConnected) unawaited(_refreshHighFreqWakeWindow());
  }

  /// Compute + arm the next scheduled occurrence, skipping the write when it
  /// already matches what's armed (don't hammer the strap on every sync).
  /// Called after every successful connect and after each sync completes —
  /// see the `_armNextAlarmOccurrence()` call sites in openSession,
  /// _reconnect, and their `SyncController._kickSyncBurst` completion callbacks — so an
  /// edited schedule or a just-fired alarm re-arms with no manual step, and a
  /// fired one-shot (which clears `_savedAlarm`) picks up its next occurrence
  /// on the very next connect.
  ///
  /// Returns what the pass did to the band so the alarm screen's Save can say
  /// so. Failures are logged AND reported, never thrown: every other caller is
  /// fire-and-forget and must not crash on a dropped link.
  ///
  /// [firedEpoch] is the slot that just fired: every pass from then on
  /// computes past it ([alarmRearmFrom]), including a pass that joins a
  /// flight already running.
  Future<AlarmArmReport> _armNextAlarmOccurrence({int? firedEpoch}) {
    if (firedEpoch != null) _rearmPastEpoch = firedEpoch;
    return _joinArmFlight(_armPass);
  }

  /// The armed slot that last fired. Kept rather than cleared: once the clock
  /// is past it [alarmRearmFrom] returns plain now, so it only matters in the
  /// seconds a fast strap clock fires ahead of the phone's.
  int? _rearmPastEpoch;

  /// Restore the confirmation machine for a persisted arm. `setAtMs` is the
  /// REAL arm time (`alarm_set_at_ms`), not now: it is the floor the replay
  /// gate holds a strap event 56 against, and a late genuine 56 delivered
  /// after a relaunch is stamped at the original arm. An arm persisted before
  /// that key existed gets 0, i.e. no floor (the old accept-any behaviour).
  void _seedAlarmFromPrefs(int epoch, SharedPreferences prefs) {
    _alarm.set(epoch, prefs.getInt('alarm_set_at_ms') ?? 0);
    _alarm.confirmed = prefs.getBool('alarm_epoch_confirmed') ?? false;
    // Only an offload extension moves the grace-window end past
    // `alarm_set_at_ms + grace`; it persists that end here so a relaunch inside
    // it keeps showing "Setting alarm…". (`alarm_latch_alert` is the later
    // critical-alert time, not the end of the grace window.)
    final pending = prefs.getStringList('alarm_pending_until');
    if (pending != null && pending.length == 2 && pending[0] == '$epoch') {
      _alarm.pendingUntilMs = int.tryParse(pending[1]);
    }
  }

  // ── single-flight arming (N) ───────────────────────────────────────────────
  // Save, a connect, a sync completion, the wake tick's re-arm and the grace
  // retry all reach the band through here. Without one lock two of them could
  // both see the old saved epoch and write the same occurrence twice, or a
  // slower older pass could land after a newer one. So there is at most ONE
  // flight. A caller that arrives while it runs does not start a second write:
  // it marks the flight dirty and shares its result. When the running pass
  // ends, a dirty flight runs ONE more pass, which re-reads the schedule and
  // dedupes against the epoch the previous pass recorded, so the band ends on
  // the NEWEST state and an unchanged one costs no write.
  Future<AlarmArmReport>? _armFlight;
  bool _armAgain = false;

  Future<AlarmArmReport> _joinArmFlight(
    Future<AlarmArmReport> Function() first,
  ) {
    final running = _armFlight;
    if (running != null) {
      _armAgain = true;
      return running;
    }
    final done = Completer<AlarmArmReport>();
    _armFlight = done.future;
    unawaited(() async {
      var report = const AlarmArmReport();
      try {
        var pass = first;
        do {
          _armAgain = false;
          report = _mergeArmReports(report, await pass());
          pass = _armPass; // any later pass is a plain, deduped arm
        } while (_armAgain && !_disposed);
      } catch (e) {
        report = AlarmArmReport(error: e);
      } finally {
        // Cleared on every exit (§4.3), with no await between the loop's last
        // check and here, so a caller can never join a flight that is over.
        _armFlight = null;
        _armAgain = false;
      }
      done.complete(report);
    }());
    return done.future;
  }

  /// What a flight of several passes did, for the Save header: a failure of the
  /// newest pass wins; otherwise the newest write; otherwise an earlier write.
  static AlarmArmReport _mergeArmReports(AlarmArmReport a, AlarmArmReport b) {
    if (b.failed || b.wrote) return b;
    return a.failed ? b : a;
  }

  late final AlarmBandWriter _armWriter = _TrackedAlarmWriter(
    set: _writeAlarm,
    arm: _writeAlarmWithEcho,
    disable: () => engine.disableAlarm(),
  );

  // ── early ALARM_SET (O) ────────────────────────────────────────────────────
  // The band can emit event 56 before the SET_ALARM reply reaches
  // `engine.setAlarm`, i.e. before [_onArmed] runs. The write is registered
  // here BEFORE it goes out, so an event 56 that lands in between is recorded
  // on it and [_onArmed] merges it rather than resetting `confirmed` and
  // starting a grace timer that ends in a needless second write. The event
  // carries no epoch, but only one write is ever in flight (N), so "the
  // pending write" is the occurrence it confirms.
  _PendingArm? _pendingArm;
  int _armGeneration = 0;

  /// The ONE place SET_ALARM is sent from this class.
  Future<DateTime?> _writeAlarm(DateTime when) async =>
      (await _writeAlarmWithEcho(when)).armed;
  Future<({DateTime? armed, bool echoed})> _writeAlarmWithEcho(DateTime when) async {
    final pending = _PendingArm(
      when.millisecondsSinceEpoch ~/ 1000,
      ++_armGeneration,
      paired?.remoteId,
    );
    _pendingArm = pending;
    DateTime? armed;
    var echoed = false;
    try {
      final r = await engine.armAlarm(when);
      armed = r.armed;
      echoed = r.echoed;
      pending.echoed = echoed;
    } finally {
      // Nothing landed: there is nothing for an event 56 to confirm. A write
      // that did land stays registered until [_onArmed] consumes it.
      if (armed == null && identical(_pendingArm, pending)) _pendingArm = null;
    }
    return (armed: armed, echoed: echoed);
  }

  /// Prefs key of the alarm-slot probe's pending-restore marker: the epoch of
  /// the real alarm to put back (0: none). Set before the probe's first write,
  /// removed once the band is confirmed clean and the alarm restored.
  static const String _kAlarmProbePendingPref = 'alarm_probe_pending';

  /// The probe as one arm flight: it never starts inside a real arm pass, and
  /// any arm pass that arrives meanwhile shares the flight and finds the
  /// restored alarm unchanged. The lab queue gives it the band alone. False
  /// when it did not run (a pass was in flight, or the band was not free).
  Future<bool> _runAlarmProbeExclusive(Future<void> Function() body) async {
    if (_armFlight != null) return false;
    var ran = false;
    final held = alarmEpoch;
    await _joinArmFlight(() async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(_kAlarmProbePendingPref, held ?? 0);
      try {
        ran = await haptics.runLab(body);
      } finally {
        // Kept when the probe could not confirm it left the band clean: the
        // next arm pass retries ([_recoverFromProbe]).
        if (!alarmSlotProbe.needsRecovery && !terminationProbe.needsRecovery) {
          await prefs.remove(_kAlarmProbePendingPref);
        }
        notifyListeners();
      }
      return const AlarmArmReport();
    });
    return ran;
  }

  /// Put the real alarm back after the probe, through the one write sink every
  /// arm uses ([_writeAlarm], then [_onArmed]). Called inside the probe's
  /// flight, so it must not join the flight itself.
  Future<bool> _restoreRealAlarm(int epoch) async {
    final when = DateTime.fromMillisecondsSinceEpoch(epoch * 1000);
    if (!when.isAfter(DateTime.now().add(const Duration(seconds: 20)))) {
      _log('[alarm] probe: your alarm at ${when.toIso8601String()} has '
          'passed; nothing to put back.');
      return true;
    }
    final armedFor = paired?.remoteId;
    final armed = await _writeAlarm(when);
    if (armed == null) {
      _log('[alarm] probe: restoring your alarm at ${when.toIso8601String()} '
          'was NOT taken by the band.');
      return false;
    }
    await _onArmed(armed, epoch, armedFor: armedFor);
    return true;
  }

  /// A leftover pending-restore marker: a probe died mid-run. Clear its slots
  /// and re-arm the real alarm; the marker goes only when both worked. Runs
  /// inside an arm pass (so inside the flight).
  Future<void> _recoverFromProbe(SharedPreferences prefs, int epoch) async {
    if (engine.linkDeviceFamily == null) return; // cannot pick the right form
    _log('[alarm] probe: a probe was cut short; clearing its slots and '
        're-arming your alarm.');
    var clean = true;
    // Slot B always; slot A too when there is no real alarm to overwrite it.
    for (final slot in [1, if (epoch == 0) 0]) {
      try {
        if (!await engine.clearAlarmSlot(slot: slot)) clean = false;
      } catch (e) {
        _log('[alarm] probe recovery: clearing slot $slot failed: $e');
        clean = false;
      }
    }
    if (epoch != 0) {
      try {
        if (!await _restoreRealAlarm(epoch)) clean = false;
      } catch (e) {
        _log('[alarm] probe recovery: re-arming failed: $e');
        clean = false;
      }
    }
    if (clean) await prefs.remove(_kAlarmProbePendingPref);
  }

  Future<AlarmArmReport> _armPass() async {
    if (!isConnected) return const AlarmArmReport();
    try {
      // A headless re-arm (background_sync.dart) can have rewritten
      // `alarm_epoch`/`alarm_epoch_confirmed` under this same live process
      // since init() last read them — refresh from the shared store before
      // comparing, or a stale in-memory `_savedAlarm` makes this issue a
      // needless duplicate setAlarm write on every connect.
      final prefs = await SharedPreferences.getInstance();
      final onDisk = persistedAlarmEpoch(prefs, paired?.remoteId);
      if (onDisk != _savedAlarm) {
        _armGeneration++;
        _savedAlarm = onDisk;
        // The optimistic in-session epoch is older than what headless armed,
        // and it wins in [alarmEpoch]; drop it so Home and the alarm screen
        // show the arm that's actually on the strap.
        device.alarmEpoch = null;
        _syncQuietWindow(change: true);
        if (onDisk != null) {
          _seedAlarmFromPrefs(onDisk, prefs);
        } else {
          _alarm.disable();
        }
        notifyListeners();
      }
      // A probe that was cut short (crash, kill) left its marker: clean the
      // band and put the real alarm back before anything dedupes against it.
      final pendingProbe = prefs.getInt(_kAlarmProbePendingPref);
      if (pendingProbe != null &&
          !alarmSlotProbe.running &&
          !terminationProbe.running) {
        await _recoverFromProbe(prefs, pendingProbe);
      }
      await _loadAlarmSchedule();
      final armedFor = paired?.remoteId;
      final result = await armNextScheduledOccurrence(
        engine: _armWriter,
        schedule: _schedule,
        currentArmedEpoch: _savedAlarm ?? device.alarmEpoch,
        now: alarmRearmFrom(_wakeNow(), _rearmPastEpoch),
        ackedThroughEpochSec: prefs.getInt(_kWakeAckedEpochPref),
      );
      final report = armReportOf(result);
      String iso(int? e) => e == null
          ? '-'
          : DateTime.fromMillisecondsSinceEpoch(e * 1000).toIso8601String();
      _log('[alarm] arm pass: held=${iso(_savedAlarm ?? device.alarmEpoch)} → '
          '${result.epoch != null ? 'wrote ${iso(result.epoch)}' : result.refused ? 'REFUSED by the band' : result.disabled ? 'disabled' : 'unchanged'}');
      if (result.disabled) {
        // Every weekday got disabled since the last arm — the strap doesn't
        // give up its old alarm on its own (PR #329 review).
        _clearArmedAlarmState();
        notifyListeners();
        return report;
      }
      final epoch = result.epoch;
      if (epoch == null) return report;
      await _onArmed(DateTime.fromMillisecondsSinceEpoch(epoch * 1000), epoch, armedFor: armedFor);
      return report;
    } catch (e) {
      _log('[alarm] weekly-schedule arm failed: $e');
      return AlarmArmReport(error: e);
    }
  }

  // ── alarm screen: draft Save ────────────────────────────────────────
  // The alarm screen edits an AlarmDraft (lib/state/alarm_draft.dart) and calls
  // this ONCE per Save. It is the only entry the screen has: setScheduleDay
  // (immediate save + arm) stays for programmatic callers such as the Siri
  // shortcut and is not reachable from the screen.

  /// Persist the whole week in one transaction, apply the Natural/Gradual
  /// settings (stored with the week; they are NEVER written to the band), then
  /// arm the fixed alarm at T exactly once, deduped against what the band holds.
  Future<AlarmSaveOutcome> saveAlarmDraft(
    List<AlarmScheduleEntry> entries, {
    Duration confirmWait = kAlarmConfirmWait,
  }) =>
      saveAlarmSchedule(
        entries: entries,
        isConnected: () => isConnected,
        persist: _persistScheduleBatch,
        arm: _armNextAlarmOccurrence,
        awaitConfirmed: _awaitAlarmConfirmed,
        confirmWait: confirmWait,
      );

  /// One arm pass through the single flight, as a connect or sync callback
  /// makes it. Tests only.
  @visibleForTesting
  Future<AlarmArmReport> debugArmNextAlarmOccurrence() =>
      _armNextAlarmOccurrence();

  /// Re-read the saved weekly schedule, as [saveAlarmDraft] does after it
  /// persists. Tests only.
  @visibleForTesting
  Future<void> debugLoadAlarmSchedule() => _loadAlarmSchedule();

  /// The explicit wake-acknowledgement path's native cancel. Tests only.
  @visibleForTesting
  Future<bool> debugCancelNativeAlarmForWake(DateTime wakeAt) =>
      _cancelNativeAlarmForWake(wakeAt);

  /// What arming the band does to the app's books (no band write). Tests only.
  @visibleForTesting
  Future<void> debugOnArmed(DateTime when, int epoch) => _onArmed(when, epoch, armedFor: paired?.remoteId);

  Future<void> _persistScheduleBatch(List<AlarmScheduleEntry> entries) async {
    for (var d = _disableInFlight; d != null; d = _disableInFlight) {
      await d;
    }
    await (await SharedPreferences.getInstance())
        .remove('alarm_schedule_cleared');
    await LocalDb.setAlarmScheduleRows([for (final e in entries) e.toRow()]);
    await _loadAlarmSchedule();
    notifyListeners();
    // New Natural windows change how early collection must start.
    if (isConnected) unawaited(_refreshHighFreqWakeWindow());
  }

  /// True once the band's ALARM_SET (event 56) arrives, false on [timeout].
  /// Reads the existing [AlarmConfirmation] machine; adds no state of its own.
  Future<bool> _awaitAlarmConfirmed(Duration timeout) async {
    if (_alarm.confirmed) return true;
    final done = Completer<bool>();
    void check() {
      if (_alarm.confirmed && !done.isCompleted) done.complete(true);
    }

    addListener(check);
    try {
      return await done.future.timeout(timeout, onTimeout: () => false);
    } finally {
      removeListener(check);
    }
  }

  // ── Natural Wake / Gradual Wake ─────────────────────────────────
  // The view-model the UI binds to is [wake] (see lib/wake/wake_controller.dart
  // for its API). The orchestration lives in lib/wake/wake_orchestrator.dart;
  // this section only supplies its environment.
  //
  // SAFETY: the keep-alive tick below can only ever cause an EARLY haptic
  // (RUN_ALARM or a buzz rhythm, never SET_ALARM). The only code that cancels
  // the native alarm at T is [_cancelNativeAlarmForWake], reached only from
  // [WakeOrchestrator.acknowledge] on an explicit acknowledgement, and a
  // failed cancel is followed by a re-arm.

  static const String _kWakeAckedEpochPref = 'wake_acked_epoch';

  late final WakeController wake = WakeController(
    schedule: () => _schedule,
    saveEntry: _persistScheduleEntry,
    loadUpgradeState: loadWakeUpgradeState,
    saveUpgradeState: saveWakeUpgradeState,
    acknowledgeWake: _acknowledgeWake,
    journalNow: _wakeNow,
    loadNaturalLead: const DbNaturalWakeLeadReader(),
    traceFor: (t) => const DbWakeTraceStore()
        .forWake(t.millisecondsSinceEpoch ~/ 1000),
  )..addListener(notifyListeners);

  /// Replaces the isolate stager in the wake orchestrator. Tests only; must be
  /// set before the first wake tick builds the orchestrator.
  @visibleForTesting
  NaturalStageObserver? debugWakeObserver;

  late final WakeOrchestrator _wakeOrchestrator = WakeOrchestrator(
    observer: debugWakeObserver,
    onNaturalPolicy: wake,
    now: _wakeNow,
    env: CallbackWakeEnv(
      isConnected: () => isConnected,
      loadSamples: loadWakeSamples,
      status: (wakeAt) async => _wakeFallbackStatus(wakeAt),
      arm: (wakeAt) async {
        await _armNextAlarmOccurrence();
        return _wakeFallbackStatus(wakeAt);
      },
      cancel: _cancelNativeAlarmForWake,
      sendHaptic: _sendWakeHaptic,
      interactions: _recentInteractions,
      doubleTapAt: _latestBandDoubleTap,
    ),
    // Natural Wake repeats until acknowledged, double-tapped or T.
    repeatNatural: true,
    onNaturalRepeatChanged: wake.noteNaturalRepeat,
    stateStore: const DbWakeStateStore(),
    traceStore: const DbWakeTraceStore(),
    onTraceChanged: wake.noteTraceChanged,
    // Delivered buzz only; a throw is the orchestrator's to log, and _noteWake
    // itself never throws.
    onNaturalFired: (at) async {
      await _noteWake(WakeEvidenceKind.naturalWake, at);
    },
  );

  /// When (phone clock) the wearer last double-tapped the band during a Natural
  /// repeat: the gesture event (14) that [_onLiveEvent] consumed.
  DateTime? _bandDoubleTapAt;

  /// The newest double-tap evidence: that gesture event, or the firmware's
  /// HAPTICS_TERMINATED `user_double_tap` (which may only be sent for native
  /// alarms). Latest wins.
  DateTime? _latestBandDoubleTap() {
    final a = _bandDoubleTapAt, b = engine.lastHapticsDoubleTapAt;
    if (a == null) return b;
    if (b == null) return a;
    return a.isAfter(b) ? a : b;
  }

  FallbackStatus _wakeFallbackStatus(DateTime wakeAt) => FallbackStatus(
        armedForWake: alarmEpoch == wakeAt.millisecondsSinceEpoch ~/ 1000 || (_pilotWakeOn&&_pilotForWake(wakeAt)?.band==false&&alarmEpoch==wakeAt.add(const Duration(minutes:1)).millisecondsSinceEpoch~/1000),
        confirmed: _alarm.confirmed,
      );

  Future<WakeHapticResult> _sendWakeHaptic(WakeHapticRequest r) async {
    // Wake plays the band's measured vocabulary (not configurable). RUN_ALARM
    // stays for a band with no profile and as the fallback.
    final pilotAlarm=_pilotWakeOn?_pilotForWake(r.wakeAt):null;
    if(pilotAlarm!=null&&!pilotAlarm.band){
      final sent=await pilotWake.appFire(pilotAlarm,_wakeNow(),occurrence:r.wakeAt,connected:isConnected);
      return WakeHapticResult(delivered:sent?const ['phone']:const [],suppressionReason:sent?null:'phone-delivery-failed');
    }
    final wakeHaptics = WakeHaptics(haptics);
    final natural = r.kind == WakeHapticKind.natural;
    final o = await _dispatchBandAlert(
      'wake',
      // A repeat buzzes the band only; the phone was told by the first one.
      transportTargets: r.repeat ? const {'band'} : null,
      deliver: (rhythm, runAlarm) => natural
          ? wakeHaptics.natural(runAlarm: runAlarm)
          : wakeHaptics.gradualStep(
              r.gradualPattern ?? GradualPattern.ramp,
              r.stepIndex ?? 0,
              perTap: rhythm,
            ),
      deliverTimeout: natural ? const Duration(seconds: 30) : null,
      sequence: r.sequence,
      eventId: r.eventId,
      sourceTime: r.sourceTime,
    );
    if(o.targets.isNotEmpty&&pilotAlarm!=null&&natural){_pilotFiredAlarm=pilotAlarm.copy();pilotWake.noteFire(pilotAlarm,_wakeNow(),occurrence:r.wakeAt);}
    if (o.targets.isNotEmpty) {
      wake.noteWakeAwaitingAck(r.wakeAt.millisecondsSinceEpoch ~/ 1000,
          natural ? WakePath.natural : WakePath.gradual);
    }
    return WakeHapticResult(
        delivered: o.targets, suppressionReason: o.suppressionReason);
  }

  /// Explicit-acknowledgement path ONLY. Records the occurrence as
  /// acknowledged (so no connect/sync re-arms it), then disables the band
  /// alarm. Returns false on any failure, leaving the arm as it was.
  Future<bool> _cancelNativeAlarmForWake(DateTime wakeAt) async {
    if(_pilotWakeOn&&_pilotForWake(wakeAt)?.band==true)return false;
    if (!isConnected) return false;
    try {
      if (!await engine.disableAlarm()) return false;
    } catch (e) {
      _log('[wake] native cancel failed (fallback stays armed): $e');
      return false;
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_kWakeAckedEpochPref, wakeAt.millisecondsSinceEpoch ~/ 1000);
    _clearArmedAlarmState();
    notifyListeners();
    unawaited(_armNextAlarmOccurrence());
    return true;
  }

  /// The plan for the currently-armed alarm, or null when none is armed or its
  /// weekday has no entry.
  WakePlanInput? _currentWakePlan() {
    final epoch = alarmEpoch;
    if (epoch == null) return null;
    final wakeAt = DateTime.fromMillisecondsSinceEpoch(epoch * 1000);
    final entry =
        _schedule.where((e) => e.weekday == wakeAt.weekday - 1 && (!PilotFlag.alarmScreen.enabled || (e.hour==wakeAt.hour&&e.minute==wakeAt.minute))).firstOrNull;
    if (entry == null) return null;
    return WakePlanInput(
      wakeAt: wakeAt.subtract(Duration(minutes:entry.nativeOffsetMinutes)),
      // FeatureFlag.naturalWake OFF gives the orchestrator no Natural window.
      naturalMinutes: (_pilotWakeOn||wake.naturalEnabled) ? entry.naturalWindowMinutes : 0,
      gradualMinutes: PilotFlag.alarmScreen.enabled?0:entry.gradualWindowMinutes,
      gradualPattern: entry.gradualPattern,
      gradualCadenceSec: entry.gradualCadenceSec,
      expectedSchedule: sleepOperations.schedule,
      upgradePending: _pilotWakeOn?false:wake.upgradeExplanationPending,
    );
  }

  Future<WakeAckOutcome> _acknowledgeWake(bool cancelNative) async {
    if(_pilotWakeOn){pilotWake.acknowledge();if((_pilotFiredAlarm??pilotWake.firedAlarm)?.band==true)cancelNative=false;}
    final epoch = wake.awaitingWakeEpoch;
    final plan = _currentWakePlan();
    await _snooze?.imUp();
    if(_pilotWakeOn)await _clearPilotSnoozeSlot();
    if (epoch != null && plan?.wakeSec != epoch) {
      // The native fire may already have armed tomorrow. Never acknowledge or
      // cancel that future occurrence in response to this morning's button.
      _wakeOrchestrator.dismissNaturalRepeat();
      await const DbWakeTraceStore().append(WakeTraceEntry(
        wakeEpochSec: epoch, atMs: _wakeNow().millisecondsSinceEpoch,
        kind: 'ack', data: {'cancelNative': false},
      ));
      unawaited(_noteWake(WakeEvidenceKind.alarmAcknowledged, _wakeNow()));
      return const WakeAckOutcome(nativeCancelRequested: false,
          nativeCancelled: false, fallbackArmed: false);
    }
    if (plan == null) {
      // A repeat already running must still stop (the alarm was disarmed).
      _wakeOrchestrator.dismissNaturalRepeat();
      return const WakeAckOutcome(
          nativeCancelRequested: false, nativeCancelled: false, fallbackArmed: false);
    }
    final out =
        await _wakeOrchestrator.acknowledge(plan, cancelNative: cancelNative);
    _releaseWakeCollection(plan.wakeSec);
    unawaited(_noteWake(WakeEvidenceKind.alarmAcknowledged, _wakeNow()));
    return out;
  }

  /// The early wake fired or the user said they are up: nothing more to
  /// collect for this occurrence, so the band's prompt is released now rather
  /// than at T. The native alarm at T is untouched.
  void _releaseWakeCollection(int wakeSec) {
    _wakeCollectionDoneEpoch = wakeSec;
    unawaited(_refreshHighFreqWakeWindow());
  }

  // ── main-alarm snooze ───────────────────────────────────────────────────────
  // See lib/alarm/snooze/snooze_controller.dart. Snooze is OPT-IN
  // ([SnoozeSettings.enabled], default off): off, none of this runs and the
  // native alarm path is what it was before the snooze existed. The engine's
  // HAPTICS_TERMINATED hook ([_onHapticsTerminated]) starts it, _onLiveEvent
  // feeds it band double taps (after Natural Wake's own repeat check), and the
  // 30 s keep-alive ticks it ([_checkSmartWake]). Its haptics go through
  // [_playSnoozeHaptic] (the shared band queue). Production snooze is app-driven.
  // The Band-off pilot adds a native end+1 backstop through the same arm flight;
  // the controller remains unaware of BLE and native slots.
  //
  // One clock domain: the strap's stamps (fire, stop, taps) become PHONE time
  // through the engine's ClockRef ([_driftSec]); the dismiss window, the snooze
  // and the taps are all measured in phone time. An unset strap clock on any of
  // an alarm's events means receipt time for ALL of them.

  /// How soon after the native alarm fired (phone time) its termination still
  /// counts as that alarm's stop.
  static const Duration kSnoozeAlarmWindow = Duration(minutes: 5);

  // ── the quiet window ───────────────────────────────────────────────────────
  // The app's own band patterns must not overlap the native alarm: a pattern's
  // HAPTICS_TERMINATED could be heard as the alarm's. So, with snooze on and an
  // alarm armed for T, plain app haptics are HELD (never dropped) in the band
  // queue from T - [kQuietLead] until the native stop is handled, or, when none
  // arrives, T + [kNativeAlarmDuration] + [kQuietTrail]. Before the window opens
  // the queue is told when it will ("expected"): a plain job that could still
  // be playing then waits too. Gesture jobs and alarm jobs are not held;
  // immediate cues are rejected, not deferred. Snooze off: no window.
  //
  // ONE episode per alarm: expecting -> open -> over. Everything that changes
  // it goes through [_syncQuietWindow]; everything that ends it through
  // [_resetQuiet], which ALWAYS withdraws the queue's expectation, closes the
  // window and cancels the timer. The episode is bounded by MONOTONIC time as
  // well as by the wall clock (a clock set back must not strand a hold).

  static const Duration kQuietLead = Duration(seconds: 10);

  /// The band's native alarm runs this long when nobody stops it.
  static const Duration kNativeAlarmDuration = Duration(seconds: 30);
  static const Duration kQuietTrail = Duration(seconds: 5);

  /// The longest plain pattern we expect to be playing. Snooze turned on, or an
  /// alarm armed or changed, less than [kQuietLead] + this before T gets no
  /// window for THAT alarm (a pattern may already be playing across it): the
  /// next alarm gets one. (Owner: a late overlap is an accepted, unlikely risk.)
  static const Duration kLongestPlainJob = Duration(seconds: 30);

  /// Slack on top of the planned length before the monotonic bound ends it.
  static const Duration kQuietSlack = Duration(seconds: 2);

  /// The alarm time (epoch seconds) of the episode in progress, whether its
  /// window is open, and the last alarm whose episode is over (never reopens).
  int? _quietEpoch;
  bool _quietOpen = false;
  bool _quietFired = false; // the native alarm fired inside this episode
  int? _quietDoneEpoch;
  Timer? _quietTimer;

  /// Monotonic reading by which the episode must be over, whatever the wall
  /// clock says.
  Duration _quietDeadline = Duration.zero;
  DateTime? _quietExpectedAt;
  String? _quietSeenConnection;

  /// Monotonic elapsed time (wall-clock changes do not move it). Tests only.
  @visibleForTesting
  Duration Function() debugMonotonic = () => _realMonotonic.elapsed;
  static final Stopwatch _realMonotonic = Stopwatch()..start();

  /// Tells the band queue when the next window opens (null: none). Forwarded
  /// every time while one is expected, so the queue re-reads its clock.
  void _expectQuiet(DateTime? at) {
    if (at == null && _quietExpectedAt == null) return;
    _quietExpectedAt = at;
    haptics.expectQuiet(at);
  }

  /// True while [unpair] runs: the forgotten band's alarm builds no episode.
  bool _unpairing = false;

  /// THE teardown: ends the episode. Withdraws the expectation, closes the
  /// window, cancels the timer. [done]: this alarm never gets another window.
  /// Safe in any state (and when the haptics service was never built).
  void _resetQuiet({bool done = false}) {
    _quietTimer?.cancel();
    _quietTimer = null;
    final epoch = _quietEpoch;
    if (done && epoch != null) _quietDoneEpoch = epoch;
    final wasOpen = _quietOpen;
    _quietEpoch = null;
    _quietOpen = false;
    _quietFired = false;
    if (_quietExpectedAt != null) {
      _quietExpectedAt = null;
      haptics.expectQuiet(null);
    }
    if (wasOpen) {
      haptics.endQuiet();
      _log('[snooze] quiet window closed.');
    }
  }

  /// Brings the episode in line with the clock, the armed alarm and the snooze
  /// switch, and sets a timer for its next edge. Idempotent. [change]: the call
  /// is a change the wearer or the band made (snooze switched on, an alarm
  /// armed or changed); loading at start-up and ticks are not.
  void _syncQuietWindow({bool change = false}) {
    if (_disposed) return;
    _quietTimer?.cancel();
    _quietTimer = null;
    if (!_snoozeOn) {
      _resetQuiet();
      return;
    }
    // The alarm changed under an expecting episode (or to another time under
    // an open one): it is over. A fired alarm leaves `alarmEpoch` null and
    // keeps its open window until the stop.
    final armed = alarmEpoch;
    if (_quietEpoch != null &&
        ((!_quietOpen && armed != _quietEpoch) ||
            (_quietOpen &&
                ((armed != null && armed != _quietEpoch) ||
                    (armed == null && !_quietFired))))) {
      _resetQuiet();
    }
    if (_unpairing) {
      _resetQuiet(); // a callback during unpair must not rebuild it
      return;
    }
    final epoch = _quietEpoch ?? armed;
    if (epoch == null || epoch == _quietDoneEpoch) {
      _resetQuiet();
      return;
    }
    final now = _wakeNow();
    final mono = debugMonotonic();
    final t = DateTime.fromMillisecondsSinceEpoch(epoch * 1000);
    final start = t.subtract(kQuietLead);
    final end = t.add(kNativeAlarmDuration + kQuietTrail);
    if (!now.isBefore(end) || (_quietEpoch != null && mono >= _quietDeadline)) {
      _resetQuiet(done: true); // ran its length, by either clock
      return;
    }
    if (_quietEpoch == null) {
      // A new episode. Too late to cover a pattern already playing?
      if (change && t.difference(now) < kQuietLead + kLongestPlainJob) {
        _quietDoneEpoch = epoch;
        _log('[snooze] the alarm at ${t.toIso8601String()} is too close for a '
            'quiet window: it applies from the next one.');
        return;
      }
      _quietEpoch = epoch;
      _quietDeadline = mono + end.difference(now) + kQuietSlack;
    }
    if (now.isBefore(start)) {
      _expectQuiet(start); // before closing: held jobs the window held stay
      if (_quietOpen) {
        _quietOpen = false; // the clock went back: not open now
        haptics.endQuiet();
      }
    } else if (!_quietOpen) {
      _quietExpectedAt = null; // beginQuiet clears the queue's expectation
      _quietOpen = true; // itself: withdrawing it first would let a job go
      haptics.beginQuiet();
      _log('[snooze] quiet window opened for the alarm at '
          '${t.toIso8601String()}: app patterns wait.');
    }
    final byMono = _quietDeadline - mono;
    final byWall = _quietOpen ? end.difference(now) : start.difference(now);
    _quietTimer = Timer(byWall < byMono ? byWall : byMono, _syncQuietWindow);
  }

  /// How long past its due time a fire that was never stopped (nothing heard)
  /// keeps its lease and backstop.
  static const Duration kSnoozeGuardGrace = Duration(minutes: 15);

  SnoozeController? _snooze;
  SnoozeSettings get _activeSnoozeSettings {
    final alarm=_pilotWakeOn?_pilotFiredAlarm:null;
    return alarm==null?_snoozeSettings:SnoozeSettings.clamped(enabled:alarm.snooze,minutes:alarm.snoozeMinutes,cap:alarm.maxSnoozes.clamp(1,20));
  }
  SnoozeSettings _snoozeSettings = const SnoozeSettings();

  /// Snooze runs only when the wearer switched it on AND the paired band can
  /// drive it (it reports how an alarm stopped: [Feature.alarmSnooze]). A
  /// preference kept from another band is inert on one that cannot.
  bool get _snoozeOn =>
      _activeSnoozeSettings.enabled && capabilities.has(Feature.alarmSnooze);

  /// Bumped whenever a snooze chain ends; a band job queued for an earlier
  /// chain is no longer wanted.
  int _snoozeChain = 0;

  /// The newest native alarm firing (events 57 and 58) in PHONE time, when it
  /// was received, and whether its strap clock was unset.
  DateTime? _nativeAlarmFiredAt;
  DateTime? _nativeFireReceivedAt;
  bool _nativeFireClockUnset = false;

  /// The current alarm lacked a believable strap clock somewhere (its fire or
  /// its stop): every one of its events is then timed by receipt.
  bool _alarmClockUnset = false;

  /// The fire stamp a VALID stop has already been taken for. A fire is the
  /// stop of AT MOST ONE termination. An `error`, or a termination stamped
  /// before the fire, never consumes it.
  DateTime? _consumedFireAt;

  /// strap RTC to phone: `phone = strap + driftSec` ([ClockRef]); 0 until the
  /// engine correlated the clocks.
  int get _driftSec => engine.clockRef?.driftSec ?? 0;

  DateTime _strapToPhone(DateTime strap) =>
      strap.add(Duration(seconds: _driftSec));

  /// Double taps already counted toward a dismissal, by event identity (the
  /// newest few): one event delivered twice is one tap. (The controller keeps
  /// its own, persisted with the window, for a replay after a restart.)
  final List<String> _snoozeTaps = [];

  bool _noteSnoozeTap(String identity) {
    if (_snoozeTaps.contains(identity)) return false;
    _snoozeTaps.add(identity);
    if (_snoozeTaps.length > 64) _snoozeTaps.removeAt(0);
    return true;
  }

  /// When a band double tap happened in PHONE time, and whether it is live. An
  /// unset strap clock (here, or on the alarm it answers) is receipt time.
  ({DateTime at, bool live}) _snoozeTapTime(StrapEvent e) {
    final received = e.receivedAt;
    if (e.tsEpoch < kMinPlausibleStrapEpoch) return (at: received, live: true);
    // A believable stamp says how old the tap is, also in receipt-time mode
    // (no ClockRef: drift 0): a tap from the band's flash is history and never
    // counts, however new its identity.
    final phone = _strapToPhone(e.strapTime);
    final age = received.difference(phone);
    final live = age <= kLiveEventWindow;
    if (_alarmClockUnset) return (at: received, live: live);
    return (at: age.isNegative ? received : phone, live: live);
  }

  /// A native alarm fired (EXECUTED 57 / 58): [stamp] is its phone time (receipt
  /// time when the strap clock was [unset]). Becomes the stamp a termination is
  /// correlated with, unless it is the same alarm's second event (already
  /// stopped) or older than what is known (a replayed event). A fire ends the
  /// Natural repeat OF ITS OWN WAKE only (T-1 min .. T+5 min), and with snooze
  /// on takes the band-prompt lease and the phone backstop at once.
  void _noteNativeFire(DateTime stamp, DateTime received, bool unset) {
    final used = _consumedFireAt;
    if (used != null) {
      final d = stamp.difference(used);
      if (d >= const Duration(minutes: -1) && d <= kSnoozeAlarmWindow) return;
    }
    final known = _nativeAlarmFiredAt;
    if (known != null && stamp.isBefore(known)) return;
    if (_quietEpoch != null) _quietFired = true;
    _nativeAlarmFiredAt = stamp;
    if(_pilotWakeOn){
      _pilotFiredAlarm=_pilotAlarms.where((a){
        final at=pilot.pilotPreviousAt(a,stamp.add(const Duration(seconds:30)));
        return at!=null&&stamp.difference(at).abs()<=const Duration(minutes:1);
      }).firstOrNull;
      if(_pilotFiredAlarm case final alarm?)pilotWake.noteFire(alarm,stamp,occurrence:pilot.pilotPreviousAt(alarm,stamp.add(const Duration(seconds:30))));
    }
    _nativeFireReceivedAt = received;
    _nativeFireClockUnset = unset;
    _alarmClockUnset = unset;
    _wakeOrchestrator.dismissNaturalRepeatForFire(stamp);
    if (_snoozeOn) _armFireGuard(stamp);
  }

  // ── the lease and the backstop ─────────────────────────────────────────────
  // A suspended phone cannot wake itself for a snooze, nor for the dismiss
  // window before one. From the native fire on (snooze on) the app holds:
  //  * the band's prompt lease (BandPromptPolicy: no longer than the snooze
  //    between prompts), so the band wakes the process in time; taken and
  //    released by re-planning the one prompt;
  //  * a phone notification at the due time, a backstop through
  //    [NotificationCenter] (an OS-scheduled slot, EXACT where Android allows
  //    it, not a Dart timer).
  // The due time is fire + window + snooze until a snooze exists, then the
  // snooze's own. Both go the moment the chain ends (dismissed, a wake
  // confirmed, cancelled, switched off), whatever the status says.

  /// fire + dismiss window + snooze length, while a fire has no snooze yet.
  DateTime? _fireGuardDue;

  /// When the phone backstop was last armed for (null: none is).
  DateTime? _snoozeBackstopFor;
  Future<void> _snoozeNotifTail = Future<void>.value();

  /// The controller has left idle for this alarm (so idle again means over).
  bool _guardEngaged = false;

  void _armFireGuard(DateTime fire) {
    final now = _wakeNow();
    final due = fire.add(_activeSnoozeSettings.window + _activeSnoozeSettings.snoozeFor);
    // A replayed old fire arms nothing.
    if (now.difference(fire) > kSnoozeAlarmWindow || !due.isAfter(now)) return;
    _fireGuardDue = due;
    _syncSnoozeGuard();
  }

  /// The due time the lease must cover, or null.
  DateTime? _guardDue() {
    if (!_snoozeOn) return null;
    final st = _snooze?.status.value;
    if (st != null &&
        st.until != null &&
        (st.phase == SnoozePhase.snoozed ||
            st.phase == SnoozePhase.reAlarming)) {
      return st.until;
    }
    return _fireGuardDue;
  }

  /// Brings the lease and the backstop in line with the state: arm, move or
  /// cancel. Arm and cancel run one after the other, so a quick end cannot be
  /// overtaken by the arming it follows.
  void _syncSnoozeGuard() {
    if (_disposed) return;
    final st = _snooze?.status.value;
    final idle = st == null || st.phase == SnoozePhase.idle;
    final g = _fireGuardDue;
    if (g != null && idle && _wakeNow().isAfter(g.add(kSnoozeGuardGrace))) {
      _fireGuardDue = null;
    }
    unawaited(_refreshHighFreqWakeWindow());
    final DateTime? target;
    if (!_snoozeOn) {
      target = null;
    } else if (st != null && st.phase == SnoozePhase.reAlarming) {
      target = _snoozeBackstopFor; // unchanged while it buzzes
    } else if (st != null && st.phase == SnoozePhase.snoozed) {
      target = st.until;
    } else {
      target = _fireGuardDue;
    }
    if (target == _snoozeBackstopFor) return;
    _snoozeBackstopFor = target;
    _snoozeNotifTail = _snoozeNotifTail.then((_) => target == null
        ? NotificationCenter.instance.cancelSnoozeBackstop()
        : NotificationCenter.instance.armSnoozeBackstop(target));
  }

  void _onSnoozeStatus() {
    if (_disposed) return;
    final st = _snooze?.status.value;
    if (st == null) return;
    if (st.phase != SnoozePhase.idle) {
      final fire = _snooze?.fireAt;
      if (fire != null) {
        wake.noteWakeAwaitingAck(fire.millisecondsSinceEpoch ~/ 1000, WakePath.alarm);
      }
      _guardEngaged = true;
    } else if (_guardEngaged) {
      _guardEngaged = false;
      _fireGuardDue = null;
      // ANY end of the chain (I'm up, a wake confirmed, a dismissal, the age
      // bound, ...) lands here: a band job queued for it is no longer wanted.
      _snoozeChain++;
    }
    if(st.phase==SnoozePhase.idle&&_pilotWakeOn)unawaited(_clearPilotSnoozeSlot());
    _syncSnoozeGuard();
  }

  /// The prompt the snooze asks of the band, or null when none is wanted.
  BandPromptRequest? _snoozePromptRequest() {
    final due = _guardDue();
    if (due == null) return null;
    return BandPromptRequest.snooze(
      now: _wakeNow(),
      due: due,
      snoozeLength: _activeSnoozeSettings.snoozeFor,
    );
  }

  /// Every end path: ends the chain silently, forgets the fire, releases the
  /// lease and cancels the backstop. Does not depend on the status (a fire the
  /// snooze never saw has a lease and a backstop too).
  Future<void> _endSnooze(String why) async {
    _snoozeChain++; // a re-alarm still queued for the band is dropped
    _resetQuiet(); // Cancel-all, unpair, switched off
    final had = _snooze != null ||
        _fireGuardDue != null ||
        _snoozeBackstopFor != null;
    if (!had) return;
    _log('[snooze] ended ($why).');
    _fireGuardDue = null;
    _guardEngaged = false;
    _nativeAlarmFiredAt = null;
    _consumedFireAt = null;
    try {
      await _snooze?.endSilently();
    } catch (e) {
      _log('[snooze] ending failed: $e');
    }
    _snoozeBackstopFor = null;
    _snoozeNotifTail = _snoozeNotifTail
        .then((_) => NotificationCenter.instance.cancelSnoozeBackstop());
    await _snoozeNotifTail;
    await _refreshHighFreqWakeWindow();
  }

  /// The snooze controller (built on first use from the debug* seams below,
  /// which must be set before that).
  SnoozeController get snooze => _snooze ??= _buildSnooze();
  Future<void> dismissPilotAlarm()=>_dismissPilotAlarm();
  Future<void> snoozePilotAlarm()async{
    final at=pilotWake.firedAt;if(!_pilotWakeOn||at==null||pilotWake.acknowledged)return;
    // Only sleep alarms snooze (kPilotAlarmCapabilities); workout and plain refuse here too.
    if(!(_pilotFiredAlarm??pilotWake.firedAlarm)!.type.capabilities.snooze)return;
    _nativeAlarmFiredAt??=at;
    await snooze.onAlarmStopped(AlarmStopCause.expired,at:_wakeNow(),fire:at);
  }

  SnoozeStore get _snoozeStore => debugSnoozeStore ?? const DbSnoozeStore();

  SnoozeController _buildSnooze() {
    final c = SnoozeController(
      now: _wakeNow,
      play: debugSnoozePlay ?? _playSnoozeHaptic,
      confirmedWake: debugSnoozeConfirmedWake ?? _snoozeConfirmedWake,
      recordEvidence: debugSnoozeEvidence ??
          (kind, at) async {
            if(_pilotWakeOn&&kind==WakeEvidenceKind.alarmAcknowledged)pilotWake.acknowledge();
            await _noteWake(kind, at);
          },
      store: _snoozeStore,
      settings: () => _activeSnoozeSettings,
      maximumSnoozes:()=>_pilotWakeOn?_pilotFiredAlarm?.maxSnoozes:null,
      knownFire: () => _nativeAlarmFiredAt,
      onRestoredChainOver: _dropDeadProcessBackstop,
      onSnoozeStarted:_pilotSnoozeStarted,
      log: _log,
    );
    c.status.addListener(_onSnoozeStatus);
    return c;
  }

  /// A restored chain was found over: this process does not know the backstop
  /// the dead one scheduled (its id is fixed), so it is cancelled outright.
  void _dropDeadProcessBackstop() {
    if (_disposed) return;
    _fireGuardDue = null;
    _snoozeBackstopFor = null;
    _snoozeNotifTail = _snoozeNotifTail
        .then((_) => NotificationCenter.instance.cancelSnoozeBackstop());
    unawaited(_refreshHighFreqWakeWindow());
  }

  SnoozeSettings get snoozeSettings => _snoozeSettings;

  /// Persist new settings (clamped); the controller reads them at each use.
  /// Switching snooze off ends a pending one silently.
  Future<void> setSnoozeSettings(SnoozeSettings s) async {
    final was = _snoozeSettings.enabled;
    _snoozeSettings = SnoozeSettings.clamped(
        enabled: s.enabled,
        requiredTaps: s.requiredTaps,
        windowMs: s.windowMs,
        minutes: s.minutes,
        cap: s.cap);
    notifyListeners();
    _syncQuietWindow(change: !was && _snoozeSettings.enabled);
    if (was && !_snoozeSettings.enabled) await _endSnooze('switched off');
    try {
      await _snoozeStore.saveSettings(_snoozeSettings);
    } catch (e) {
      _log('[snooze] saving the settings failed: $e');
    }
  }

  /// Whether Android lets this app set EXACT alarms (the snooze backstop's
  /// timing). Null off Android, where the question does not arise.
  Future<bool?> snoozeExactTiming() async =>
      defaultTargetPlatform == TargetPlatform.android
          ? NotificationService.instance.canScheduleExact()
          : null;

  /// Load the saved settings and resume a snooze that was pending when the app
  /// last stopped (when snooze is on; otherwise whatever it left is cleared).
  Future<void> _initSnooze() async {
    try {
      final loaded = await _snoozeStore.loadSettings();
      if (_disposed) return;
      _snoozeSettings = loaded;
      notifyListeners();
      _syncQuietWindow();
      if (!loaded.enabled) {
        if (await _snoozeStore.loadState() != null) {
          await _snoozeStore.saveState(null);
        }
        if (await _snoozeStore.loadWindow() != null) {
          await _snoozeStore.saveWindow(null);
        }
        return;
      }
      await snooze.resume();
    } catch (e) {
      _log('[snooze] resume failed: $e');
    }
  }

  /// Whether the wake confirmation belongs to THIS alarm's sleep: it counts
  /// only at or after the native fire ([kSnoozeConfirmLookback] of clock-skew
  /// slack before it). An earlier confirmation is the previous block's (the
  /// wearer was up, went back to sleep) and never suppresses the snooze:
  /// failing toward waking is fine. With no fire stamp known the answer is no.
  Future<bool> _snoozeConfirmedWake() async {
    final c = await _wakeStore.confirmedWakeSec();
    if (c == null) return false;
    final fire = _snooze?.fireAt ?? _nativeAlarmFiredAt;
    if (fire == null) return false;
    return !DateTime.fromMillisecondsSinceEpoch(c * 1000)
        .isBefore(fire.subtract(kSnoozeConfirmLookback));
  }

  /// A fire the snooze has not seen end yet (no stop heard): a wake confirmed
  /// meanwhile releases the lease and the backstop.
  Future<void> _checkFireGuard() async {
    if (!_snoozeOn || _fireGuardDue == null) return;
    final st = _snooze?.status.value;
    if (st != null && st.phase != SnoozePhase.idle) return;
    bool confirmed;
    try {
      confirmed = await _snoozeConfirmedWake();
    } catch (_) {
      confirmed = false;
    }
    if (confirmed) {
      _fireGuardDue = null;
      _log('[snooze] a wake was confirmed: the lease and backstop go.');
    }
    _syncSnoozeGuard();
  }

  bool _naturalRepeating() =>
      (debugNaturalRepeating ?? () => _wakeOrchestrator.isNaturalRepeating)();

  /// The engine's HAPTICS_TERMINATED hook: the cause, when the phone heard it,
  /// and the strap's own stamp of it (null: not believable).
  void _onHapticsTerminated(String cause, DateTime at, DateTime? bandAt) {
    if (_disposed) return;
    _handleHapticsTerminated(cause, at, bandAt: bandAt).catchError(
        (Object e) => _log('[snooze] handling the stop failed: $e'));
  }

  /// A termination is the native alarm's stop when it is VALID (the wearer's
  /// double tap, the alarm expiring, or an unreadable cause on a band that
  /// reports causes: fail toward waking; never an `error`), it is stamped at or
  /// after the fire (our own patterns are kept out of the way by the quiet
  /// window), it ended an alarm that fired just before
  /// ([kSnoozeAlarmWindow]; a stop delivered minutes late after a reconnect
  /// still correlates), in ONE clock domain, and that fire has not already
  /// been taken. Only then is the fire consumed. Natural Wake's repeat flag is
  /// not asked: a native fire takes precedence. The snooze is timed from the
  /// stop's own time.
  Future<void> _handleHapticsTerminated(String cause, DateTime receivedAt,
      {DateTime? bandAt}) async {
    if (!_snoozeOn) return;
    final fired = _nativeAlarmFiredAt;
    if (fired == null) {
      _log('[snooze] stop ($cause) with no native alarm having fired: not an '
          'alarm stop.');
      return;
    }
    if (_consumedFireAt == fired) {
      _log('[snooze] stop ($cause): that alarm\'s stop was already taken.');
      return;
    }
    var parsed = AlarmStopCause.parse(cause);
    if (parsed == AlarmStopCause.error) {
      if (cause != 'error' && device.generation != 'gen4') {
        // A band that reports the cause but sent one we cannot read: the alarm
        // did stop, and nobody knows the wearer is up. Fail toward waking.
        _log('[snooze] unreadable stop cause "$cause": treated as an expiry.');
        parsed = AlarmStopCause.expired;
      } else {
        _log('[snooze] stop ($cause) is an error, not a stop: the fire stays '
            'open.');
        return;
      }
    }
    // One clock domain. An unset strap clock on the fire or on the stop means
    // receipt time for both (and for the taps that follow).
    final unset = bandAt == null || _nativeFireClockUnset;
    final fire = unset ? (_nativeFireReceivedAt ?? fired) : fired;
    final stop = unset ? receivedAt : _strapToPhone(bandAt);
    // The alarm's stop is the first valid termination at or after the fire: one
    // stamped before it ended something else (the quiet window keeps our own
    // patterns from overlapping the alarm, so there is nothing to attribute to
    // the app). In receipt-time mode both are receipt times.
    final since = stop.difference(fire);
    if (since > kSnoozeAlarmWindow || since.isNegative) {
      _log('[snooze] stop ($cause) ${since.inSeconds} s from the native alarm: '
          'not its stop.');
      return;
    }
    _consumedFireAt = fired;
    _alarmClockUnset = unset;
    // The native stop is handled: our patterns may play. Whether or not the
    // window had opened yet, this alarm's is over.
    _quietEpoch ??= alarmEpoch;
    _resetQuiet(done: true);
    await snooze.onAlarmStopped(parsed, at: stop, fire: fire);
    if (snooze.status.value.phase == SnoozePhase.idle) {
      // Confirmed awake (or ended at once): nothing is pending any more.
      _guardEngaged = false;
      _fireGuardDue = null;
      _syncSnoozeGuard();
    }
  }

  /// Plays a snooze slot through the shared band queue, the way every other
  /// band alert goes (AlertDispatcher, band only, never held back by quiet
  /// hours: it is an alarm). The re-alarm carries its escalating notes, unless
  /// the wearer put a pattern of their own on the slot. True when the band took
  /// it. ONLY the re-alarm is an alarm job (never held for the command window);
  /// the confirm, dismiss and cancel cues are plain jobs and wait for room.
  Future<bool> _playSnoozeHaptic(String slot,
      {List<PatternEntry>? notes, void Function()? onFirstWrite}) async {
    if (_disposed) return false;
    if(_pilotWakeOn&&(_pilotFiredAlarm??pilotWake.firedAlarm)?.band==false){if(slot==kAlarmReAlarmKey)return _playPilotPhoneSnooze();return true;}
    BuzzSequence? seq;
    if (slot == kAlarmReAlarmKey && notes != null) {
      final own = gestureCues.patternFor?.call(slot);
      final seeded = const SnoozeSchedule().reAlarmCode(1);
      seq = own != null && own.notes != seeded
          ? own
          : alarmSequenceFromNotes(notes.join(' '), id: systemPatternId(slot));
    }
    // Source time and the dispatcher's freshness check share one clock.
    final now = _wakeNow();
    final reAlarm = slot == kAlarmReAlarmKey;
    // The chain this belongs to: once it ends (switched off, Cancel-all,
    // unpaired) a job still waiting in the band queue is dropped, never written.
    final chain = _snoozeChain;
    bool wanted() {
      if (_disposed || !_snoozeOn || chain != _snoozeChain) return false;
      if (!reAlarm) return true;
      // A re-alarm that would start at or past fire + 3 h (it waited in the
      // queue) is a phantom.
      final f = _snooze?.fireAt ?? _nativeAlarmFiredAt;
      return f == null || _wakeNow().isBefore(f.add(kSnoozeMaxAge));
    }
    final overs = <Future<void>>[];
    Future<BuzzDelivery> deliver() => seq != null
        ? haptics.deliver(seq, onFirstWrite: onFirstWrite)
        : gestureCues.slot(slot, onFirstWrite: onFirstWrite);
    if(_pilotWakeOn&&_pilotFiredAlarm!=null&&reAlarm){
      final alarm=_pilotFiredAlarm!;
      seq=BuzzSequence(pilot.snoozeOffsets(alarm.chaos,_snooze?.status.value.snoozeCount??1,math.Random()));
    }
    final o = await _dispatchBandAlert(
      'wake',
      transportTargets: const {'band'},
      deliver: (_, _) async => _disposed
          ? BuzzDelivery.rejected
          : haptics.asObserved(
              overs.add,
              () => haptics.asWanted(wanted,
                  () => reAlarm ? haptics.asAlarm(deliver) : deliver())),
      deliverTimeout: seq != null
          ? haptics.sequenceTimeout(seq)
          : const Duration(seconds: 30),
      sequence: seq,
      eventId: 'snooze:$slot:${now.microsecondsSinceEpoch}',
      sourceTime: now,
    );
    final taken = o.targets.contains('band');
    // The re-alarm is over when the band is done with it (its ended event or
    // the settle time): the controller's tap window runs from then, not from
    // the last write.
    if (taken && reAlarm && !_disposed) await Future.wait(overs);
    return taken;
  }

  /// Replace what plays a slot. Tests only; set before [snooze] is first read.
  @visibleForTesting
  SnoozeHapticPlay? debugSnoozePlay;

  /// Replace the confirmed-wake probe. Tests only.
  @visibleForTesting
  Future<bool> Function()? debugSnoozeConfirmedWake;

  /// Replace the evidence recorder (default: the wake recorder). Tests only.
  @visibleForTesting
  SnoozeEvidence? debugSnoozeEvidence;

  /// Replace the store (default: [DbSnoozeStore]). Tests only.
  @visibleForTesting
  SnoozeStore? debugSnoozeStore;

  /// Replace "Natural Wake is repeating" (default: the orchestrator's). Tests
  /// only.
  @visibleForTesting
  bool Function()? debugNaturalRepeating;

  /// What the engine's HAPTICS_TERMINATED hook runs: [cause] is the engine's
  /// string. Tests only.
  @visibleForTesting
  Future<void> debugOnHapticsTerminated(String cause,
          {DateTime? at, DateTime? bandAt}) =>
      _handleHapticsTerminated(cause, at ?? _wakeNow(), bandAt: bandAt);

  /// Tick the wake side the way the 30 s keep-alive does. Tests only.
  @visibleForTesting
  Future<void> debugKeepAliveTick() => _checkSmartWake();

  /// One pass of the band-prompt decision. Tests only.
  @visibleForTesting
  Future<void> debugRefreshHighFreqWakeWindow() => _refreshHighFreqWakeWindow();

  @visibleForTesting
  set debugBackground(bool v) => _background = v;

  /// The armed epoch (unix sec) the LEGACY Smart Wake Window early-fire already
  /// ran for, so a re-arm of the SAME occurrence on every 30 s tick does not
  /// buzz the band again once light sleep is first seen.
  int? _smartWakeFiredForEpoch;

  /// The engine's 30 s keep-alive tick (no second timer). Hands the armed
  /// wake to the orchestrator, which decides whether anything is due. While a
  /// Smart Wake user's upgrade explanation is pending, Natural stays inactive
  /// and the old light-sleep heuristic keeps doing what they signed up for.
  Future<void> _checkSmartWake() async {
    if(_pilotWakeOn){
      try{await pilotWake.tick(now:_wakeNow(),connected:isConnected,alarms:_pilotAlarms,snoozed:_snooze?.status.value.phase==SnoozePhase.snoozed);}
      catch(e){_log('[pilot wake] tick failed: $e');}
    }
    // The main alarm's snooze first: a pending snooze or dismiss window must
    // not wait on anything below that can return early (no wake plan armed, no
    // link). It never throws.
    try {
      _syncQuietWindow();
      await _snooze?.tick();
      await _checkFireGuard();
    } catch (e) {
      _log('[snooze] tick failed: $e');
    }
    try {
      if (!isConnected) return;
      _ensureNextAlarmArmed();
      _ensureWakeCollection();
      var plan = _currentWakePlan();
      if (plan == null) return;
      // No saved expected schedule: the night's DETECTED sleep onset (the
      // persisted derive candidate) says how long they have slept so far. None
      // detectable leaves it null and the early wake is not held back — never
      // a guessed onset.
      if (plan.naturalMinutes > 0 && plan.expectedSchedule == null) {
        plan = plan.withSleepOnset(await loadDetectedSleepOnset(plan.wakeAt));
      }
      if (!_pilotWakeOn&&wake.legacySmartWakeActive) await _checkLegacySmartWake(plan.wakeAt);
      // With neither feature on there is nothing to orchestrate: the existing
      // arm engine already keeps the native alarm armed.
      if (plan.configuration == WakeConfiguration.neither &&
          !wake.legacySmartWakeActive) {
        return;
      }
      final out = await _wakeOrchestrator.tick(plan);
      _logWakeTick(plan, out);
      if (out.naturalFired) _releaseWakeCollection(plan.wakeSec);
    } catch (e) {
      _log('[wake] tick failed (fallback alarm is unaffected): $e');
    }
  }

  /// The wake tick's decisions otherwise live only in the database trace; the
  /// sync log is what survives a field report. One line per CHANGE (the tick
  /// runs every 30 s all night), never one per tick.
  String? _lastWakeTickSig;

  /// Ticks that reached the change filter (not closed, not coalesced), so a
  /// test can tell the filter's suppression from the orchestrator's.
  @visibleForTesting
  int debugWakeTicksLogged = 0;

  void _logWakeTick(WakePlanInput plan, WakeTickOutcome out) {
    if (out.closed || out.coalesced) return;
    debugWakeTicksLogged++;
    final sig = '${plan.wakeSec}|${out.natural?.name}|${out.naturalFired}|'
        '${out.gradualStepFired}|${plan.expectedSchedule != null}|'
        '${plan.sleepOnset != null}';
    if (sig == _lastWakeTickSig) return;
    _lastWakeTickSig = sig;
    _log('[wake] tick: wakeAt=${plan.wakeAt.toIso8601String()} '
        'natural=${plan.naturalMinutes}min reason=${out.natural?.name ?? '-'} '
        'fired=${out.naturalFired} gradualStep=${out.gradualStepFired ?? '-'} '
        'schedule=${plan.expectedSchedule != null} '
        'onset=${plan.sleepOnset?.toIso8601String() ?? '-'} '
        'connected=$isConnected background=$_background');
  }

  // ── the alarm must not wait for a connect ──────────────────────────────────
  // The schedule is armed on a connect, a sync burst, a foreground resume and a
  // Save. Once an occurrence has fired (or was missed), a link that simply
  // stays up in the background produces none of those, so tomorrow's alarm
  // would stay unarmed until someone opens the app. The 30 s keep-alive tick
  // runs exactly then, so it closes the gap: with nothing armed in the future
  // and a day switched on, it asks for the next occurrence through the same
  // single flight as every other arm. No derive, power mode or foreground state
  // is involved. Throttled so a band that keeps refusing is not hammered.
  DateTime? _lastTickArmCheckAt;
  static const Duration _tickArmCheckGap = Duration(minutes: 2);

  void _ensureNextAlarmArmed() {
    final now = DateTime.now();
    final epoch = alarmEpoch;
    if (epoch != null && epoch * 1000 > now.millisecondsSinceEpoch) return;
    if (!_schedule.any((e) => e.enabled)) return;
    final last = _lastTickArmCheckAt;
    if (last != null && now.difference(last) < _tickArmCheckGap) return;
    _lastTickArmCheckAt = now;
    _log('[alarm] keep-alive: no future alarm is armed — arming the next '
        'scheduled occurrence.');
    unawaited(_armNextAlarmOccurrence());
  }

  /// Keep the band's high-frequency prompt running for the whole span in which
  /// Natural Wake needs fresh 1 Hz rows: from [naturalCollectionLead] before T
  /// to T. The plan is normally refreshed on connect and every 25-30 min in the
  /// background, so a window that ended early (a habitual wake time before the
  /// alarm) or a lease that lapsed would leave a gap in exactly the data the
  /// stager reads. Here a tick in that span with no prompt running, or one
  /// about to lapse, refreshes the plan (coalesced; an unchanged plan writes
  /// nothing). Never reads the power mode: the window is the user's request.
  DateTime? _lastWakeCollectionCheckAt;

  void _ensureWakeCollection() {
    if (!wake.naturalEnabled) return;
    final planned = plannedCollectionWindow(
      epoch: alarmEpoch,
      schedule: _schedule,
      upgrade: wake.runningUpgradeState,
    );
    if (planned == null) return;
    final wakeAt = planned.windowEnd;
    final epoch = wakeAt.millisecondsSinceEpoch ~/ 1000;
    if (_wakeCollectionDoneEpoch == epoch) return;
    final now = DateTime.now();
    final from = wakeAt.subtract(naturalCollectionLead(planned.minutes + 10));
    if (now.isBefore(from) || !now.isBefore(wakeAt)) return;
    final until = engine.highFreqUntil;
    // Only a wake-window lease (61 s prompts) collects for the stager. The iOS
    // background keep-alive lease prompts every 900 s: it can run past the
    // alarm without covering the window, so it must not suppress the request.
    final reason = engine.highFreqReason;
    final covered = until != null &&
        reason != null &&
        reason != kIosBackgroundPromptReason &&
        until.isAfter(now.add(const Duration(minutes: 3))) &&
        !until.isBefore(wakeAt);
    if (covered) return;
    final last = _lastWakeCollectionCheckAt;
    if (last != null && now.difference(last) < const Duration(minutes: 2)) return;
    _lastWakeCollectionCheckAt = now;
    unawaited(_refreshHighFreqWakeWindow());
  }

  /// The occurrence (unix s) whose Natural Wake has fired or been acknowledged:
  /// its collection is finished and the prompt is released, see
  /// [_refreshHighFreqWakeWindowOnce].
  int? _wakeCollectionDoneEpoch;

  /// The pre-split Smart Wake heuristic (state/smart_wake.dart), kept ONLY for
  /// users whose upgrade explanation is pending. Same safety argument as
  /// before: it can only add an early buzz and never touches the arm.
  final _legacySmartWake = LegacySmartWake();
  @visibleForTesting
  Future<void> debugCheckLegacySmartWake(DateTime end) => _checkLegacySmartWake(end);

  Future<void> _checkLegacySmartWake(DateTime windowEnd) async {
    final epoch = windowEnd.millisecondsSinceEpoch ~/ 1000;
    final armGen = _armGeneration;
    bool stillCurrent() => !_disposed && isConnected &&
        _armGeneration == armGen && alarmEpoch == epoch;
    if (!stillCurrent() || epoch == _smartWakeFiredForEpoch) return;
    final armed = armedSmartWakeWindow(epoch: epoch, schedule: _schedule);
    if (armed == null) return;
    final now = _wakeNow();
    if (!inSmartWakeWindow(
        windowEnd: armed.windowEnd, minutes: armed.minutes, now: now)) {
      return;
    }
    final detected = await _legacySmartWake.detected(now,windowEnd,sleepOperations.schedule);
    if (!detected || !stillCurrent() || epoch == _smartWakeFiredForEpoch) return;
    _smartWakeFiredForEpoch = epoch;
    // Main #630: durability precedes delivery, and each await can retire this arm.
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt('smart_wake_fired_epoch', epoch);
    } catch (e) {
      _log('[smart-wake] persisting the fired latch failed: $e');
    }
    if (!stillCurrent()) {
      if (_smartWakeFiredForEpoch == epoch) _smartWakeFiredForEpoch = null;
      try {
        final prefs = await SharedPreferences.getInstance();
        if (prefs.getInt('smart_wake_fired_epoch') == epoch) {
          await prefs.remove('smart_wake_fired_epoch');
        }
      } catch (_) { /* best effort */ }
      return;
    }
    await _dispatchBandAlert('wake',
        deliver: (rhythm, runAlarm) =>
            WakeHaptics(haptics).natural(runAlarm: runAlarm),
        deliverTimeout: const Duration(seconds: 30),
        eventId: 'wake:$epoch', sourceTime: now);
    _log('[smart-wake] light sleep detected inside the window — early buzz.');
  }

  /// Whether the currently-armed alarm — from either source, the schedule
  /// engine or a still-live manual arm — fires during tonight's upcoming
  /// overnight sleep. Feeds the 7pm "no alarm set for tonight" check
  /// (Feature 2.2): the honest, real armed state, not merely that today's
  /// schedule row happens to be enabled — a slot that never latched is not
  /// something this may claim is armed. Delegates to the pure
  /// [alarmArmsTonight], whose window is "after now, before noon tomorrow" —
  /// a wake alarm armed tonight for tomorrow morning still counts, unlike a
  /// same-calendar-date check would (see PR #329).
  bool get _alarmArmedTonight {
    final epoch = alarmEpoch;
    if (!alarmArmsTonight(epoch, DateTime.now())) return false;
    // The window match alone isn't enough — an epoch that was WRITTEN but
    // never actually latched (headless failure, or the write is still inside
    // its grace window with no confirmation yet) must not suppress the 7pm
    // check; that gap is exactly what this check exists to catch (CodeRabbit
    // review, PR #329).
    if (_alarm.targetEpoch != epoch) return false;
    return _alarm.confirmed ||
        _alarm.isPending(DateTime.now().millisecondsSinceEpoch);
  }

  // ── alarm confirmation state machine ────────────────────────────────────────
  // The strap CONFIRMS an alarm actually latched via event 56 (ALARM_SET) and
  // reports firing via 57/58 (+60). This replaces the parked GET_ALARM readback
  // as display truth: we no longer guess from an unconfirmed readback — we know.
  // The transitions live in the pure, unit-testable [AlarmConfirmation]; AppState
  // just wires the strap event stream + persistence + the fired notification.
  AlarmConfirmation _alarm = AlarmConfirmation();
  Timer? _alarmGraceTimer;
  // Event 56 is a one-shot BLE notification — if that single packet gets
  // dropped by an ordinary momentary disconnect right after the write (the
  // band DID latch the alarm), there is no retry/re-poll for it and the
  // GET_ALARM readback fallback is parked (unconfirmed format), so the app had
  // no way to ever clear the "unconfirmed" warning short of the user
  // re-sending the whole alarm. One silent, automatic re-arm covers that
  // common case; only a still-unconfirmed retry falls through to the warning.
  bool _alarmAutoRetried = false;

  /// The strap emitted ALARM_SET (event 56) — the alarm is confirmed armed.
  bool get alarmConfirmed => _alarm.confirmed;

  /// When the strap last reported firing the alarm (event 57). The
  /// fired alarm is cleared and the next one armed straight away, so without
  /// this the screen just swaps times and a real fire reads like a fault.
  DateTime? get alarmFiredAt => _alarmFiredAt;
  DateTime? _alarmFiredAt;
  /// The grace window passed without a confirmation and the app wrote the same
  /// alarm once more; still unconfirmed. The Save header says so (M).
  bool get alarmResentUnconfirmed =>
      _alarmAutoRetried && _alarm.targetEpoch != null && !_alarm.confirmed;

  /// Shorten the confirmation grace window. Tests only.
  @visibleForTesting
  void debugSetAlarmGraceMs(int ms) => _alarm = AlarmConfirmation(graceMs: ms);

  /// A SET was written but not yet confirmed, still inside the grace window —
  /// the UI shows a neutral "Setting alarm…" state.
  bool get alarmPending =>
      _alarm.isPending(DateTime.now().millisecondsSinceEpoch);

  Future<void> setAlarm(DateTime when) async {
    if (!isConnected) throw Exception('Connect your band first.');
    // Pass the DateTime through so the engine computes REAL sub-seconds for the
    // rich 20-byte firing form (a hardcoded 0 subsec would still fire, but the
    // engine owns the exact on-wire layout). Persist the wall instant the
    // engine reports armed (null = write never reached the band).
    final armedFor = paired?.remoteId;
    final armed = await _writeAlarm(when);
    if (armed == null) {
      // Do NOT persist or start the confirmation machine, or we'd strand a
      // phantom alarm "waiting for the strap to confirm" that can never fire.
      // Null now covers two cases: the write never left the phone, and the
      // strap answered and REFUSED the alarm. Both mean the band holds no alarm, so both
      // must stay out of persistence; the engine log says which one it was.
      _log('[alarm] the band did not take the alarm — not persisting.');
      // Neutral on purpose: null covers both a write that never left the
      // phone and an explicit refusal — the engine log says which.
      throw Exception('Alarm not set');
    }
    await _onArmed(armed, armed.millisecondsSinceEpoch ~/ 1000, armedFor: armedFor);
  }

  /// Shared bookkeeping for anything that just armed the band: optimistic
  /// display, the confirmation machine, the persisted epoch, and the grace
  /// timer. [setAlarm] (an explicit write) and [_armNextAlarmOccurrence] (the
  /// schedule engine) both funnel through here so the two can never drift
  /// apart on what "armed" means.
  Future<void> _onArmed(DateTime when, int epoch,
      {bool isRetry = false, required String? armedFor}) async {
    if (armedFor != paired?.remoteId) return;
    // An event 56 that beat the write's reply (see [_pendingArm]) is the
    // confirmation of THIS arm: keep it instead of resetting it.
    final pending = _pendingArm;
    if (pending != null && (pending.generation != _armGeneration ||
        pending.remoteId != paired?.remoteId)) { return; }
    final gen = ++_armGeneration;
    final early = pending != null && pending.epoch == epoch &&
        (pending.confirmedEarly || pending.echoed);
    _pendingArm = null;
    _savedAlarm = epoch;
    device.alarmEpoch = epoch; // optimistic display
    if (_quietDoneEpoch == epoch) _quietDoneEpoch = null; // a new arm
    _syncQuietWindow(change: true);
    // The REAL arm time, persisted below: it is the floor the replay gate holds
    // a strap event 56 against after a relaunch (see [_seedAlarmFromPrefs]).
    final setAtMs = DateTime.now().millisecondsSinceEpoch;
    _alarm.set(epoch, setAtMs); // await event 56
    if (early) _alarm.confirmed = true;
    if (!isRetry) _alarmGraceExtensions = 0;
    if (!isRetry) _alarmAutoRetried = false; // a fresh arm gets its one retry
    final prefs = await SharedPreferences.getInstance();
    if (_disposed || _armGeneration != gen) return;
    if (!await saveArmedAlarmEpoch(prefs, epoch, paired?.remoteId,
        stillCurrent: () => !_disposed && _armGeneration == gen)) { return; }
    if (_disposed || _armGeneration != gen) return;
    await prefs.setInt('alarm_set_at_ms', setAtMs);
    if (_disposed || _armGeneration != gen) return;
    // Not confirmed yet unless event 56 already came — it (below, in
    // _handleAlarmEvent) flips this otherwise.
    await prefs.setBool('alarm_epoch_confirmed', early);
    if (_disposed || _armGeneration != gen) return;
    if (early) {
      await _finishEchoConfirmed(prefs, gen);
      return;
    }
    // The alert timers below live in memory only; this lets a relaunch
    // still send the critical alert if the process dies before it goes out.
    // A confirmed arm is skipped there (alarmLatchAlertResumeDelay).
    await prefs.setStringList('alarm_latch_alert', [
      '$epoch',
      '${alarmLatchAlertAtMs(DateTime.now().millisecondsSinceEpoch, _alarm.graceMs)}',
    ]);
    if (_disposed || _armGeneration != gen) return;
    _armAlarmGraceTimer(when);
    notifyListeners();
  }

  /// (Re)arm the "grace window elapsed" timer. One helper so the grace
  /// duration and the retry wiring can't drift between the two call sites.
  void _armAlarmGraceTimer(DateTime when) {
    _alarmGraceTimer?.cancel();
    // Fires just AFTER the window closes (D20.2: upstream's early-fire
    // "Setting alarm…" hint is not ported). The retry goes through the arm
    // flight either way; firing early only raced the arm that started it.
    _alarmGraceTimer = Timer(
      Duration(milliseconds: _alarm.graceMs + 250),
      () => unawaited(_onAlarmGraceElapsed(when)),
    );
  }

  /// Every retry is spent and 56 still hasn't come. While connected a slow
  /// strap can still confirm, so the critical alert waits; [_handleAlarmEvent]
  /// cancels this timer when 56 lands, and the alert re-checks confirmation.
  void _escalateAlarmLatchFailed(int epoch) {
    // A retry that resumes after a newer arm must not cancel that arm's timer.
    if (_savedAlarm != epoch) return;
    _alarmGraceTimer?.cancel();
    _alarmGraceTimer = Timer(alarmLatchAlertDelay(connected: isConnected), () {
      if (!_disposed) unawaited(_notifyAlarmLatchFailed(epoch));
    });
  }

  /// Grace window elapsed with no event 56. Before showing the soft warning,
  /// try ONE silent re-arm — if the strap really did latch it and only the
  /// confirmation notification was dropped, this re-send gives it a second
  /// chance to confirm without the user having to notice or do anything.
  Future<void> _onAlarmGraceElapsed(DateTime when) async {
    if (_disposed || _alarm.confirmed) return;
    final epoch = when.millisecondsSinceEpoch ~/ 1000;
    // A newer alarm was armed while this timer was pending — that set owns the
    // confirmation machine now; retrying the stale time would clobber it.
    if (_savedAlarm != epoch) return;
    // Never write while another arm is in flight (N). Wait for it, then look
    // again: it may have re-armed (its own grace timer owns the confirmation),
    // or the alarm may have been confirmed or replaced meanwhile.
    final inFlight = _armFlight;
    if (inFlight != null) {
      await inFlight;
      if (_disposed || _alarm.confirmed || _savedAlarm != epoch) return;
      if (_alarmGraceTimer?.isActive ?? false) return;
    }
    // A running offload holds the strap's events back, so silence now says
    // nothing about whether the arm latched, and a re-send would only add
    // traffic to the busy link. Wait another window instead.
    if (isConnected &&
        engine.offloadActive &&
        _alarmGraceExtensions < _maxAlarmGraceExtensions) {
      _alarmGraceExtensions++;
      // The persisted deadline must move with the window, or a relaunch inside
      // it resumes the old one and warns during the extension.
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      _alarm.set(epoch, nowMs);
      final gen = _armGeneration;
      // A newer arm (even of the same epoch) or a confirmation may land
      // during any await below; a re-arm restamps `setAtMs`.
      bool stale() =>
          _disposed ||
          _armGeneration != gen ||
          _savedAlarm != epoch ||
          _alarm.confirmed ||
          _alarm.setAtMs != nowMs;
      unawaited(SharedPreferences.getInstance().then((p) async {
        if (stale()) return;
        await p.setStringList('alarm_latch_alert',
            ['$epoch', '${alarmLatchAlertAtMs(nowMs, _alarm.graceMs)}']);
        if (stale()) return;
        await p.setStringList(
            'alarm_pending_until', ['$epoch', '${nowMs + _alarm.graceMs}']);
      }));
      _armAlarmGraceTimer(when);
      notifyListeners();
      return;
    }
    if (_alarmAutoRetried || !isConnected) {
      notifyListeners();
      _escalateAlarmLatchFailed(epoch);
      return;
    }
    _alarmAutoRetried = true;
    // The single retry is a pass of the same flight as every other arm. If
    // another arm took the flight first, this retry did not run and is not
    // spent: that arm's own grace timer now owns the confirmation.
    var sent = false;
    final retryGen = _armGeneration;
    final report = await _joinArmFlight(() async {
      sent = true;
      try {
        // gen5 made setAlarm return the armed instant (null = the write never
        // reached the band) where it used to return a bool.
        final armedFor = paired?.remoteId;
    final armed = await _writeAlarm(when);
        if (armed == null) {
          return const AlarmArmReport(
              error: 'the band did not take the alarm. Try again');
        }
        await _onArmed(armed, epoch, isRetry: true, armedFor: armedFor);
        return const AlarmArmReport(wrote: true, awaitsConfirmation: true);
      } catch (e) {
        _log('[alarm] auto-retry re-arm failed: $e');
        return AlarmArmReport(error: e);
      }
    });
    if (_disposed || (!sent && _armGeneration != retryGen)) return;
    if (!sent) {
      _alarmAutoRetried = false;
      return;
    }
    // The write itself never landed, so the one retry was not actually spent —
    // give it back rather than latching this alarm out of any future retry.
    if (report.failed) _alarmAutoRetried = false;
    // dispose() ran while the write was in flight — do NOT create a timer it
    // no longer has any chance to cancel (it would keep poking a torn-down
    // engine on every fire).
    if (_disposed) return;
    // Landed: [_onArmed] restarted the grace window (or recorded an early
    // confirmation), so the confirmation machine is already current.
    if (!report.failed) return;
    notifyListeners();
    _escalateAlarmLatchFailed(epoch);
  }

  /// The "alarm not confirmed" safety notification (Feature 2.1): fires once
  /// per armed epoch, only once every retry this grace window can offer is
  /// exhausted and the strap still never confirmed. Respects its own toggle
  /// (default ON). Its explicit alarmLatchFailed rule is a wake alert and
  /// passes quiet/sleep checks. Critical priority alone grants no exemption.
  Future<void> _notifyAlarmLatchFailed(int epoch) async {
    try {
      final prefs = await NotificationPrefs.load();
      if (!alarmLatchFailed(_alarm, epoch,
          enabled: prefs.alarmLatchFailedEnabled)) {
        return;
      }
      await NotificationCenter.instance.emit(NotificationEvent(
        dedupeKey: 'alarm_latch_failed:$epoch',
        category: NotifCategory.device,
        priority: NotifPriority.critical,
        title: 'Alarm not confirmed',
        body: 'The band did not confirm this alarm. Check the strap.',
        date: todayLabel(),
        route: kRouteAlarm,
        osId: NotificationService.idAlarmLatchFailed,
      ), ruleId: 'alarmLatchFailed');
    } catch (e) {
      _log('[alarm] latch-failure notification skipped: $e');
    }
  }

  /// Fire the strap's alarm haptics immediately — a "test buzz" so the user can
  /// confirm the band actually fires before trusting the scheduled wake.
  Future<void> testAlarmBuzz() async {
    if (!isConnected) throw Exception('Connect your band first.');
    final r = await _userBuzz(() async {
      return await engine.runAlarm();
    });
    if (!r.targets.contains('band')) {
      throw Exception(userBuzzFailureMessage(r.suppressionReason));
    }
  }

  Future<void> testBuzzPattern(int pattern) async {
    if (!isConnected) throw Exception('Connect your band first.');
    final r = await _userBuzz(() async {
      await engine.buzzPattern(pattern);
      return true;
    });
    if (!r.targets.contains('band')) {
      throw Exception(userBuzzFailureMessage(r.suppressionReason));
    }
  }

  /// One band buzz the user asked for with a button (test buzz, find my strap).
  /// Still an [alertDispatcher] delivery (own rule, unique event), so it cannot
  /// bypass the band-support checks or race a real alert's claim, and a write
  /// that never answers gives up at the dispatcher's deadline. No quiet hours
  /// or sleep hold: the user asked for it, so it is not an alert.
  Future<AlertDeliveryOutcome> _userBuzz(Future<bool> Function() transport) async {
    final now = DateTime.now();
    return alertDispatcher.dispatch(
      kBuzzPreviewRule,
      eventId: 'user:${now.microsecondsSinceEpoch}',
      sourceTime: now,
      historical: false,
      bandTransport: () async =>
          await haptics.runJob(1, (job) async {
            return await job.write(transport)
                ? BuzzDelivery.complete
                : BuzzDelivery.rejected;
          }) ==
          BuzzDelivery.complete,
    );
  }

  /// Pulse the strap so it can be heard/felt during a find-my-strap hunt.
  /// Unlike [testAlarmBuzz] this NEVER throws — the hunt screen fires it on a
  /// timer and a momentary disconnect must not surface as an error dialog.
  Future<void> buzzBand() async {
    if (!isConnected) return;
    try {
      final r = await _userBuzz(() async {
        await engine.buzz();
        return true;
      });
      if (!r.targets.contains('band')) {
        _log('[find] buzz not sent: ${userBuzzFailureMessage(r.suppressionReason)}');
      }
    } catch (_) {
      // Best-effort by design: the next tick will try again.
    }
  }

  /// The UI's "Cancel-all": DISABLE_ALARM on the band, and clear the whole
  /// weekly schedule — not just the currently-armed instant — so nothing left
  /// in `alarm_schedule` can silently re-arm this on the next connect/sync.
  Future<void> disableAlarm() async {
    if (!isConnected) throw Exception('Connect to your strap first');
    // Cancels run one after another, and [_disableInFlight] is always the
    // last one queued, so a save waits behind every cancel started before it.
    final previous = _disableInFlight;
    final done = Completer<void>();
    _disableInFlight = done.future;
    try {
      if (previous != null) await previous;
      await _endSnooze('Cancel-all');
      await _disableAlarmNow();
    } finally {
      if (identical(_disableInFlight, done.future)) _disableInFlight = null;
      done.complete();
    }
  }

  /// Retained name for the UI's "clear alarm" affordance — delegates to
  /// [disableAlarm] (the DISABLE_ALARM opcode).
  Future<void> clearAlarm() => disableAlarm();

  /// Strap alarm-lifecycle events (56 set / 57 fired / 58 buzz / 59 disabled). This is
  /// the authoritative confirmation the SET write actually took. The edge DOES see
  /// the protocol EventId names (strapDrivenAlarmSet == 56, …); the pure state
  /// machine matches the raw ids so it stays dependency-free.
  void _handleAlarmEvent(int id, int ts, {String? hex, bool bodyVerified = true}) {
    final wallTs = ts + (engine.clockRef?.driftSec ?? 0);
    // Wake evidence from the event's OWN stamp, noted before the stale-replay
    // filter below: the alarm books must ignore last night's replayed event,
    // but it still happened, and it is what the strap reported at that time.
    if (id == AlarmConfirmation.kEvtStrapExecuted ||
        id == AlarmConfirmation.kEvtAppExecuted) {
      // PHONE time: the strap's stamp through the engine's ClockRef; an unset
      // strap clock (epoch zero) is receipt time.
      final received = _wakeNow();
      final unset = ts < kMinPlausibleStrapEpoch;
      final phone = unset
          ? received
          : _strapToPhone(DateTime.fromMillisecondsSinceEpoch(ts * 1000));
      if (!phone.isAfter(received.add(const Duration(minutes: 5)))) {
        unawaited(_noteWake(WakeEvidenceKind.alarmFired, phone));
        _noteNativeFire(phone, received, unset);
        // History replay is evidence, but only a current fire asks for input.
        if (id == AlarmConfirmation.kEvtStrapExecuted &&
            !_alarm.predatesArm(id, ts) &&
            received.difference(phone) <= kSnoozeAlarmWindow) {
          wake.noteWakeAwaitingAck(
              phone.millisecondsSinceEpoch ~/ 1000, WakePath.alarm);
        }
      }
    }
    if (_alarm.predatesArm(id, ts)) {
      _log('[alarm] ignoring event $id stamped $ts — it predates the current '
          'arm (an earlier alarm replayed from history).');
      return;
    }
    // Two guards on one concern (merge D15): the replay check above, and the
    // event's own stamp inside onEvent. The strap stamps events on its own
    // RTC; the alarm was armed at `when - driftSec` in that frame, so map back
    // the same way.
    final alreadyConfirmed = _pendingArm?.confirmedEarly ?? _alarm.confirmed;
    final effect = _alarm.onEvent(id, DateTime.now().millisecondsSinceEpoch,
        tsSec: ts + (engine.clockRef?.driftSec ?? 0), rawTsSec: ts,
        payloadEpoch: hex == null || !bodyVerified ? null :
          (switch (AlarmConfirmation.setEventEpoch(hex)) {final int epoch => epoch + (engine.clockRef?.driftSec ?? 0), _ => null}));
    if (effect == null) return;
    switch (effect) {
      case AlarmEffect.confirmed:
        _alarmGraceTimer?.cancel();
        // A write is in flight: this confirms it (see [_pendingArm]).
        _pendingArm?.confirmedEarly = true;
        if (alreadyConfirmed) return;
        // Diagnostic: ALARM_SET (event 56) means the arm LATCHED on the band.
        // Its absence after a SET is the tell that the write never took.
        _log('[alarm] strap CONFIRMED arm — ALARM_SET (event $id) received.');
        final confirmedGeneration = _armGeneration;
        unawaited(() async {
          try {
            final prefs = await SharedPreferences.getInstance();
            if (_armGeneration != confirmedGeneration) return;
            await prefs.setBool('alarm_epoch_confirmed', true);
          } catch (e) {
            _log('[alarm] persisting confirmation failed: $e');
          }
        }());
        // The 7pm "no alarm set for tonight" one-shot was decided before this
        // alarm latched (a re-arm from a sync never passes through the
        // foreground reminder pass); re-decide it now or it fires over a real
        // alarm.
        unawaited(_ensureRemindersScheduled());
        break;
      case AlarmEffect.fired:
        _log('[alarm] strap FIRED — EXECUTED (event $id) received.');
        _alarmFiredAt = DateTime.fromMillisecondsSinceEpoch(wallTs * 1000);
        unawaited(SharedPreferences.getInstance()
            .then((p) => p.setInt('alarm_fired_at', wallTs))
            .catchError((Object e) {
          _log('[alarm] persisting the fire time failed: $e');
          return false;
        }));
        unawaited(_notifyAlarmFired());
        // A one-shot alarm is SPENT the moment it fires. This used to only log
        // + notify, so `alarmEpoch` kept returning the past epoch across
        // relaunches (_init reloads `alarm_epoch`) and Profile's "Smart alarm"
        // row went on advertising e.g. "06:30 (7/25)" as the CURRENT alarm
        // indefinitely — with live "Test buzz"/"Clear" affordances for an alarm
        // that is no longer armed. Clear state AND the persisted epoch.
        final firedEpoch = _savedAlarm ?? device.alarmEpoch;
        _clearArmedAlarmState();
        // ...and arm the schedule's next occurrence now. Otherwise nothing
        // re-arms until the next reconnect, so a link that stays up all day
        // leaves tomorrow unarmed and Home saying "Set an alarm". Computed
        // past the slot that just fired (see [alarmRearmFrom]) so a strap
        // running slightly fast doesn't re-arm the spent slot.
        unawaited(_armNextAlarmOccurrence(firedEpoch: firedEpoch));
        break;
      case AlarmEffect.buzzed:
        _log('[alarm] RUN_ALARM buzz (event $id), armed slot unchanged.');
        break;
      case AlarmEffect.cleared:
        // Same persistence gap on the strap-driven clear (event 59): state was
        // nulled but `alarm_epoch` stayed on disk and came back on next launch.
        _clearArmedAlarmState();
        _log('[alarm] cleared (event $id).');
        break;
    }
    notifyListeners();
  }

  /// Drop the armed-alarm state (in-memory + persisted). [AlarmConfirmation]'s
  /// `firedAt` deliberately survives `disable()`, so the fired-notification's
  /// dedupeKey still resolves after this runs.
  Future<void> _clearArmedAlarmState() async {
    // Every local disarm (all schedule days off, a wake acknowledgement,
    // Cancel-all) and the band's own event 59 land here: an alarm that never
    // fired is gone, so its quiet episode is over. One that fired keeps its
    // window until the stop.
    if (!_quietFired) _resetQuiet(done: true);
    _smartWakeFiredForEpoch = null;
    final gen = ++_armGeneration;
    _savedAlarm = null;
    device.alarmEpoch = null;
    _alarm.disable();
    _pendingArm = null;
    _alarmGraceTimer?.cancel();
      try {
        final prefs = await SharedPreferences.getInstance();
        if (_armGeneration != gen) return;
        await prefs.remove('alarm_epoch');
        if (_armGeneration != gen) return;
        await prefs.remove('alarm_epoch_confirmed');
        if (_armGeneration != gen) return;
        await prefs.remove('smart_wake_fired_epoch');
      } catch (e) {
        _log('[alarm] clearing the persisted epoch failed: $e');
      }
  }

  Future<void> _notifyAlarmFired() async {
    if (!_alarm.firedJustNow(DateTime.now().millisecondsSinceEpoch)) {
      _log('[alarm] fire delivered late (stamped ${_alarm.firedTsSec}), '
          'not notifying.');
      return;
    }
    try {
      await NotificationCenter.instance.emit(NotificationEvent(
        dedupeKey: _alarm.firedNoticeKey,
        category: NotifCategory.reminders,
        priority: NotifPriority.critical,
        title: 'Alarm',
        body: 'Your band alarm fired.',
        date: todayLabel(),
        route: kRouteAlarm,
      ));
    } catch (e) {
      _log('[alarm] fired-notification skipped: $e');
    }
  }

  Future<void> renameStrap(String name) async {
    if (!isConnected) throw Exception('Connect your band first.');
    await engine.setStrapName(name);
    device.strapName = name; // optimistic
    await engine.getStrapName();
    notifyListeners();
  }

  // ── session: drain history, go live, stay connected ──────────────────────────
  // The session, the reconnect loop and its supervisor, the backfill timer and the
  // history burst live in [SyncController]; AppState delegates.
  /// [foreground] false: a background Shortcut's session (no UI work).
  Future<void> openSession({bool foreground = true}) {
    // Fresh activity-review backoff budget per session start, so a review
    // chain that gave up earlier retries. Only for a call that starts one: a
    // busy (or unpaired) call returns early and must not grant a new budget
    // (upstream). Read before the call, which may go busy. The refresh runs
    // after it: its synchronous prefix has already cleared the background
    // flag the retry checks.
    final starts = paired != null && !_disposed && !busy;
    if (starts) _activityReviewAttempts = 0;
    final run = _sync.openSession(foreground: foreground);
    if (starts) unawaited(refreshActivityReviews(retry: true));
    return run;
  }

  /// One iOS Shortcut sync over the app's own session (see [IosShortcutSync]).
  Future<SyncReport> syncForShortcut(ShortcutSyncTask task) =>
      _sync.syncForShortcut(task);

  /// Pull anything the band flashed that we don't have yet, over the CURRENT
  /// connection (no reconnect, no teardown). Used when a workout ends so a session
  /// that rode the live feed still gets its window backfilled from flash.
  Future<void> forceResync() => _sync.forceResync();

  /// Foreground/BG-wake catch-up over the CURRENT connection, floored at 90 s
  /// (see [SyncController.foregroundCatchUp]). This is the ONE call site an iOS
  /// BGAppRefreshTask/BGProcessingTask wake reaches while the foreground session
  /// still "owns" the band (`IosBgTask.foregroundPull = foregroundCatchUp`).
  Future<void> foregroundCatchUp() => _sync.foregroundCatchUp();

  SyncCoordinator get syncOperations => _sync.syncOperations;
  SyncPresentationState get syncPresentation => syncOperations.view;
  Future<void> syncNow() async { await syncOperations.syncNow(); }
  Future<void> refreshData() async { await syncOperations.refresh(); }

  /// Feed the sync panel from one committed history chunk (see
  /// [SyncController.reportSyncCommit]). Called strictly AFTER the chunk's
  /// atomic commit returned.
  void _reportSyncCommit(int records, Iterable<int?> recTs) =>
      _sync.reportSyncCommit(records, recTs);

  @visibleForTesting
  SyncCoordinator debugSyncCoordinator({
    required Future<void> Function(void Function(String)) run,
    required bool Function() isConnected,
    required Future<void> Function() reloadLocal,
    required Duration timeout,
    Duration retireGrace = const Duration(seconds: 30),
  }) => SyncCoordinator(run: run, isConnected: isConnected,
      reloadLocal: reloadLocal, timeout: timeout, retireGrace: retireGrace);

  /// The ONE place the band's HIGH_FREQ_SYNC prompt is programmed. Two
  /// requesters, one decision (`BandPromptPolicy`): the smart-wake window
  /// (61 s, ahead of an alarm) and, on iOS while backgrounded, the 15-min
  /// keep-alive prompt that replaced the 1 Hz HR stream as the thing that
  /// wakes a suspended process. Called on connect, after the backlog drains,
  /// on every background (re)connect, from the 25-min background tick (lease
  /// renewal), on backgrounding and on foreground reclaim.
  ///
  /// SERIALIZED and COALESCING, same shape as the engine's live reconciler:
  /// a call that lands while a pass is running marks it stale and shares its
  /// future; the pass loops until a run sees no newer request. Without this,
  /// a background pass whose ENTER write was still in flight when the user
  /// foregrounded could outlive the foreground pass's EXIT (which, seeing
  /// nothing requested yet, would not even be written), leaving the band
  /// prompting in the foreground with the engine believing it asked for it.
  Future<void> _refreshHighFreqWakeWindow() {
    final running = _bandPromptRun;
    if (running != null) {
      _bandPromptRestale = true;
      return running;
    }
    final run = _bandPromptRun = () async {
      try {
        do {
          _bandPromptRestale = false;
          await _refreshHighFreqWakeWindowOnce();
        } while (_bandPromptRestale);
      } finally {
        _bandPromptRun = null;
      }
    }();
    return run;
  }

  Future<void>? _bandPromptRun;
  bool _bandPromptRestale = false;

  Future<void> _refreshHighFreqWakeWindowOnce() async {
    if (!engine.isConnected) return;
    try {
      // Collection follows the SCHEDULE, not whether this process currently
      // tracks an armed epoch (see [plannedCollectionWindow]): an epoch cleared
      // by a fire, a replayed event or a restart must not switch off the
      // window the user asked for.
      final armed = plannedCollectionWindow(
        epoch: alarmEpoch,
        schedule: _schedule,
        upgrade: wake.runningUpgradeState,
        ackedThroughEpochSec:
            (await SharedPreferences.getInstance()).getInt(_kWakeAckedEpochPref),
      );
      // Natural Wake fired or was acknowledged for this very occurrence: its
      // collection is over, so no plan runs until the next one (the band's
      // prompt is released below, as for any plan that is not enabled).
      final collectionDone = armed != null &&
          _wakeCollectionDoneEpoch ==
              armed.windowEnd.millisecondsSinceEpoch ~/ 1000 &&
          DateTime.now().isBefore(armed.windowEnd);
      final plan = collectionDone
          ? const HighFreqWakePlan(
              shouldEnable: false,
              targetWake: null,
              source: 'wake_collection_done',
              sampleCount: 0)
          : await HighFreqWakeWindow.planNow(
              scheduledWindowEnd: armed?.windowEnd,
              scheduledWindowMinutes: armed?.minutes ?? 0,
              expectedSchedule: sleepOperations.schedule,
            );
      final target = plan.targetWake;
      final iosBackgrounded = _background && Platform.isIOS;
      final req = BandPromptPolicy.plan(
        snooze: _snoozePromptRequest(),
        smartWake: plan.shouldEnable && target != null
            ? BandPromptRequest.smartWake(
                target: target,
                lease: plan.leaseFrom(DateTime.now()) ?? plan.lease,
                source: plan.source,
              )
            : null,
        iosBackgrounded: iosBackgrounded,
        currentReason: engine.highFreqReason,
        currentUntil: engine.highFreqUntil,
        now: DateTime.now(),
      );
      if (req == null) {
        await engine.applyHighFreqWakeWindow(
          enabled: false,
          targetWake: null,
          reason: plan.source,
        );
      } else {
        await engine.applyHighFreqWakeWindow(
          enabled: true,
          targetWake: req.until,
          duration: req.duration,
          intervalSeconds: req.intervalSeconds,
          reason: req.reason,
        );
      }
      _log(
        '[SYNC] Band prompt: smartWake=${plan.shouldEnable} '
        '(source=${plan.source} samples=${plan.sampleCount}) '
        'iosBackground=$iosBackgrounded → ${req ?? 'off'}',
      );
    } catch (e) {
      _log('[SYNC] Band prompt refresh skipped: $e');
    }
  }

  Future<void> endSession() => _sync.endSession();

  String get status => device.connection;

  /// Wall-clock of the last BLE notification received (any characteristic). Used
  /// only to PULSE the indicator (link is alive / frames flowing). `null` until
  /// the first frame this connection.
  DateTime? get lastDataAt => engine.lastRxAt;

  /// Band data is arriving right now. Deliberately narrow: it is not "connected"
  /// and not "we would like to sync" — it is only true while records are
  /// actually landing, so a quiet indicator means a quiet link rather than a
  /// broken one.
  ///
  /// From TestFlight: "don't get to know if syncing is happening or not".
  bool get syncingNow => _sync.syncingNow;

  /// A derive job is running RIGHT NOW — the backlog just landed and the
  /// pipeline is computing what it means. Surfaced so a screen sitting on
  /// "nothing yet" can say it is being worked on rather than looking dead.
  /// Thin reads of [_deriveScheduler]'s own state; `onChanged: notifyListeners`
  /// already ticks on every transition, so nothing new to wire.
  bool get deriving => _deriveScheduler.running;

  /// A job is queued behind its settle window (the offload/workout just
  /// ended) — about to run, not running yet. Kept distinct from [deriving]
  /// only because a caller may want to say "about to" rather than "is".
  bool get derivePending =>
      _deriveScheduler.pendingLight || _deriveScheduler.pendingHeavy;

  /// Whether an offload currently holds day derivation behind its settle gate.
  bool get offloadActive => _deriveScheduler.offloadActive;

  /// Records reached durable storage (see [SyncController.markSyncActivity]).
  void _markSyncActivity() => _sync.markSyncActivity();

  /// REAL device timestamp of the newest record we hold (the band's own clock),
  /// NOT when the BLE frame arrived. This is what "last data: …" displays — a
  /// flash backfill arrives "now" but carries hours-old records. `null` until any
  /// record exists.
  DateTime? get lastRecordAt => _sync.lastRecordAt;

  // The "Synced through" edge every header shows. Records land in batches
  // mid-sync, and the line should only move once the sync is done. The held
  // value lives HERE, once, not per header, and is captured when the shared
  // sync state ENTERS busy (see [notifyListeners]) and cleared when it ends,
  // so it never depends on whether a header happened to be mounted or to read
  // it. Owner: these two fields; the getter below only reads them.
  DateTime? _heldEdge;
  bool _heldEdgeKnown = false, _heldWasBusy = false;

  void _trackHeldEdge() {
    final busy = syncPresentation.busy;
    if (busy && !_heldWasBusy) {
      // An explicit null is a capture too: "no data yet" is held, not replaced
      // by the first record that lands mid-sync.
      _heldEdge = lastRecordAt;
      _heldEdgeKnown = true;
    } else if (!busy) {
      _heldEdge = null;
      _heldEdgeKnown = false;
    }
    _heldWasBusy = busy;
  }

  /// The data edge for the header's "Synced through" row: live while idle,
  /// the edge from when the running sync began while one runs. Null with no
  /// record then: never a substituted time. A sync already running before the
  /// first notification (nothing captured) reads live.
  DateTime? get headerSyncedThrough =>
      syncPresentation.busy && _heldEdgeKnown ? _heldEdge : lastRecordAt;

  Future<bool> bluetoothReady() async {
    if (!await FlutterBluePlus.isSupported) return false;
    // CoreBluetooth boots in `unknown` before settling — `.first` loses that
    // race and misreads a powered-on adapter as off. Wait for a determinate
    // state (bounded, in case it never settles).
    final state = await FlutterBluePlus.adapterState
        .firstWhere((s) => s != BluetoothAdapterState.unknown)
        .timeout(
          const Duration(seconds: 3),
          onTimeout: () => BluetoothAdapterState.unknown,
        );
    return state == BluetoothAdapterState.on;
  }

  // The live HRV spot-check that used to live here is GONE. It was fully
  // implemented — 60 s of RR-bearing frames handed to the repository seam —
  // and no screen ever started one, so `spotActive` was a permanently-false
  // term in the old live-consumer gate and a dead branch on every live frame. The
  // LocalRepository seam (`spotCheck`) is still there for whoever builds the
  // screen; the half-wired state machine is not.

  // ── guided-breathing cardiac coherence ──────────────────────────────────────
  // The session, its quiet windows, the RR frame buffer and the coherence
  // recompute live in [BreathingController]; AppState delegates.
  bool get breathingActive => _breathing.breathingActive;
  set breathingActive(bool v) => _breathing.breathingActive = v;

  /// True while the screen-free pacer owns the running session's cues; the
  /// breathing screen makes no cue calls then. See
  /// [BreathingController.pacedByBand].
  bool get breathingPacedByBand => _breathing.pacedByBand;
  set breathingPacedByBand(bool v) => _breathing.pacedByBand = v;

  /// The screen-free pacer behind the Breathing exercise gesture.
  late final BreathPacer breathPacer = BreathPacer(_breathing);
  late final BreathGesture _breathGesture = BreathGesture(
      settings: gestureSettings, pacer: breathPacer, host: _breathing);

  /// The pattern the running session is pacing to.
  BreathPattern get breathingPattern => _breathing.breathingPattern;
  set breathingPattern(BreathPattern v) => _breathing.breathingPattern = v;

  /// When the running session began, for a view that mounts mid-session.
  DateTime? get breathingStartedAt => _breathing.breathingStartedAt;

  /// What the running session was asked to run for, or null for an open one.
  Duration? get breathingTarget => _breathing.breathingTarget;

  /// The last coherence result: {ok, ratio, score, peak_hz, n_beats,
  /// confidence, tier, note}.
  Map<String, dynamic>? get breathingResult => _breathing.breathingResult;
  set breathingResult(Map<String, dynamic>? v) =>
      _breathing.breathingResult = v;
  String? get breathingError => _breathing.breathingError;
  set breathingError(String? v) => _breathing.breathingError = v;

  /// True while a quiet window is capturing outside the paced block.
  bool get breathingWindowOpen => _breathing.breathingWindowOpen;
  set breathingWindowOpen(bool v) => _breathing.breathingWindowOpen = v;

  Future<void> openBreathingWindow() => _breathing.openBreathingWindow();

  Future<void> closeBreathingWindow() => _breathing.closeBreathingWindow();

  /// Begin a guided-breathing session. Requires a connected band.
  Future<void> startBreathingSession({
    BreathPattern? pattern,
    Duration? target,
  }) =>
      _breathing.startBreathingSession(pattern: pattern, target: target);

  /// End the guided-breathing session and bank it.
  Future<void> stopBreathingSession() => _breathing.stopBreathingSession();

  /// Past sessions, newest first.
  Future<List<Map<String, dynamic>>> breathingHistory({int limit = 30}) =>
      _breathing.breathingHistory(limit: limit);

  /// Buzz the strap at a breathing or interval phase boundary.
  void buzzBreathPhase(BreathPhaseKind kind) => _breathing.buzzBreathPhase(kind);

  /// The whole session is over, as opposed to one phase of it.
  void buzzSessionComplete() => _breathing.buzzSessionComplete();

  /// The breathing Live Activity's stop button was tapped. Call on app resume.
  Future<void> maybeStopBreathingFromLiveActivity() =>
      _breathing.maybeStopBreathingFromLiveActivity();

  // GUIDED STEP CALIBRATION REMOVED (v56).
  //
  // A short live walk used to teach a personal `refEnmo` + cadence, which was
  // consumed by ONE caller: the 1 Hz `dailyStepEstimate`. That estimator is
  // gone (1 Hz cannot resolve gait — see the kAlgoVersion v55 note), so the
  // calibration had no reader left. It kept a "Calibrate steps" row on the
  // Steps screen that told the user their walk had taught the app something
  // when nothing read the result. The Tier-A 100 Hz AN-2554 pedometer is
  // threshold-based and never needed it.

  // ── live session coach ───────────────────────────────────────────────────────
  // The workout lifecycle, tick, route recorder and Live Activity live in
  // [WorkoutController]; AppState delegates.
  LiveWorkoutState? get activeWorkout => _workout.activeWorkout;
  set activeWorkout(LiveWorkoutState? w) => _workout.activeWorkout = w;
  /// A stopped workout whose save failed and is waiting for a retry.
  bool get workoutStopPending => _workout.stopPending;

  RouteTracker? get routeTracker => _workout.routeTracker;

  // `_maxHr` (220 − age, silently substituting age 30 → a flat 190 for every
  // user who skipped the field) and the public `maxHr` that wrapped it are
  // GONE (TS-03a). The live session now carries its own ceiling, resolved once
  // at start from the athlete's age AND the strap that is measuring it
  // ([LiveWorkoutState.hrMax]) — the same `estimatedMaxHr` the day pipeline and
  // the session re-score band on, so the live gauge, the persisted `zone_min`
  // and the detail screen's recomputed `zone_bands` can no longer disagree.
  // `maxHr` had no readers left at all; its doc still claimed the route map
  // used it, and the route map takes its ceiling from the session.

  int get _restingHr => (user?['resting_hr'] as num?)?.round() ?? 60;

  /// Latest MEASURED nightly resting HR (`metric_series` key 'rhr'), or null
  /// before the first night has been derived. Refreshed on init and whenever a
  /// workout starts, since RHR moves on the scale of weeks.
  double? _nightlyRhr;

  /// The resting-HR anchor for SCORING a live session: the measured nightly
  /// value, else a user-supplied one, else nothing.
  ///
  /// Deliberately not [_restingHr], which falls back to 60 bpm. That default is
  /// fine for display copy, but as a term inside the Banister formula it would
  /// turn an absent input into a confident-looking strain number — exactly the
  /// fabrication the honesty contract forbids. No anchor, no score.
  double? get _liveRestingHr =>
      _nightlyRhr ?? (user?['resting_hr'] as num?)?.toDouble();

  /// TS-03 — the highest heart rate the band has ever OBSERVED, and the last
  /// 28 nightly resting values. The two anchors [trainingZones] bands on; both
  /// are cross-day reads, so they are cached here rather than queried when a
  /// user taps start. Absent is the ordinary case and yields the age estimate.
  double? _observedCeilingBpm;
  List<double> _rhr28 = const [];

  Future<void> _refreshNightlyRhr() async {
    try {
      _observedCeilingBpm = (await LocalDb.observedHrCeiling())?.bpm;
      // BEFORE the resting-HR early return below: a user with no nightly
      // series still has a quiet level once three days are measured.
      final live = activeWorkout;
      if (live != null) {
        // Its own guard: a failed fill leaves the gauge at "—" but must not
        // skip the resting-HR refresh below.
        try {
          await _workout.fillLiveQuietLevel(live);
        } catch (_) {}
      }
      _rhr28 = await LocalDb.trailingSeriesValues('rhr', 28);
      final vals = await LocalDb.trailingSeriesValues('rhr', 7);
      if (vals.isEmpty) return;
      _nightlyRhr = vals.last;
      // Adopt it into a session that started before this read completed, but
      // only to FILL A GAP — overwriting an anchor a running session was
      // already scored against would move its number mid-workout.
      final w = activeWorkout;
      if (w != null && w.restingHr == null) {
        w.restingHr = _liveRestingHr;
        notifyListeners();
      }
    } catch (_) {
      /* best effort — falls back to the user-supplied RHR, or abstains */
    }
  }

  /// Why route tracking is NOT running for the current route-eligible workout
  /// (null = no issue / tracking active).
  GpsPermissionStatus? get routeLocationIssue => _workout.routeLocationIssue;
  set routeLocationIssue(GpsPermissionStatus? v) =>
      _workout.routeLocationIssue = v;

  /// The zone the live session is in right now, 1..5, or null at rest / with
  /// no session.
  int? get liveZone => _workout.liveZone;

  /// Distance the live route recorder has measured, km. Null when no route is
  /// being recorded — which is not the same as zero.
  double? get liveDistanceKm => _workout.liveDistanceKm;

  /// Whether a route recorder is actually running and taking fixes.
  bool get routeTracking => _workout.routeTracking;

  void startWorkout({
    double targetKcal = 300,
    String? workoutId,
    String type = 'other',
  }) =>
      _workout.startWorkout(
        targetKcal: targetKcal,
        workoutId: workoutId,
        type: type,
      );

  /// Re-attempt route tracking after the user fixed permissions (returns from
  /// Settings).
  Future<void> retryRouteTracking() => _workout.retryRouteTracking();

  /// If the Live Activity's Finish button was tapped (App Intent set the flag),
  /// stop the workout here too. Call on app resume.
  Future<void> maybeFinishFromLiveActivity() =>
      _workout.maybeFinishFromLiveActivity();


  /// Retire the auto-detected suggestion(s) a just-finalized session covers,
  /// mirroring `_writeManualSession`'s cleanup so a live-tracked "Start
  /// Workout" finish (or an orphaned-session reconcile) doesn't leave a
  /// "did you work out?" prompt for something already logged. Best-effort —
  /// a cleanup failure never undoes the already-saved session.
  Future<void> _dismissSupersededSuggestions({
    required int startSec,
    required int endSec,
  }) async {
    try {
      final sug = await LocalDb.activeWorkoutSuggestions();
      for (final id in supersededSuggestionIds(
        sug,
        startSec: startSec,
        endSec: endSec,
      )) {
        await LocalDb.dismissWorkoutSuggestion(id);
      }
    } catch (_) {
      /* suggestion cleanup is best-effort — the session is already saved */
    }
  }

  Future<void> stopWorkout() => _workout.stopWorkout();

  /// Delete a stored workout session and, if it happens to be the one
  /// currently tracked as "live", fully tear down that live state too.
  Future<void> deleteWorkout(String id) => _workout.deleteWorkout(id);

  // ── band-gesture actions (in-app) ─────────────────────────────────────────────
  // Driven by the double-tap dispatcher (lib/gestures).

  /// The slot that fired an in-app action, then the action. Mark moment and the
  /// workout act on one app-wide thing each, so every slot reaches
  /// the same handler; a slot-specific action would branch on [slot] here.
  Future<void> _slotActionFromGesture(
      String slot, DeviceAction a, StrapEvent e) {
    return switch (a) {
      DeviceAction.markMoment => _markMomentFromGesture(e),
      DeviceAction.workoutToggle => _toggleWorkoutFromGesture(e),
      DeviceAction.breathe => _breathGesture.onSlot(slot),
      _ => Future<void>.error(StateError('${a.id} is in-app with no handler')),
    };
  }

  /// Double-tap → start a workout if none is live, else end the active one.
  /// CLOUD EXCISED: the workout now lives purely in-app (the local live engine).
  /// The repo seam start/end calls will be re-wired to local persistence later.
  Future<void> _toggleWorkoutFromGesture(StrapEvent _) async {
    try {
      if (activeWorkout != null) {
        final id = activeWorkout!.workoutId;
        await stopWorkout();
        if (id != null) {
          try {
            await repo?.endWorkout(id);
          } catch (_) {
            /* seam not implemented yet; local already stopped */
          }
        }
      } else {
        String? id;
        try {
          final w = await repo?.startWorkout('other');
          id = w?['workout_id'] as String?;
        } catch (_) {
          /* seam not implemented yet; still start locally */
        }
        startWorkout(workoutId: id, type: 'other');
      }
      unawaited(HapticFeedback.mediumImpact().catchError((Object _) {}));
    } catch (e) {
      _log('[gesture] workout toggle failed: $e');
    }
  }

  /// Tail of the Mark-moment journal read-modify-write chain. `postJournal`
  /// REPLACES the day, so two overlapping taps that both read before either
  /// wrote would lose a tag. Each tap runs after the previous one settles; a
  /// failure is swallowed on the CHAIN (never on the tap's own future), so one
  /// failed write can't wedge every later tap.
  Future<void> _momentChain = Future<void>.value();

  /// Double-tap → stamp a timestamped tag onto the journal day the tap happened
  /// on (the event's own time — a tap replayed from history lands on its real
  /// day and minute, not on whenever it reached the phone). Read-modify-write so
  /// existing tags/note survive. A write failure propagates, so the dispatcher
  /// reports it and gives the occurrence's claim back.
  Future<void> _markMomentFromGesture(StrapEvent e) {
    final r = repo;
    if (r == null) return Future<void>.value();
    final stamp = momentStampFor(e);
    final run = _momentChain.then((_) async {
      List<String> tags = [];
      String note = '';
      try {
        // 'all': a replayed tap can belong to a day older than any fixed
        // window, and a miss here would overwrite that day's tags.
        final journal = await r.getJournal(range: 'all');
        final day = journal.firstWhere(
          (j) => j['date'] == stamp.date,
          orElse: () => <String, dynamic>{},
        );
        tags = (day['tags'] as List?)?.map((t) => t.toString()).toList() ?? [];
        note = (day['note'] as String?) ?? '';
      } on UnimplementedError {
        /* seam without a journal — start clean */
      }
      // Any other read failure propagates: posting after a failed read would
      // replace the day with only this tag. The dispatcher reports it and gives
      // the claim back, and the strap re-sends the tap on the next connect.
      await r.postJournal(stamp.date, withMomentTag(tags, stamp), note);
      _log('[gesture] moment marked at ${stamp.hhmm} (${stamp.timeSource.name})');
      // The tag is already saved; a missing buzz must not fail the action.
      // Not awaited: with no Activity attached the platform reply may never
      // come, and every later moment queues behind this chain (dev log
      // 2026-11-20 04:04, two hours of taps lost).
      unawaited(HapticFeedback.mediumImpact().catchError((Object _) {}));
    });
    _momentChain = run.then<void>((_) {}, onError: (Object _) {});
    return run;
  }


  List<String> lastImportNeedsReentry = const [];
  int lastImportPrefsRestored = 0;
  int lastImportPrefsRefused = 0;

  /// EXPERIMENTAL, default off: the derivation engine re-stages the sleep
  /// window with the HMM classifier (it reads the pref itself on every pass).
  bool sleepHmmStagesEnabled = false;

  /// Toggle the experimental HMM sleep staging. The field moves only once the
  /// pref write is accepted, since the engine reads the pref: a failed write
  /// leaves the switch showing what the engine will actually use. Then every
  /// day still on disk is re-derived, so the switch shows up on recent nights
  /// rather than only on the next one.
  Future<bool> setSleepHmmStages(bool on) async {
    bool saved;
    try {
      final prefs = await SharedPreferences.getInstance();
      saved = await prefs.setBool(kSleepHmmStagesPref, on);
    } catch (e) {
      _log('[settings] sleep HMM switch not saved: $e');
      saved = false;
    }
    if (!saved) return false;
    sleepHmmStagesEnabled = on;
    notifyListeners();
    // run(force: true) skips finalized nights; rederiveDays does not.
    unawaited(() async {
      try {
        if (!await rederiveDays(await substrateDays())) {
          _log('[settings] sleep HMM re-derive failed; finalized nights keep '
              'their old stager until Re-analyze data');
        }
      } catch (e) {
        _log('[settings] sleep HMM re-derive failed: $e');
      }
    }());
    return true;
  }

  Future<int>? _phoneStepsSync;
  int _phoneStepsSyncDays = 0;
  int _phoneStepsToken = 0;

  /// How long one phone step read may hold the shared slot. Longer than the
  /// manual sync's own wait, so a tap gives up first and this reclaims the slot
  /// afterwards. A platform call that never returns would otherwise block every
  /// later refresh and backfill until the app restarts.
  @visibleForTesting
  static Duration phoneStepsReadTimeout = const Duration(seconds: 90);

  /// Queue derivation for the days a phone read stored. Today is covered by the
  /// light pass; a day BEFORE today that changed needs a heavy one, because the
  /// light pass only targets today or the latest pending day.
  void _queuePhoneDerive(_PhoneReadProgress progress) {
    if (progress.days == 0 ||
        !phoneStepsEnabled ||
        _disposed ||
        ResetGate.active) {
      return;
    }
    _deriveScheduler.markStoredData();
    if (progress.pastDayChanged) _deriveScheduler.requestHeavy();
    notifyListeners();
  }

  Future<int> _readPhoneSteps(
      int days, int token, _PhoneReadProgress progress) async {
    bool stale() =>
        token != _phoneStepsToken ||
        !phoneStepsEnabled ||
        _disposed ||
        ResetGate.active;
    try {
      final r = await _phonePedometer.syncRecent(
        days: days,
        onDayBanked: (day, changed) {
          progress.days++;
          if (changed && day != todayLabel()) progress.pastDayChanged = true;
          // A day committing after its read was retired is still real.
          if (progress.retired) _queuePhoneDerive(progress);
        },
      );
      if (stale()) return 0;
      phoneStepsLastSyncedDays = r.daysRead;
      phoneStepsLastTotal = r.totalSteps;
      await _refreshPhoneStepsToday();
      if (stale()) return 0;
      if (r.daysRead > 0) {
        // Use the normal durable queue: capture, workout and background holds
        // still apply, and a read finishing during derive gets a later pass.
        _queuePhoneDerive(progress);
        if (progress.days == 0) _deriveScheduler.markStoredData();
      }
      notifyListeners();
      return r.daysRead;
    } catch (e) {
      debugPrintSynchronously('[phone_steps] sync: $e');
      return 0;
    }
  }

  /// True when the last [resetAllData] could not confirm every sensor
  /// pairing key was removed from secure storage. Separate from the returned
  /// backup error because it is a different thing left behind, and the
  /// confirmation would otherwise read as a clean wipe.
  bool resetLeftPairingKeys = false;

  /// Set by [resetAllData] when the ChatGPT sign-in may outlive it: OpenAI did
  /// not confirm the revocation, or the keychain item could not be deleted.
  bool resetLeftChatGpt = false;

  BandHost _newPrimaryBandHost() => BandHost(
        adapter: WhoopFramedAdapter(engine, kWhoopGen4),
        deviceId: LocalDb.kPrimaryDeviceId,
        onLog: (msg) => _log('[COMMIT] $msg'),
      );

  /// Ends every secondary sensor session for [resetAllData]. Best-effort and
  /// bounded: a link that will not tear down must not hold the reset open,
  /// and ResetGate already refuses whatever it might still try to write.
  Future<void> _stopSecondaryLinksForReset() async {
    Future<void> bounded(String what, Future<void> Function() stop) async {
      try {
        await stop().timeout(const Duration(seconds: 10));
      } catch (e) {
        _log('[reset] $what did not stop cleanly: $e');
      }
    }

    await bounded('workout sensors', _workout.discardForReset);
    await bounded('oura', OuraLink.instance.stop);
    await bounded('ultrahuman', UltrahumanLink.instance.stop);
    await bounded('colmi', ColmiLink.instance.stop);
    await bounded('garmin', GarminLink.instance.stop);
    await bounded('miband234', MiBand234Link.instance.stop);
    await bounded('pebble', PebbleLink.instance.stop);
    await bounded('coros', CorosLink.instance.stop);
    for (final link in SessionLink.all) {
      await bounded(link.entry.id, link.stop);
    }
  }

  Future<List<String>> _secondaryDeviceIdsForReset() async {
    try {
      return [
        for (final row in await LocalDb.deviceRows())
          if (row['id'] is String && row['id'] != LocalDb.kPrimaryDeviceId)
            row['id']! as String,
      ];
    } catch (e) {
      _log('[reset] could not list paired sensors: $e');
      rethrow;
    }
  }
  ScalePresenceWatcher? _scaleWatcher;

  /// Android: start the scale watcher (idempotent). Also called when the app
  /// resumes, so a process that was launched headless (boot wake) and opened
  /// later gets it too.
  void startScaleWatcher() {
    if (_disposed || !Platform.isAndroid) return;
    (_scaleWatcher ??= ScalePresenceWatcher()).start();
  }

  /// Mark the reconcile as not yet started, the way the app constructor does
  /// before start-up reaches it. Tests only.
  @visibleForTesting
  void debugMarkReconcilePending() =>
      _workout.reconcilePending = true;

  /// Scheduled notifications carry their text in the language they were
  /// armed in, so a language change re-arms them.
  LocaleController? _locale;
  void attachLocale(LocaleController l) {
    if (identical(_locale, l)) return;
    _locale = l;
    l.addListener(() => unawaited(_ensureRemindersScheduled()));
  }

  /// Set how long pruned raw readings stay in `substrate_archive`. A shorter
  /// window evicts the days it no longer covers right away, behind the derive
  /// latch so a prune that is archiving a bucket finishes first.
  ///
  /// The eviction runs on every set, not only on a shortening: it deletes
  /// nothing past what a longer window keeps, and an eviction that failed
  /// after the setting was saved is retried by choosing the same window again.
  Future<void> setSubstrateArchiveWindow(SubstrateArchivePolicy next) async {
    await LocalDb.setSubstrateArchivePolicy(next);
    final edge = await LocalDb.substrateArchiveEdge();
    if (edge == null) return;
    final evicted = await DerivationEngine.whileIdle(
        () => LocalDb.evictSubstrateArchive(next, edge));
    if (evicted > 0) _log('[db] archive window shortened: $evicted bucket(s)');
  }

  /// The data settings' "Compact database": prune per the retention and
  /// archive policies, VACUUM, truncate the WAL. Null when it declined to
  /// start because a sync, an offload or a live session is running — a
  /// VACUUM holds the write lock for the whole rewrite, and those are the
  /// writers that must not wait on it. A derive in flight is waited for
  /// rather than refused (see [DerivationEngine.compactStorage]).
  Future<CompactResult?> compactDatabase({
    void Function(CompactStep step)? onStep,
  }) async {
    bool writerRunning() =>
        busy ||
        syncingNow ||
        _liveSessionActive ||
        _deriveScheduler.offloadActive;
    if (writerRunning()) return null;
    final result = await _derive.compactStorage(
      freeDiskBytes: freeDiskBytes,
      onStep: onStep,
      busy: writerRunning,
    );
    _log('[db] compact: ${result.beforeBytes >> 20} MB -> '
        '${result.afterBytes >> 20} MB (vacuumed=${result.vacuumed}, '
        'deferred=${result.deferred})');
    // Same answer as refusing up front: the prune ran, the VACUUM waits for
    // the sync to finish.
    return result.deferred ? null : result;
  }

  // ── SLEEP OVERRIDE (manual entry + fallback confirm) ────────────────────────

  /// Whether a sleep correction on [date] can reach the derived night. The
  /// forced re-derive only covers days that still have substrate (decoded band
  /// rows or the active wearable's rows); once retention prunes a day's raw,
  /// nothing re-stages it, so an override stored for it would never show and
  /// "Re-analyze everything" couldn't apply it either.
  ///
  /// The prune cuts on local midnight, so the oldest kept day still has its
  /// own rows but lost the evening half of its night. The derive declines to
  /// overwrite a stored night from that partial window, so on that day a
  /// correction only lands when the night it asks for doesn't reach below the
  /// cut: [sleepSource] is what the night would become ('rejected', 'manual',
  /// 'confirmed', or 'auto' when clearing) and [onsetSec] the user's bedtime
  /// for a user-set window.
  Future<bool> sleepCorrectable(
    String date, {
    String sleepSource = 'auto',
    int? onsetSec,
  }) async =>
      (await substrateDays()).contains(date) &&
      !await DerivationEngine.pruneDeclinesSleepRederive(
        date,
        sleepSource: sleepSource,
        sleepOnsetSec: onsetSec,
      );

  /// Why [sleepCorrectable] can be false for a day with no substrate: its
  /// recordings were pruned (true), or there never were any (false).
  Future<bool> sleepRecordingsPruned(String date) =>
      LocalDb.decodedPrunedFor(date);

  void resumeDerivationRetention() => _derive.resumeFromBackground();
  void handleMemoryPressure() => _derive.handleMemoryPressure();

  /// The reset generation the buffered [_gaitRuns] were first collected under.
  /// Finalization must judge them by THIS, not by the generation current when
  /// it happens to run: a reset between collection and finalization would
  /// otherwise be invisible and a deleted session's steps could be banked back.
  int? _gaitRunsGeneration;

  /// Admitted calibration runs for the live 100 Hz pedometer, cached per
  /// session.
  ///
  /// Lazily loaded rather than fetched per banked run: the fit reads the WHOLE
  /// run history, and a session banks a handful of runs, so a query per run
  /// would be a query per walk for an answer that cannot change mid-session.
  ///
  /// The calibration screen MUST call [invalidateLiveStepCalibration] once it has
  /// saved, or a walk that started before the save would bank with the old gain.
  List<StepCalibrationRun>? _liveStepCalibration;

  /// Bumped by every invalidation. A load that started before an invalidation
  /// must not put its result back: the calibration screen saves while a banked
  /// walk may already have triggered a read, and a stale list restored after the
  /// save would have every later walk fit the previous gain.
  int _liveStepCalibrationGeneration = 0;

  @visibleForTesting
  Call0<Future<List<StepCalibrationRun>>>? debugReadLiveStepCalibration;

  Future<List<StepCalibrationRun>> _liveStepCalibrationRuns() async {
    while (true) {
      final cached = _liveStepCalibration;
      if (cached != null) return cached;
      final generation = _liveStepCalibrationGeneration;
      final rows = await (debugReadLiveStepCalibration?.call() ??
          LocalDb.liveStepCalibrationRuns());
      // Invalidated while the read was in flight: these rows may predate the
      // save that invalidated them, so read again rather than hand the caller
      // the previous calibration.
      if (generation != _liveStepCalibrationGeneration) continue;
      return _liveStepCalibration = rows;
    }
  }

  /// Drop the cached fit so the next banked run uses a newly saved calibration.
  /// Also called after a database import, which merges calibration rows in
  /// without this process knowing.
  void invalidateLiveStepCalibration() {
    _liveStepCalibration = null;
    _liveStepCalibrationGeneration++;
  }

  /// The strap's live RAW step count for this connected session — what the
  /// calibration screen shows while the wearer walks.
  ///
  /// PUBLIC AND RAW ON PURPOSE. The screen's whole job is to show the gap
  /// between what the wearer counted and what the band saw, and that gap IS the
  /// correction. Applying the gain here would hide the answer behind the number
  /// being calibrated, and at the moment of calibration the gain is the thing
  /// the wearer is trying to change.
  int get liveStrapRawSteps => _liveRaw;

  /// AppState owns the replacement lifetime and cancellation epoch.
  bool _replacingBand = false;
  bool _replacementPickerInProgress = false;
  int _pairingEpoch = 0;
  bool _pairingInProgress = false;

  /// Substitute the native approval-retirement transport in lock tests.
  @visibleForTesting
  Call1<String, Future<void>>? debugRetireBandApproval;

  /// Test hook: replaces the read-back of the identity a replacement just
  /// saved, so a failing read after a successful save can be exercised.
  @visibleForTesting
  Call0<Future<PairedDevice?>>? debugLoadPaired;

  /// Test hook: runs right after the picker's accessory was provisioned, so a
  /// forget can be made to land inside that await.
  @visibleForTesting
  Call0<Future<void>>? debugAfterReplacementProvisioned;

  /// Verify and save the replacement before retiring the old phone approval.
  /// A failed attempt keeps the old pairing and attempts to reconnect it.
  Future<void> replaceWith(BluetoothDevice d) =>
      _persistPaired(d.remoteId.str, null, replacing: true);

  Future<void> replaceViaAccessorySetup() => _replaceViaAccessorySetup();

  /// Settings row: shown by manufacturer alone (see
  /// [AndroidBackground.hasOemAutostartSettings]).
  Future<bool> hasOemAutostartSettings() =>
      AndroidBackground.hasOemAutostartSettings();

  /// Bumped by every arm and every clear. A continuation that resumes after an
  /// await only touches confirmation state if this still matches the arm it
  /// started for: an epoch comparison can't tell two arms of the same wake
  /// time apart, and a newer arm owns the timer and the pending alert.

  /// The cancel-all in progress, if any. Schedule saves wait for it, so a day
  /// saved while the disable is on the wire lands after the table is cleared
  /// and is armed, instead of being wiped by it.
  Future<void>? _disableInFlight;

  @visibleForTesting
  void debugSeedAlarmFromPrefs(int epoch, SharedPreferences prefs) =>
      _seedAlarmFromPrefs(epoch, prefs);
  // Grace windows extended because an offload was running (the strap holds
  // its events back while the link is busy); capped so a wedged flag can't
  // postpone the warning forever.
  int _alarmGraceExtensions = 0;
  static const int _maxAlarmGraceExtensions = 2;

  /// The strap's reply echoed the armed wake time: drop the pending-warning
  /// state and re-decide the 7pm "no alarm tonight" reminder, which was
  /// scheduled before this arm (event 56 does the same when it lands).
  ///
  /// [gen] scopes it to the arm that was echoed: a newer arm that took over
  /// during the awaits above owns the timer and the pending alert now.
  Future<void> _finishEchoConfirmed(SharedPreferences prefs, int gen) async {
    if (_disposed || _armGeneration != gen) return;
    await prefs.remove('alarm_latch_alert');
    if (_disposed || _armGeneration != gen) return;
    await prefs.remove('alarm_pending_until');
    if (_disposed || _armGeneration != gen) return;
    _alarmGraceTimer?.cancel();
    unawaited(_ensureRemindersScheduled());
    notifyListeners();
  }

  Future<void> _disableAlarmNow() async {
    // A timed-out or dropped write leaves the alarm armed on the strap. Keep
    // the schedule and epoch so the app still shows it (and the next sync can
    // retry) instead of reporting a cancel the band never received.
    if (!await engine.disableAlarm()) {
      throw Exception("Couldn't reach your strap, so the alarm is still set");
    }
    _savedAlarm = null;
    _smartWakeFiredForEpoch = null;
    final gen = ++_armGeneration;
    device.alarmEpoch = null;
    _alarm.disable();
    _alarmGraceTimer?.cancel();
    final prefs = await SharedPreferences.getInstance();
    // An arm that landed during the await owns the persisted epoch now.
    if (_armGeneration == gen) await prefs.remove('alarm_epoch');
    if (_armGeneration == gen) await prefs.remove('alarm_epoch_confirmed');
    if (_armGeneration == gen) await prefs.remove('smart_wake_fired_epoch');
    // 'alarm_schedule_cleared' tells an import that an empty schedule means
    // "cancelled", not "never set". Marked BEFORE the rows go: a crash
    // between the two leaves a marker over rows (harmless), never an empty
    // table an import could refill.
    await prefs.setBool('alarm_schedule_cleared', true);
    await LocalDb.clearAlarmSchedule();
    _schedule = fillDefaultAlarmSchedule(const []);
    notifyListeners();
    // Nothing is scheduled now, so the 7pm "no alarm set for tonight" check
    // armed earlier today must go too.
    unawaited(_ensureRemindersScheduled());
  }
}

/// An SET_ALARM write that is on its way to the band (see
/// `AppState._pendingArm`). [confirmedEarly] is set when the band's ALARM_SET
/// (event 56) arrives before the write's reply does.
class _PendingArm {
  _PendingArm(this.epoch, this.generation, this.remoteId);
  final int epoch;
  final int generation;
  final String? remoteId;
  bool confirmedEarly = false;
  bool echoed = false;
}

/// The [AlarmBandWriter] the schedule arm uses, so every SET_ALARM goes through
/// `AppState._writeAlarm` and is registered before it is sent.
class _TrackedAlarmWriter implements AlarmBandWriter, AlarmEchoWriter {
  _TrackedAlarmWriter({required this.set, required this.disable, required this.arm});
  final Future<({DateTime? armed, bool echoed})> Function(DateTime) arm;
  @override
  Future<({DateTime? armed, bool echoed})> armAlarm(DateTime when) => arm(when);
  final Future<DateTime?> Function(DateTime when) set;
  final Future<bool> Function() disable;

  @override
  Future<DateTime?> setAlarm(DateTime when) => set(when);

  @override
  Future<bool> disableAlarm() => disable();
}

/// A kept nap that extended a main sleep re-derives that night like a sleep edit.
class _ActivitiesRefresh implements ActivitiesChangedListener {
  _ActivitiesRefresh(this.app);
  final AppState app;
  @override
  Future<void> activitiesChanged() async {
    unawaited(app.sleepEditRunner.start(restart:true).catchError((Object e)=>app._log('[sleep edit] $e')));
    await app.refreshActivityReviews();
  }
}

class _NapExtendsSleep implements MainSleepExtendedListener {
  _NapExtendsSleep(this.app);
  final AppState app;
  @override
  Future<void> mainSleepExtended(String day) async {
    await app.recalculateSleep(day);
  }
}

/// What "Re-analyze data" did: days derived, days the pass could not derive,
/// and the error when the pass itself failed.
typedef ReanalyzeOutcome = ({int days, int failedDays, String? error});

/// A sleep correction no re-derive can apply, so nothing was written: the
/// day's substrate has been pruned, or ([eveningPruned]) the day is the oldest
/// one kept and the night asked for starts before the midnight prune cut.
class SleepCorrectionUnavailable implements Exception {
  SleepCorrectionUnavailable(this.day, {this.eveningPruned = false});
  final String day;
  final bool eveningPruned;
  @override
  String toString() => eveningPruned
      ? 'the evening before $day is no longer recorded'
      : 'no recordings left to re-analyse $day';
}

/// What one phone step read has stored so far, shared with the timeout that
/// may retire it.
class _PhoneReadProgress {
  int days = 0;
  bool pastDayChanged = false;
  bool retired = false;
}

/// The band picked to replace the paired one IS the paired one. Nothing was
/// touched. Said out loud because returning quietly made the pairing screen
/// report "Paired" for a replacement that never happened.
class SameBandSelectedException implements Exception {
  const SameBandSelectedException();
  @override
  String toString() =>
      'That band is already paired. Choose a different band to replace it.';
}

final class _ReminderScheduleWork implements AsyncWork<void> {
  const _ReminderScheduleWork(this.owner);
  final AppState owner;
  @override
  Future<void> run() => owner._scheduleRemindersOnce();
}

class _AdoptSessionWeighing implements Call0<Future<void>> {
  const _AdoptSessionWeighing(this.app);
  final AppState app;
  @override
  Future<void> call() => app.adoptWeighing();
}
