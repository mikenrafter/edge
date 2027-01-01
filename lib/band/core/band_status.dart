/// The one connection state a screen renders. Ordered by priority in
/// [bandStatusFor], most-blocking first.
enum BandCondition {
  bluetoothDenied,
  bluetoothOff,
  bluetoothUnsupported,

  /// Bond refused repeatedly ⇒ auto-reconnect is PAUSED. Nothing is retrying.
  reconnectPaused,

  /// The link comes up but the band rejects the encryption key.
  repairNeeded,

  /// The phone keeps failing to store what the band sends.
  saveFailed,

  /// A batch is stuck un-confirmed and the band keeps re-sending it.
  syncStuck,

  /// The band holds newer data than it will hand over.
  strapUnresponsive,

  /// Syncs complete carrying no sensor data — the band's clock has lost sync.
  clockLost,

  /// The band is on a firmware that withholds all data until a WHOOP-signed
  /// membership token is on it (edge#673), and no data is arriving.
  firmwareLocked,

  connected,
  connecting,
  scanning,
  disconnected,
}

/// A named connection state with the copy that goes with it. The copy lives
/// here, not in the UI, so the mapping is unit-testable and every surface that
/// shows the link (home, devices, pairing, a background notification) says the
/// same thing about the same state.
class BandStatus {
  final BandCondition condition;

  /// Names the state. Never "Something went wrong".
  final String title;

  /// Why it is in that state, and what it means for the user's data.
  final String reason;

  /// The way forward, or null when there is genuinely nothing to do.
  final String? fix;

  /// Set only for [BandCondition.reconnectPaused] — the count already baked
  /// into [reason]'s English text, carried separately so a UI layer can
  /// re-render the reason in another language without re-parsing it.
  final int? bondRefusals;

  const BandStatus(this.condition, this.title, this.reason,
      {this.fix, this.bondRefusals});

  /// True for the states that need to be shown. The four ordinary link states
  /// (connected/connecting/scanning/disconnected) are the app's normal
  /// vocabulary and do not need a failure card.
  bool get isFault =>
      condition != BandCondition.connected &&
      condition != BandCondition.connecting &&
      condition != BandCondition.scanning &&
      condition != BandCondition.disconnected;
}
