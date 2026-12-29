import 'signals.dart';

/// What a device is FOR, which decides where its rows may become numbers:
/// a wearable's own days (the active one, flagged on), a workout sensor's
/// sessions only, a health measurement's own reading only.
enum DeviceCategory { wearable, workoutSensor, healthMeasurement }

/// Pairing decisions use these facts without depending on protocol or GATT.
abstract interface class PairingDevice {
  String get id;
  DeviceCategory get category;
  bool get isFramed;
}

// BandEntry constructors are const. Accessing a field on a const record
// is not a constant expression, so share the scalar constants directly.
const kFramedCategory = DeviceCategory.wearable;
const kWhoopGen4Id = 'gen4';
const kWhoopGen4Label = 'WHOOP 4';
const kWhoopGen5Id = 'gen5';
const kWhoopGen5Label = 'WHOOP 5';
const kBleHrsId = 'ble_hrs';
const kBleHrsLabel = 'Bluetooth heart rate sensor';
const kBleHrsCategory = DeviceCategory.workoutSensor;
const kOuraId = 'oura';
const kOuraLabel = 'Oura Ring';
const kOuraCategory = DeviceCategory.wearable;
const kPolarLoopId = 'polar_loop';
const kPolarLoopLabel = 'Polar Loop';
const kPolarLoopCategory = DeviceCategory.wearable;
const kPolarPmdId = 'polar_pmd';
const kPolarPmdLabel = 'Polar sensor';
const kPolarPmdCategory = DeviceCategory.workoutSensor;
const kCorosId = 'coros';
const kCorosLabel = 'Coros watch';
const kCorosCategory = DeviceCategory.workoutSensor;
const kUltrahumanId = 'ultrahuman';
const kUltrahumanLabel = 'Ultrahuman Ring Air';
const kUltrahumanCategory = DeviceCategory.wearable;
const kMiBand234Id = 'miband234';
const kMiBand234Label = 'Mi Band 2/3';
const kMiBand234Category = DeviceCategory.wearable;
const kHelioStrapId = 'helio_strap';
const kHelioStrapLabel = 'Amazfit Helio Strap';
const kHelioStrapCategory = DeviceCategory.wearable;
const kPebbleId = 'pebble';
const kPebbleLabel = 'Pebble';
const kPebbleCategory = DeviceCategory.wearable;
const kColmiId = 'colmi';
const kColmiLabel = 'Colmi ring';
const kColmiCategory = DeviceCategory.wearable;
const kGarminId = 'garmin';
const kGarminLabel = 'Garmin watch';
const kGarminCategory = DeviceCategory.wearable;
const kThermometerId = 'thermometer';
const kThermometerLabel = 'Bluetooth thermometer';
const kThermometerCategory = DeviceCategory.healthMeasurement;
const kMiScaleCompositionId = 'miscale_bc';
const kMiScaleCompositionLabel = 'Mi Body Composition Scale';
const kMiScaleCompositionCategory = DeviceCategory.healthMeasurement;
const kMiScale2Id = 'miscale2';
const kMiScale2Label = 'Mi Smart Scale 2';
const kMiScale2Category = DeviceCategory.healthMeasurement;

const deviceCatalogue = <({String id, String label, DeviceCategory category})>[
  (id: kWhoopGen4Id, label: kWhoopGen4Label, category: kFramedCategory),
  (id: kWhoopGen5Id, label: kWhoopGen5Label, category: kFramedCategory),
  (id: kBleHrsId, label: kBleHrsLabel, category: kBleHrsCategory),
  (id: kOuraId, label: kOuraLabel, category: kOuraCategory),
  (id: kPolarLoopId, label: kPolarLoopLabel, category: kPolarLoopCategory),
  (id: kPolarPmdId, label: kPolarPmdLabel, category: kPolarPmdCategory),
  (id: kCorosId, label: kCorosLabel, category: kCorosCategory),
  (id: kUltrahumanId, label: kUltrahumanLabel, category: kUltrahumanCategory),
  (id: kMiBand234Id, label: kMiBand234Label, category: kMiBand234Category),
  (id: kHelioStrapId, label: kHelioStrapLabel, category: kHelioStrapCategory),
  (id: kPebbleId, label: kPebbleLabel, category: kPebbleCategory),
  (id: kColmiId, label: kColmiLabel, category: kColmiCategory),
  (id: kGarminId, label: kGarminLabel, category: kGarminCategory),
  (
    id: kThermometerId,
    label: kThermometerLabel,
    category: kThermometerCategory,
  ),
  (
    id: kMiScaleCompositionId,
    label: kMiScaleCompositionLabel,
    category: kMiScaleCompositionCategory,
  ),
  (id: kMiScale2Id, label: kMiScale2Label, category: kMiScale2Category),
];

