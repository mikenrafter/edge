/// Whether five manual zone thresholds are strictly ascending AND above the
/// sensor-dropout floor ([kHrFloorBpm]) — the one check both the profile
/// reader below and the zones-screen editor route through, so a fat-fingered
/// negative/zero/single-digit override (still "ascending") can never be
/// accepted on either path.
bool validManualZoneBounds(List<int> vals, {bool capTop = true}) {
  if (vals.length != 5) return false;
  if (vals[0] < kHrFloorBpm) return false;
  if (capTop && vals.last > kHrHardCeilBpm) return false;
  for (var i = 1; i < vals.length; i++) {
    if (vals[i] <= vals[i - 1]) return false;
  }
  return true;
}

/// Reads the manual zone override off a profile map — five ascending BPM
/// thresholds under `hr_zone_bounds`, or null when unset/malformed (wrong
/// length, non-numeric, below the floor, or not strictly ascending). Every
/// `trainingZones` caller routes through this so the override and its
/// validation cannot drift between the day pipeline, the live tick and the
/// zones screen.
List<int>? manualZoneBoundsFromProfile(Map<String, dynamic>? profile) {
  final raw = profile?['hr_zone_bounds'];
  if (raw is! List || raw.length != 5) return null;
  final vals = <int>[];
  for (final v in raw) {
    if (v is! num) return null;
    vals.add(v.round());
  }
  // no top cap here: an override saved before the editor capped it keeps
  // working; only new saves are bounded.
  return validManualZoneBounds(vals, capTop: false) ? vals : null;
}

/// Below this a sample is sensor dropout/garbage, not a heartbeat.
const int kHrFloorBpm = 30;

/// No human sustains a heart rate above this; anything higher is an artefact.
const int kHrHardCeilBpm = 220;
