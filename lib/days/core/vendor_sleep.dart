// Stored vendor nights and their projections. Device selection stays in compute.

/// One 30 s (or longer) epoch the band staged, in epoch seconds, half-open.
class VendorEpoch {
  final int startSec;
  final int endSec;

  /// 'wake' | 'light' | 'deep' | 'rem', or 'unobserved' for a hole inside a
  /// night we staged ourselves.
  final String stage;
  const VendorEpoch(this.startSec, this.endSec, this.stage);
}

/// The sleep stages a device family can actually tell apart. A stage missing
/// here is one the device folds into another (Mi Band's light sleep holds its
/// REM), so its absence from a night is not "no REM". Unlisted families
/// report all four.
const Map<String, Set<String>> kVendorStagesReported = {
  'miband234': {'wake', 'light', 'deep'},
  'pebble': {'light', 'deep'},
  kHrWindowNightSource: {},
};

Set<String> vendorStagesReported(String? family) =>
    kVendorStagesReported[family] ?? const {'wake', 'light', 'deep', 'rem'};

/// [VendorNight.source] of a night WE staged off a ring's own records
/// (inputs/ultrahuman_inputs.dart): it stages the day as ours ('auto'), not
/// as the device's.
const String kOurRingNightSource = 'hr_5min_stager';

/// [VendorNight.source] of a night WE staged off a wearable's own raw seconds
/// (inputs/raw_inputs.dart), by the stager a band's night goes through. Ours
/// ('auto'), and ahead of the device's own hypnogram.
const String kRawNightSource = 'accel_hr_1hz_stager';

/// Marks such a night's banked candidate, so its device's own hypnogram never
/// displaces it and it displaces that hypnogram whichever runs longer.
const String kRawNightFlag = 'RAW_NIGHT';

/// [VendorNight.source] of a night that is our HR-led window alone, off a
/// ring that gives HR and nothing to stage by (inputs/colmi_inputs.dart): one
/// epoch, no stages ([kVendorStagesReported]). Ours, from the HR fallback
/// ('auto_fallback'), not the device's.
const String kHrWindowNightSource = 'hr_5min_window';

/// The point list a night is drawn and read from: each epoch's stage from its
/// start, closed by a final point at wake. A stretch no epoch covers gets an
/// `unobserved` boundary where the epoch before it ends, so a reader of the
/// list never carries that epoch's stage across the hole.
List<Map<String, Object?>> vendorHypnogram(
    List<VendorEpoch> epochs, int wakeSec) {
  final out = <Map<String, Object?>>[];
  for (var i = 0; i < epochs.length; i++) {
    final e = epochs[i];
    out.add({'t': e.startSec, 'stage': e.stage});
    final next = i + 1 < epochs.length ? epochs[i + 1].startSec : wakeSec;
    if (next > e.endSec) out.add({'t': e.endSec, 'stage': 'unobserved'});
  }
  final last = epochs.last;
  out.add({
    't': wakeSec,
    'stage': last.endSec < wakeSec ? 'unobserved' : last.stage,
  });
  return out;
}

/// Seconds per stage over a night's epochs — the unit every minute figure is
/// built on.
///
/// Sum FIRST. Two neighbouring epochs can each be under a minute (30 s light +
/// 30 s deep) and still make one, so a minute is only lost if the flooring
/// happens before the addition. Non-positive spans are skipped rather than
/// subtracting from a stage's total.
Map<String, int> vendorStageSeconds(List<VendorEpoch> epochs) {
  final secs = <String, int>{};
  for (final e in epochs) {
    final span = e.endSec - e.startSec;
    if (span <= 0) continue;
    secs[e.stage] = (secs[e.stage] ?? 0) + span;
  }
  return secs;
}

/// Whole minutes per stage, for the per-stage table.
///
/// Floored per stage ON PURPOSE: a stage whose own total is under a minute
/// reads 0 m rather than claiming a minute it did not hold. The night's total
/// is [vendorSleepMinutes], which sums the seconds first.
Map<String, int> vendorStageMinutes(List<VendorEpoch> epochs) => {
      for (final e in vendorStageSeconds(epochs).entries)
        e.key: e.value ~/ 60,
    };

/// Whole minutes ASLEEP (every stage except wake) over a night.
///
/// The non-wake SECONDS are summed before the one `~/ 60`. Flooring each stage
/// first drops a minute that 30 s light + 30 s deep really did contribute, so
/// `duration_min` read short against the night's own window. Awake is excluded
/// because this is time asleep, not time in bed.
int vendorSleepMinutes(List<VendorEpoch> epochs) {
  final secs = vendorStageSeconds(epochs);
  return secs.entries
          .where((e) => e.key != 'wake')
          .fold<int>(0, (s, e) => s + e.value) ~/
      60;
}

/// One night of one device's epochs, as `vendor_sleep_epoch` groups them.
class VendorNight {
  final String deviceId;
  final String source;
  final int decodedAtSec;

  /// Sorted by [VendorEpoch.startSec].
  final List<VendorEpoch> epochs;
  const VendorNight({
    required this.deviceId,
    required this.source,
    required this.decodedAtSec,
    required this.epochs,
  });

  int get onsetSec => epochs.first.startSec;
  int get offsetSec => epochs.last.endSec;
}
