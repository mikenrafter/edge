// What features see of the small stores. The owners sit beside this folder and
// are built by `buildSmallStores`, which main calls.

/// What a small write did. The caller must look at it.
sealed class Step {
  const Step();
}

/// This call made the change, and it is on disk.
final class Done extends Step {
  const Done();
}

/// Nothing to change. Never used for a write that failed.
final class AlreadyDone extends Step {
  const AlreadyDone();
}

/// Nothing was stored. [error] keeps its type, such as `StoreRefused`.
final class StepFailed extends Step {
  const StepFailed(this.error);
  final Object error;
}

/// The longest a claim may be kept. The app's only fire-once ledger so far
/// keeps its keys this long (`FiredKeyStore.retentionDays`).
const longestClaim = Duration(days: 14);

/// Lets exactly one caller do a thing. Alerts keep their own ledger behind
/// `NotificationCenter.emit`.
abstract interface class Claims {
  /// Done for exactly one caller until [keep] has passed. A repeat does not
  /// extend it. On [StepFailed], do not do the thing; try at the next occasion.
  /// [keep] runs from 1 ms to [longestClaim]. Anything else is refused.
  Future<Step> take(String feature, String key, {required Duration keep});

  /// Releases whatever claim now holds this key. Call it only for a claim you
  /// took and that has not expired: a late call releases the next holder's.
  /// On [StepFailed] do nothing, the claim ends at its own time.
  Future<Step> giveBack(String feature, String key);

  /// Deletes every expired claim, so keys nobody uses again do not pile up.
  /// Expired claims already count as gone without it.
  Future<Step> sweep();
}

/// An IANA zone id with the offset the phone used at that instant.
typedef ZoneSample = ({String zoneId, int offsetMin, int atMs});

/// Where the phone's clock was set, one row per change of id or offset.
abstract interface class ZoneLog {
  /// AlreadyDone when the last row has the same id and offset. A sample that
  /// differs but is not newer than that row fails, and history stays as it is.
  /// On [StepFailed] the last known zone stands until the next capture.
  Future<Step> saw(String zoneId, int offsetMin, int atMs);

  /// [saw] for a zone that must first be read. A store replaced while [sample]
  /// runs refuses the result.
  Future<Step> observe(Future<ZoneSample> Function() sample);
}