String? deviceLabel(Object? adapterId, String? stored) =>
    stored ??
    deviceCatalogue.where((e) => e.id == adapterId).firstOrNull?.label;

/// The workout sensors a workout arms and disarms (`AppState`), so what they
/// record inside a session is that workout's. A Coros watch is a workout
/// sensor too but syncs in short background windows, never per workout: a
/// stray window inside a session would take the session over, so it is no
/// session source.
final Set<String> kWorkoutArmedSensors = {kBleHrsId, kPolarPmdId};

/// gen4 R24 v24/v12 — every entry is a column `LocalDb._queueDecodedOneHz`
/// actually writes (db.dart:4722, cross-checked against the schema rather
/// than the wire offsets, which are protocol-repo facts this file cannot
/// verify without touching the sealed protocol package). `ppgGreen` (the
/// green channel, @29/31) is NOT declared — it lands in `samples`, not a
/// substrate column any metric reads. `accelHighRate` is NOT declared — R10's
/// 100 Hz stream is ephemeral and never persisted (invariant 1), and a 1 Hz
/// accel bound is invalid there anyway (see `signals.dart`).
const Map<InputSignal, Duration> kWhoopGen4Signals = <InputSignal, Duration>{
  InputSignal.hr1Hz: Duration(seconds: 1), // hr u8@17
  InputSignal.rrIntervals: Duration(seconds: 1), // rrCount@18 + i16LE pairs@19
  InputSignal.accel1Hz: Duration(seconds: 1), // f32 @36/40/44
  InputSignal.ppgRedIr: Duration(seconds: 1), // u16 @64/66
  // u16 @72: a temperature CANDIDATE, relative (not degrees, not a body
  // temperature). @68 is not a temperature and is no longer declared as one.
  InputSignal.skinTempRaw: Duration(seconds: 1),
};

/// The signals this ring supplies.
const Map<InputSignal, Duration> kOuraSignals = {
  InputSignal.hrSparse: Duration(minutes: 5),
  InputSignal.rrIntervals: Duration.zero,
  InputSignal.skinTempC: Duration.zero,
  InputSignal.deviceStages: Duration.zero,
  InputSignal.deviceHrv: Duration(minutes: 5),
  InputSignal.deviceSpo2: Duration(seconds: 1),
};

/// The signals this ring supplies. The 5-min
/// cadence is the ring's nominal record interval.
const Map<InputSignal, Duration> kUltrahumanSignals = {
  InputSignal.hrSparse: Duration(minutes: 5),
  InputSignal.steps: Duration(days: 1),
  InputSignal.skinTempC: Duration(minutes: 5),
  InputSignal.activityLevel: Duration(minutes: 5),
  InputSignal.deviceHrv: Duration(days: 1),
  InputSignal.deviceSpo2: Duration(days: 1),
};

/// The signals this band supplies: one HR reading per stored minute, its
/// daily step total and its own per-minute sleep kind.
const Map<InputSignal, Duration> kMiBand234Signals = {
  InputSignal.hrSparse: Duration(minutes: 1),
  InputSignal.steps: Duration(days: 1),
  InputSignal.deviceStages: Duration(minutes: 1),
};

/// The signals this watch supplies (HR in the v7+ minute record), its daily
/// step total and its own sleep periods.
const Map<InputSignal, Duration> kPebbleSignals = {
  InputSignal.hrSparse: Duration(minutes: 1),
  InputSignal.steps: Duration(days: 1),
  InputSignal.deviceStages: Duration.zero,
};

/// What the device supplies: heart rate, a daily step total, its own sleep
/// stages and a few vendor figures.
const Map<InputSignal, Duration> kPolarLoopSignals = {
  InputSignal.hrSparse: Duration(minutes: 5),
  InputSignal.steps: Duration(days: 1),
  InputSignal.deviceStages: Duration.zero,
  InputSignal.vendorScalars: Duration.zero,
};

/// The signals this ring supplies.
const Map<InputSignal, Duration> kColmiSignals = {
  InputSignal.hrSparse: Duration(minutes: 5),
  InputSignal.steps: Duration(days: 1),
  InputSignal.skinTempC: Duration(minutes: 30),
  InputSignal.deviceHrv: Duration(days: 1),
  InputSignal.deviceStages: Duration.zero,
  InputSignal.deviceSpo2: Duration(days: 1),
  InputSignal.deviceStress: Duration(days: 1),
};

