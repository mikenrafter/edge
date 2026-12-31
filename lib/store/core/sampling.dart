// Shared sampling conventions. Raw record decoding stays in compute/substrate.

/// Physiological bound on a 1 Hz heart rate (bpm), inclusive.
///
/// HUMAN PHYSIOLOGY, NOT A SENSOR PROPERTY, so it is the same number on every
/// band: no heart beats 24 times a minute or 231 times a minute for a whole
/// second. Nothing about the strap moves it, which is why it does not go
/// through `calibrationFor` and why an unstamped record still gets it.
///
/// It exists because the gen4 TRUSTED decode path (v24 / v12) returns the HR
/// byte verbatim with no bound — the protocol's `_physiologicallyPlausible`
/// gate runs only on the best-effort versions, and gen5 v18 bounds it
/// independently — so one corrupt-but-CRC-valid byte of 250 used to pass the
/// `hr > 0` filter and land straight in the day's max HR. Applying it in the
/// protocol would cost the WHOLE record (accel and RR with it); applied here it
/// costs only the second.
const int kMinPlausibleHr = 25;
const int kMaxPlausibleHr = 230;

/// [raw] when it is a heart rate a human can have, else NULL — the reading is
/// refused, never clamped to the bound (a corrupt byte must not become a
/// plausible reading) and never reported as a measurement of anything else.
///
/// Callers that must land it in the dense [Substrate.hr] array write
/// `plausibleHrOrNull(raw) ?? 0`, 0 being that array's ONE "no usable HR this
/// second" value — see [Substrate.hr] for why that is not a claim about wear.
int? plausibleHrOrNull(int raw) =>
    (raw >= kMinPlausibleHr && raw <= kMaxPlausibleHr) ? raw : null;

/// Physiological bound on one R-R interval (ms), inclusive — the [kMinPlausibleHr]
/// / [kMaxPlausibleHr] window expressed as the gap between two beats, widened
/// at the long end because a single interval is not a rate: one dropped beat
/// doubles the gap without the heart doing anything unusual, and 2,400 ms still
/// sits inside the range an ordinary Malik/Lipponen ectopic filter is built to
/// see and correct. Below 250 ms (240 bpm sustained across one beat) it is not
/// a beat detection.
const int kMinPlausibleRrMs = 250;
const int kMaxPlausibleRrMs = 2400;

/// [rrMs] when it is an interval a human heart can produce, else NULL.
double? plausibleRrOrNull(num rrMs) =>
    (rrMs >= kMinPlausibleRrMs && rrMs <= kMaxPlausibleRrMs)
    ? rrMs.toDouble()
    : null;

/// The largest acceleration MAGNITUDE (g) a wrist can hold for a WHOLE SECOND.
///
/// These samples are one-second gravity vectors, not raw 100 Hz: an impact, a
/// swing and a free-fall are all sub-second transients that average away before
/// they get here, so this bounds a SUSTAINED magnitude, not a peak. Holding 4 g
/// for a full second is ~3 g of net force for a second — aerobatics and
/// centrifuges, not anything a band is worn through.
///
/// It is deliberately NOT the part's full-scale range: an FSR is an encoding
/// choice, and a part configured to +/-2 g with a scale-error decoder sails
/// through a +/-16 g test. It is also deliberately far above protocol's
/// `_physiologicallyPlausible` gravity window (magSq 0.25..3.24, i.e. 0.5..1.8 g),
/// which assumes a low-pass-filtered gravity vector and had to be dropped from
/// the gen5 decoder in 539a97b because it rejected real workout seconds. There
/// is no lower bound here for the same reason: sustained low-g seconds are real
/// and only EXACT zero is evidence of a fill.
const double kMaxSustainedAccelG = 4.0;

/// Whether a 1 Hz gravity triplet is a MEASUREMENT.
///
/// Two rejections, both physical:
///   * exact `(0, 0, 0)` — no accelerometer reads zero on all three axes at
///     rest or in motion, so it is an all-zero payload (see
///     [Substrate.accelPresentAt] for what that costs if it is trusted).
///   * a magnitude above [kMaxSustainedAccelG] — see there.
bool accelPlausible(double ax, double ay, double az) {
  final magSq = ax * ax + ay * ay + az * az;
  return magSq > 0 && magSq <= kMaxSustainedAccelG * kMaxSustainedAccelG;
}

