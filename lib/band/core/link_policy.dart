// The one entry to the pure link rules. lib/sync/sync_policy.dart forwards part
// of it for tests that still import the old path. Nothing behind it touches
// BLE, the DB or Flutter.
//
// WHOOP 4.0 only (the only family OpenStrap supports). A prior speculative
// Whoop5EmptyOffloadTracker was removed — unwired, untested dead code with no
// real WHOOP5 offload path to integrate with. Write its real equivalent
// alongside actual WHOOP5 support when that's built; it won't be identical
// to the speculative shape anyway once real integration requirements exist.
export 'backfill.dart';
export 'band_prompt.dart';
export 'link_health.dart';
export 'link_power.dart';
export 'link_timing.dart';
export 'record_clock.dart';
