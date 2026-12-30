// What features see of the small stores. The owners sit beside this folder and
// are built by `buildSmallStores`, which main calls.
import 'package:sqflite/sqflite.dart' show Transaction;

import 'tables.dart' show EraseKind;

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

/// The operation failed. A paged sweep may have committed earlier pages.
/// [error] keeps its type, such as `StoreRefused`.
final class StepFailed extends Step {
  const StepFailed(this.error);
  final Object error;
}

/// The longest a claim may be kept. Provisional: no feature takes claims yet,
/// so this borrows the notification ledger's `FiredKeyStore.retentionDays`.
/// Settle it by what the first real caller needs.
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

/// Deletes one item and records a mark for restore. Restores compare edit times
/// with the mark. Correcting a clock that was ahead can let an older copy return.
/// The item's table must have registered an `EraseOwner`. A reset clears the
/// marks and makes none.
abstract interface class EraseLog {
  /// AlreadyDone when there is no such item; that leaves no mark. On
  /// [StepFailed] the item is still there.
  Future<Step> delete(EraseKind kind, String id);

  /// [delete] for a caller that is already writing: true if it deleted the
  /// item. It throws on failure, so the caller's write rolls back too.
  Future<bool> deleteIn(Transaction txn, EraseKind kind, String id);

  /// An immutable event must never be recorded again, even if a clock
  /// rollback makes the deletion time unusable for comparing edits.
  Future<bool> hasMark(Transaction txn, EraseKind kind, String id);

  /// When this id was last deleted, or null. An item made again under the same
  /// id needs a later edit stamp, or the next restore removes it.
  Future<int?> erasedAt(Transaction txn, EraseKind kind, String id);
}

/// One listed row. [bytes] and [why] are from when it was first seen.
final class UnreadableRow {
  const UnreadableRow({
    required this.table, required this.rowKey, required this.bytes,
    required this.firstSeenMs, required this.why,
  });
  final String table, why;

  /// The full key as a JSON list.
  final String rowKey;
  final int bytes, firstSeenMs;
}

enum SourceState { unreadable, readable, missing }

/// What a listed row holds now. [contents] can be private and is only for
/// comparing on erase: never show, log or store it.
final class InspectedRow {
  const InspectedRow(this.row, this.state, {this.bytes, this.contents});
  final UnreadableRow row;
  final SourceState state;

  /// The size now, when it is unreadable.
  final int? bytes;
  final Map<String, Object?>? contents;
}

/// Rows that could not be read. They stay where they are, and listed, until
/// the wearer erases them one at a time. Raw band records are never listed.
abstract interface class UnreadableRows {
  /// Report a row whose own contents cannot be decoded, never a read that
  /// failed. [key] is its full key in the order of the table's `mergeKey`,
  /// [bytes] the encoded size, and [why] a short code such as `bad_json`,
  /// without anything from the row. AlreadyDone keeps the first report. On
  /// [StepFailed] carry on with the other rows; the next read reports again.
  Future<Step> saw(String table, List<Object> key,
      {required int bytes, required String why});

  Future<({int count, int bytes})> total();

  /// At most 400 rows in a fixed order, starting after [after].
  Future<List<UnreadableRow>> page({UnreadableRow? after});

  /// Looks at the row itself. Throws if no owner can verify it.
  Future<InspectedRow> inspect(UnreadableRow row);

  /// Deletes the inspected row and its listing together. Fails, and deletes
  /// nothing, if the row is no longer the same. This leaves no deletion mark,
  /// so a restore may bring back an older copy.
  Future<Step> erase(InspectedRow target);

  /// Drops only the listing, and only if the row is readable again or gone.
  Future<Step> dismiss(UnreadableRow row);
}