/// Where each beat in one record actually sits, in absolute epoch ms — or
/// null for a beat that cannot be placed. One entry per entry in [rrMs].
///
/// TWO PARTS, AND THEY ARE NOT EQUALLY SOLID. Read them separately.
///
/// THE ANCHOR IS MEASURED. `rec_ts + tsSubsec/32768` is the record's own
/// timestamp, whole seconds and sub-second, exactly as the strap sent it.
/// This app has dropped the second half of that since forever, pinning every
/// record to a whole second. With no sub-second there is no anchor and every
/// beat here is null; a whole second is NOT substituted for one, because the
/// whole point of this column is to say something the old one could not.
///
/// THE PLACEMENT IS A MODEL, and it is one assumption wide: an R-R interval
/// is the gap ENDING at its beat (that part is the definition), and the LAST
/// beat a record reports sits at the record's timestamp. Everything else
/// follows — beat i is the anchor minus the intervals after it. The direction
/// is chosen because backwards is the only one that cannot place a beat in
/// the future, i.e. after the moment we were told about it; a forward walk
/// would also run every multi-beat record past its own second (the intervals
/// sum to 1,426 ms on a 2-beat record and 2,594 ms on a 4-beat one, measured)
/// and straight through the next record's.
///
/// WHAT THE INTERVALS DO NOT DO IS TILE THE SECOND. Over 81 uninterrupted
/// runs of 300+ consecutive records in a real export, the intervals sum to
/// 0.967 of the `rec_ts` span (0.960-0.990 across runs) — so the beat train is
/// a CHAIN that runs a few percent short, which is what a handful of rejected
/// beats looks like, and not a set of per-second buckets. Several of a
/// record's intervals reach back out of its own second. Per-record placement
/// is nevertheless what THIS path can do — records arrive batched, out of
/// order and with gaps, so no cross-record chain is available at the write —
/// and a consumer that wants the chain can walk `rr_ms` itself.
///
/// WHAT MOVES AND WHAT DOES NOT, now that `Substrate.rrTsMs` is fed from here
/// rather than from the `rec_ts * 1000` staircase. The INTERVAL SERIES does
/// not move at all — same values, same order — so `hrvTime(nn)` with no time
/// axis is bit-identical, and so is SDNN, which never pairs. Everything that
/// takes the axis does move: a Lomb-Scargle periodogram handed beats where
/// they happened, a beat put on the same axis as a motion sample, a real
/// inter-record gap. That includes RMSSD and pNNx as production calls them
/// (`hrvTime(nn, nnTimesMs: …)`), because the axis decides which successive
/// pairs count as CONTIGUOUS — measured at +0.03% RMSSD / +0.6% pNN50 over a
/// real 6 h block of 27,114 beats.
///
/// A non-positive interval BREAKS THE CHAIN: the gap before that beat is
/// unknown, so every EARLIER beat in the record becomes unplaceable and gets
/// null rather than a position computed as if the missing gap were zero.
List<int?> beatTimesMs(int recTs, int? tsSubsec, List<int> rrMs) {
  final out = List<int?>.filled(rrMs.length, null);
  if (tsSubsec == null || rrMs.isEmpty) return out;
  // THE TICK COUNT IS BOUNDED, for the same reason [kMaxPlausibleHr] is: this
  // is a u16 read straight off the wire, and a corrupt-but-CRC-valid one is
  // still a number. Ticks are 1/32768 s, so only 0..32767 is a SUB-second;
  // 40000 would put the anchor 1.22 s past the record it came from and walk
  // every beat in it into the wrong second. `beat_ts_ms` is read now, and the
  // axis is what decides which successive pairs count as contiguous for RMSSD
  // and pNNx — so an out-of-range tick is refused, not clamped: null is this
  // function's own word for "cannot be placed".
  if (tsSubsec < 0 || tsSubsec >= 32768) return out;
  final anchor = recTs * 1000 + (tsSubsec * 1000) ~/ 32768;
  var back = 0;
  for (var i = rrMs.length - 1; i >= 0; i--) {
    // Beat i's OWN placement never depends on rrMs[i] — that interval is the
    // gap BEFORE beat i, which only matters for placing beat i-1. Set first,
    // using whatever `back` the beats after i already earned.
    out[i] = anchor - back;
    // Only a PLAUSIBLE interval may extend the chain past this beat. The
    // caller drops an implausible-but-positive interval (`plausibleRrOrNull`
    // in `decodeSubstrate`) exactly as it drops a non-positive one, so an
    // interval outside kMinPlausibleRrMs..kMaxPlausibleRrMs must not still
    // walk every EARLIER beat back by it — that would let a rejected reading
    // silently displace a beat that is kept.
    final rr = plausibleRrOrNull(rrMs[i]);
    if (rr == null) break;
    back += rr.toInt();
  }
  return out;
}

