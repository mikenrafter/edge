import 'package:sqflite/sqflite.dart' show Transaction;

import 'core/small_stores.dart';
import 'core/tables.dart' show EraseMarker;
import 'store_gate.dart';

/// Owns `feature_claim`. A claim has ended once now >= forget_after_ms, on the
/// phone's absolute clock, so midnight and time changes do not matter.
final class ClaimStore implements Claims {
  ClaimStore(this._gate, {int Function()? nowMs})
    : _nowMs = nowMs ?? (() => DateTime.now().millisecondsSinceEpoch);
  final StoreGate _gate;
  final int Function() _nowMs;

  static const _page = 400;

  @override
  Future<Step> take(String feature, String key, {required Duration keep}) =>
      _gate.step((txn) => takeIn(txn, feature, key, keep: keep));

  /// [take] for a caller that is already writing: true if this call won. It
  /// throws on failure, so the claim and the action roll back together.
  Future<bool> takeIn(Transaction txn, String feature, String key,
      {required Duration keep}) async {
    _check(feature, key);
    if (keep.inMilliseconds < 1 || keep > longestClaim) {
      throw ArgumentError.value(keep, 'keep',
          'must be from 1 ms to ${longestClaim.inDays} days');
    }
    final now = _nowMs();
    await _forget(txn, feature, key, now);
    await _sweepPage(txn, now);
    final held = await txn.rawQuery(
        'SELECT 1 FROM feature_claim WHERE feature = ? AND key = ?',
        [feature, key]);
    if (held.isNotEmpty) return false;
    await txn.rawInsert(
        'INSERT INTO feature_claim(feature,key,at_ms,forget_after_ms) '
        'VALUES(?,?,?,?)',
        [feature, key, now, now + keep.inMilliseconds]);
    // The insert's return value is a row id, which can be an earlier row's.
    final stored = await txn.rawQuery('SELECT changes() AS n');
    if (stored.single['n'] != 1) throw StateError('The claim was not stored');
    return true;
  }

  @override
  Future<Step> giveBack(String feature, String key) => _gate.step((txn) async {
    _check(feature, key);
    await _forget(txn, feature, key, _nowMs());
    return await txn.rawDelete(
        'DELETE FROM feature_claim WHERE feature = ? AND key = ?',
        [feature, key]) > 0;
  });

  // Each page is its own short write, so alarms, downloads and a reset get
  // their turn in between, and a running reset stops it.
  @override
  Future<Step> sweep() async {
    var any = false;
    while (true) {
      var removed = 0;
      final step = await _gate.step((txn) async =>
          (removed = await _sweepPage(txn, _nowMs())) > 0);
      if (step is StepFailed) return step;
      any = any || removed > 0;
      if (removed < _page) return any ? const Done() : const AlreadyDone();
      await Future<void>.delayed(Duration.zero);
    }
  }

  Future<int> _sweepPage(Transaction txn, int now) => txn.rawDelete(
      'DELETE FROM feature_claim WHERE rowid IN (SELECT rowid FROM '
      'feature_claim WHERE forget_after_ms <= ? LIMIT ?)', [now, _page]);

  // Not left to the page above, which may be full of other keys.
  Future<int> _forget(Transaction txn, String feature, String key, int now) =>
      txn.rawDelete('DELETE FROM feature_claim WHERE feature = ? AND key = ? '
          'AND forget_after_ms <= ?', [feature, key, now]);

  void _check(String feature, String key) {
    if (!EraseMarker.validId(feature) || !EraseMarker.validId(key)) {
      throw ArgumentError('A claim needs a feature and a key');
    }
  }
}
