import '../../store/core/derivation_identity.dart' show kAlgoVersion;

/// First algo version whose gen4 skin temp comes from u16@72. Older gen4 (or
/// unstamped) days hold u16@68 counts and stay out of baselines and records.
const int kGen4TempCutover = 146;

/// The skin-temp nights the baseline admits: not imported, not another
/// family's, not stamped below the temp cutover for gen4, and stamped at all
/// (no stamp, nothing says it is not a u16@68 night). Shared by the baseline
/// loader and the `need_baseline` night count so they cannot drift.
Set<String> skinTempAdmittedDates(
  Iterable<String> dates,
  Set<String> imported,
  Set<String> foreignFamily,
  List<Map<String, dynamic>> versions,
) {
  final stamped = <String>{};
  final legacy = <String>{};
  for (final r in versions) {
    final d = r['date'];
    if (d is! String) continue;
    stamped.add(d);
    if (isLegacyGen4Temp(
        r['algo_version'] as num? ?? kAlgoVersion, r['device_family'])) {
      legacy.add(d);
    }
  }
  return {
    for (final d in dates)
      if (stamped.contains(d) &&
          !legacy.contains(d) &&
          !imported.contains(d) &&
          !foreignFamily.contains(d))
        d,
  };
}

/// True for a stored day whose skin temp is the legacy @68 quantity.
bool isLegacyGen4Temp(num? algoVersion, Object? family) =>
    (algoVersion ?? kAlgoVersion) < kGen4TempCutover &&
    (family == null || family == 'gen4');