/// Hold a beat time axis non-decreasing — WITHOUT moving a single interval.
///
/// `beat_ts_ms` is a RECONSTRUCTED beat position: `beatTimesMs` anchors on the
/// record's sub-second stamp under the model that the record's LAST beat sits
/// at that stamp, then walks the intervals backwards from it. The anchor is
/// measured; the placement is modelled. When two adjacent records' anchors sit
/// closer together than one beat, the model puts record N+1's beat 0 EARLIER
/// than record N's last beat, and beats are emitted in record order — so the
/// axis steps backwards. Real, not theoretical: 94 inversions across 39,066
/// beats in one day on a live install, every one at `beat_index = 0`, by
/// 7-672 ms.
///
/// Analytics binary-searches this axis (`_cleanBeatsInWindow`) and asserts it
/// is non-decreasing. That assert is compiled out in release, so a release
/// build does not throw — it silently mis-selects each window's beats instead,
/// which is the worse failure of the two.
///
/// THE ORDER IS NOT WHAT IS WRONG. Beats arrive in the order the strap detected
/// them and that order IS the rhythm — `beat_clock_read_path_test` pins it as
/// the contract it is. Only the modelled placement is repaired, and by the
/// least it can be: each beat is held no earlier than the one before it. A sort
/// would reshuffle a true interval series to satisfy an assert.
///
/// A held beat lands on a zero-length gap, which the axis already allows and
/// already contains: the `rr_ts_ms` staircase fallback puts a whole record's
/// beats on one millisecond, and analytics' window gather is written for those
/// ties (its lower bound is inclusive precisely so tied beats are not dropped).
void monotonizeBeatAxis(List<double> rrTsMs) {
  for (var i = 1; i < rrTsMs.length; i++) {
    if (rrTsMs[i] < rrTsMs[i - 1]) rrTsMs[i] = rrTsMs[i - 1];
  }
}

/// The widest gap, in seconds, between two readings still taken as one 1 Hz
/// run (a strap's seconds laid over a wearable's day): a dropped second or
/// two. A reading further off is a wearable's own and stands for its minutes.
///
/// ponytail: by timing alone, so a wearable reading landing within this many
/// seconds of a strap's last one is read as the strap's and spreads no
/// minutes; a per-second source channel would tell them apart.
const int kOneHzRunGapSec = 3;

/// Seconds between stored HR values, per family — the method tag ours
/// carries (`hr_1min`) and the cadence the substrate is checked against.
/// A family missing here gets no substrate at all (calibrationFor refuses).
const Map<String, int> kHrCadenceSec = {
  'garmin': 60,
  'helio_strap': 60,
  'polar_loop': 300,
  'pebble': 60,
  'miband234': 60,
  'ultrahuman': 300,
  'colmi': 300,
  'oura': 300,
};

/// Seconds each sample of ascending [ts] stands for: the gap to the next,
/// capped at the median gap (or [capSec]); the last takes the cap. 1
/// everywhere on a gapless 1 Hz stream.
List<int> sampleSpansSec(
  List<int> ts, {
  int? capSec,
  List<int>? capsSec,
  int? endSec,
}) {
  if (capsSec != null && capsSec.length == ts.length) {
    return [
      for (var i = 0; i < ts.length; i++)
        i + 1 < ts.length
            ? (ts[i + 1] - ts[i]).clamp(1, capsSec[i] < 1 ? 1 : capsSec[i])
            : endSec == null
            ? (capsSec[i] < 1 ? 1 : capsSec[i])
            : (endSec - ts[i]).clamp(1, capsSec[i] < 1 ? 1 : capsSec[i]),
    ];
  }
  if (ts.length < 2) return List<int>.filled(ts.length, capSec ?? 1);
  final median = capSec ?? medianGapSec(ts);
  return [
    for (var i = 0; i < ts.length; i++)
      i + 1 < ts.length ? (ts[i + 1] - ts[i]).clamp(1, median) : median,
  ];
}

/// The median gap of ascending [ts], at least 1 s; 1 with under two samples.
int medianGapSec(List<int> ts) {
  if (ts.length < 2) return 1;
  final gaps = [for (var i = 1; i < ts.length; i++) ts[i] - ts[i - 1]]..sort();
  final m = gaps[gaps.length ~/ 2];
  return m < 1 ? 1 : m;
}

const String kGarminFamily = 'garmin';

/// The Amazfit Helio Strap (`helio_strap.dart`). No column of its own: it is
/// served by the declaration-built [sparseColumn].
const String kHelioFamily = 'helio_strap';

/// The Polar Loop / 360 (`polar_loop.dart`). Like the Helio Strap it has no
/// column of its own: the declaration-built [sparseColumn] serves it. Its 24/7
/// heart rate is a run every few minutes, so it is held to the 5-minute
/// method every ring is.
const String kPolarLoopFamily = 'polar_loop';

/// Wearables which bank their own raw seconds.
const Set<String> kRawFamilies = {kPolarLoopFamily, kHelioFamily, kGarminFamily};

/// The method tags of a night staged off a wearable's own raw seconds, and of
/// the readiness composite that took its own beats' HRV.
const String kRawStagesMethod = 'accel_hr_1hz';
const String kOwnBeatsReadinessMethod = 'composite_rhr_own_beats';

/// The cursor that keeps a family's detailed recording switch: '1' is on.
String detailedRecordingCursor(String family) => 'detailed_recording:$family';
