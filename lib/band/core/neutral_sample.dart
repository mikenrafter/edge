/// What a stored timestamp actually IS for a given band.
///
/// The distinction is load-bearing and it is not cosmetic. A WHOOP record
/// carries the instant the band itself stamped on the reading; a `0x2A37`
/// strap carries beat-to-beat DURATIONS and no clock at all, so the only time
/// we can attach is the moment the notification reached this phone — which
/// BLE delivery jitter and stack batching move by tens of milliseconds.
///
/// RMSSD, pNN50 and everything else computed off the durations stay correct on
/// [arrival]. Lomb-Scargle, `cvhr_per_hour`, `spanSec` and anything else that
/// reads the time AXIS must refuse on it (MULTIBAND_PLAN §3.2, §5.3). This
/// enum is what lets that refusal be code instead of a doc note.
enum TimeAnchor {
  /// The source stamped the reading itself. Every WHOOP record.
  measured,

  /// The instant the sample reached the phone. Approximate, and never to be
  /// written into a column that means "where the beat was".
  arrival,
}

/// One sample, in the vocabulary of the substrate rather than of any band.
///
/// This is NOT a third name for `Substrate` and it is not a copy of protocol's
/// `Sample`. It is the adapter-facing shape of ONE `decoded_onehz` row plus
/// the `decoded_rr` beats belonging to that row, which is the real
/// contributor-facing contract (MULTIBAND_PLAN §3.6): it already encodes
/// absence as null, and it is the only place a band's bytes become neutral.
///
/// ABSENT IS NULL, NEVER ZERO. A notification that carried no heart rate
/// leaves [hr] null; it does not report 0 bpm, which the substrate reads as
/// the off-skin sentinel. A zero anywhere here is a measurement claim.
///
/// The field list is the `decoded_onehz` COLUMN SET, and it is deliberately
/// only as wide as something currently emits. Adding a nullable field later is
/// free — every constructor argument is named and optional — so a band that
/// brings accelerometer, optical or thermistor channels widens this class in
/// its own wave rather than having them declared here in advance.
class NeutralSample {
  /// What [tsEpoch] actually IS. Load-bearing, not cosmetic: RMSSD, pNN50 and
  /// SDNN stay correct on [TimeAnchor.arrival] because they are computed from
  /// the durations, while Lomb-Scargle, `cvhr_per_hour`, `spanSec` and
  /// `night_hrv_shape` read the time AXIS and must REFUSE on it.
  final TimeAnchor anchor;

  /// Whole seconds since the Unix epoch. Seconds, not milliseconds, because
  /// `decoded_onehz` is keyed at one row per second and `ts_ms` is exactly
  /// `rec_ts * 1000` (ASSUMPTIONS A2).
  final int tsEpoch;

  /// Beats per minute, or null when this sample carries no heart rate. Never 0
  /// — the substrate treats 0 as the off-skin sentinel.
  final int? hr;

  /// Beat-to-beat DURATIONS in milliseconds, in the order the band sent them.
  /// Empty means "not reported", never "no beats".
  final List<int> rrMs;

  /// Skin temperature in ABSOLUTE degrees Celsius, or null.
  ///
  /// It lands in `decoded_onehz.skin_temp_c` and NEVER in `skin_temp_raw`,
  /// which is a relative ADC count on the bands that have one. They are
  /// different quantities: a raw count is only meaningful against a per-family
  /// calibration, a Celsius reading is meaningful on its own, and putting one
  /// in the other's column would give every consumer of that column a number in
  /// the wrong units with no way to tell.
  ///
  /// There is deliberately no [InputSignal] for it — I8 names the raw-ADC input
  /// specifically — so a band supplying this declares no signal for it and no
  /// metric is claimed on its behalf.
  final double? skinTempC;

  /// The device's OWN RMSSD reading for this second, in ms, or null; and its
  /// own breathing-rate reading, breaths/min. Raw single-quantity samples in
  /// a physical unit, never a composite and never an aggregate the device
  /// made (its night mean is an observation). They land in
  /// `decoded_onehz.dev_rmssd_ms` / `dev_resp_brpm`, and the ONLY reader is
  /// `compute/inputs/device_night_samples.dart`, for a family listed in
  /// `kAdmittedDeviceSamples` (policy exception PE-1,
  /// docs/internal/sparse_device_analytics_architecture.md §1).
  final double? deviceRmssdMs;
  final double? deviceRespBrpm;

  /// This second's mean acceleration in g, or null when the device sent none.
  /// Lands in `decoded_onehz.ax/ay/az`, the columns a band's gravity uses; the
  /// axes are the device's own, which is all an angle CHANGE needs.
  final (double x, double y, double z)? accelG;

  /// Anything the band emitted that we do not have a column for, under the
  /// band's OWN name for it (owner rulings R1-R3: capture everything, decide
  /// what to do with it later). Never an input to a derivation, never in a
  /// baseline, and never sharing a key with a number we compute ourselves.
  final Map<String, Object?> vendor;

  /// When each of [rrMs]' beats ENDED, epoch ms, parallel to it; null when
  /// not kept. Set by the host for an arrival-anchored strap, off the beat
  /// chain itself ([BandHost]), so a beat keeps its own time instead of the
  /// second its notification arrived in.
  final List<int>? beatTsMs;

  /// Milliseconds that passed before [rrMs]' first beat with no interval
  /// banked for them (records the sensor flagged or dropped), 0 when none.
  /// The host's beat chain advances over it on an arrival-anchored strap, so
  /// the beat after a hole is not stamped early and the hole is not read as
  /// contiguous beats.
  final int gapMs;

  const NeutralSample({
    required this.anchor,
    required this.tsEpoch,
    this.hr,
    this.rrMs = const <int>[],
    this.skinTempC,
    this.deviceRmssdMs,
    this.deviceRespBrpm,
    this.accelG,
    this.vendor = const <String, Object?>{},
    this.beatTsMs,
    this.gapMs = 0,
  });
}