/// The signals this strap supplies.
const Map<InputSignal, Duration> kHelioStrapSignals = {
  InputSignal.hrSparse: Duration(minutes: 1),
  InputSignal.steps: Duration(minutes: 1),
  InputSignal.skinTempC: Duration(minutes: 1),
  InputSignal.deviceStress: Duration(minutes: 1),
  InputSignal.deviceHrv: Duration(minutes: 2),
  InputSignal.deviceResp: Duration(minutes: 30),
  InputSignal.deviceSpo2: Duration(minutes: 5),
  InputSignal.deviceStages: Duration.zero,
  InputSignal.vendorScalars: Duration.zero,
};

/// The signals this watch supplies: monitoring HR, about once a minute; its
/// daily step total; its own sleep levels (variable-length periods); its
/// own nightly HRV and respiration; its own SpO2 and stress, as daily means.
///
const Map<InputSignal, Duration> kGarminSignals = {
  InputSignal.hrSparse: Duration(minutes: 1),
  InputSignal.steps: Duration(days: 1),
  InputSignal.deviceStages: Duration.zero,
  InputSignal.deviceHrv: Duration(days: 1),
  InputSignal.deviceResp: Duration(days: 1),
  InputSignal.deviceSpo2: Duration(days: 1),
  InputSignal.deviceStress: Duration(days: 1),
};

/// HR sensor signals shared by `ble_hrs`, `polar_pmd` and `coros`: sparse HR
/// plus RR at 1 s.
const Map<InputSignal, Duration> kHrSensorSignals = {
  InputSignal.hrSparse: Duration(seconds: 1),
  InputSignal.rrIntervals: Duration(seconds: 1),
};

/// `BandAdapter.signals`, by `device.adapter_id` — what M6's per-device
/// filter (final-plan §6.1, §6.5) reads with no query at all.
///
/// DRIFT FROM THE OBVIOUS `Map<String, BandAdapter>` SHAPE (M1 did not add
/// this — verified via grep, zero matches — so M6 adds it here per §1's own
/// fallback instruction). `WhoopFramedAdapter` needs a live `BleEngine` to
/// construct (`whoop_gen4.dart`) and there is no such instance at this
/// static, top-level scope; `OuraAdapter` needs a pairing key. Every adapter's
/// `signals` getter returns one of the consts defined above, so this table and
/// the adapters share a single declaration and cannot drift.
///
/// gen5 reuses gen4's map: `kWhoopGen5`'s own doc comment states "same inner
/// payload layout as gen4 — only the envelope differs", so gen4's declared
/// signal set is the verified fact for gen5 too, not a guess.
const Map<String, Map<InputSignal, Duration>> kAdapterSignals =
    <String, Map<InputSignal, Duration>>{
      kWhoopGen4Id: kWhoopGen4Signals,
      kWhoopGen5Id: kWhoopGen4Signals,
      kBleHrsId: kHrSensorSignals,
      kOuraId: kOuraSignals,
      kPolarPmdId: kHrSensorSignals,
      kCorosId: kHrSensorSignals,
      kUltrahumanId: kUltrahumanSignals,
      kMiBand234Id: kMiBand234Signals,
      kPebbleId: kPebbleSignals,
      kPolarLoopId: kPolarLoopSignals,
      kColmiId: kColmiSignals,
      kHelioStrapId: kHelioStrapSignals,
      kThermometerId: <InputSignal, Duration>{},
      kMiScaleCompositionId: <InputSignal, Duration>{},
      kMiScale2Id: <InputSignal, Duration>{},
      kGarminId: kGarminSignals,
    };

/// POLICY EXCEPTION PE-1 (docs/internal/sparse_device_analytics_architecture.md
/// §1, owner decision 2026-11-22): the families whose OWN RMSSD readings
/// (`decoded_onehz.dev_rmssd_ms`, raw timestamped samples in ms) our readiness
/// may take as its HRV input, on a night no strap's beats gave our own.
/// Raw samples only: a device's stress score, readiness, PAI, ODI or any
/// aggregate it made stays in `observation`, display-only, forever. A family
/// not listed here contributes nothing even with samples on disk.
const Set<String> kDeviceRmssdFamilies = {kHelioStrapId};

/// [adapterId]'s [DeviceCategory], or null for an id this build has no
/// entry for.
DeviceCategory? categoryOf(String? adapterId) {
  for (final e in deviceCatalogue) {
    if (e.id == adapterId) return e.category;
  }
  return null;
}

/// The signals one adapter declares, or empty for an id this build has no
/// entry for — mirrors `bandLabelFor`'s null-is-honest shape
/// (`devices.dart:122-127`): an unknown device is never quietly filed under
/// the nearest one we know.
Set<InputSignal> declaredSignals(String? adapterId) =>
    kAdapterSignals[adapterId]?.keys.toSet() ?? const {};
