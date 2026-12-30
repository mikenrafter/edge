// What a pairing says about a band: its id, its label, its generation and its
// source tier. lib/sync/paired_device.dart stores it.

/// The `SourceTier` a wrist band sits on (the enum name in
/// `ui2/profile/devices.dart` — measurement quality, which is the only thing
/// that decides precedence between two sources).
const String kBandSourceTier = 'wristOptical';

/// One pairing record. The values are kept as given; [cleanDeviceLabel] and
/// [cleanBandGeneration] are the rules every stored copy goes through.
class PairedMetadata {
  const PairedMetadata(this.remoteId, this.serial, {this.generation});

  final String remoteId; // BLE remote id (iOS: per-install UUID; Android: MAC)
  final String? serial;

  /// 'gen4' / 'gen5', pinned by service discovery on a previous connection, or
  /// null before any link has identified itself. A known-device reconnect
  /// skips scanning, so this is the only way the connect path can know the
  /// generation BEFORE discovery — which the gen5 bootstrap needs, because its
  /// PHY preference and bond position differ from gen4's proven flow.
  final String? generation;
}

/// The only two values [PairedMetadata.generation] may hold. `adapter_id` is
/// the whole registry's id space — a notify-only `ble_hrs` / `oura` row names
/// no framed generation — and this value ROUTES the connect order, so anything
/// else reads as unknown rather than steering the bootstrap.
String? cleanBandGeneration(String? g) =>
    (g == 'gen4' || g == 'gen5') ? g : null;

// Compiled once — cleanDeviceLabel is called from the ~1 Hz engine-state
// pipeline, and RegExp construction per call was pure per-tick waste.
final RegExp _labelSafeCharset = RegExp(r"^[A-Za-z0-9 '._-]+$");
final RegExp _labelHasAlnum = RegExp(r'[A-Za-z0-9]');

/// A WHOOP serial ("4C2248092") or a user-set strap name ("Abdul's WHOOP") is
/// made of letters, digits, spaces and a little ordinary punctuation. Anything
/// containing other characters (the "?*"-style junk a bad HELLO parse produced)
/// is rejected → null. Gates what we persist and display as the device label.
String? cleanDeviceLabel(String? s) {
  if (s == null) return null;
  final t = s.trim();
  if (t.isEmpty) return null;
  if (!_labelSafeCharset.hasMatch(t)) return null; // safe charset
  if (!_labelHasAlnum.hasMatch(t)) return null; // needs ≥1 alnum
  return t;
}
