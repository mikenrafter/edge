// One owner for optimistic writes and restore notifications across all routes.
import 'package:flutter/foundation.dart';

import '../days/core/activity_catalogue.dart' show activityByName;
import '../days/core/favorite_activities.dart';
import '../platform/prefs.dart';

class FavoriteActivities extends ChangeNotifier implements FavoriteActivityKeys {
  FavoriteActivities._();
  static final FavoriteActivities instance = FavoriteActivities._();

  int _writeGen = 0;
  String? _latest;

  @override
  List<String> get keys =>
      decodeFavoriteActivities(Prefs.getString(Prefs.favoriteActivities, ''));

  /// Toggles [key] immediately in the UI and persists via [Prefs.setStringAcked].
  /// Returns true if the platform acknowledged the write; on refusal, rolls
  /// back the optimistic cache entry (unless a newer write or restore
  /// superseded it) and notifies listeners.
  @override
  Future<bool> toggle(String key) async {
    if (activityByName(key) == null) return false;
    final prev = Prefs.getString(Prefs.favoriteActivities, '');
    final next = toggleFavoriteKey(keys, key);
    final gen = ++_writeGen;
    // setStringAcked updates SharedPreferences' cache before its first await,
    // so the star flips immediately.
    final encoded = _latest = encodeFavoriteActivities(next);
    final write = Prefs.setStringAcked(Prefs.favoriteActivities, encoded);
    notifyListeners();
    final ok = await write;
    if (!ok && _writeGen == gen) {
      // refused and still the newest: an older toggle's reload must not
      // reapply this value
      _latest = null;
      try {
        await Prefs.reload();
        // a newer toggle may have landed mid-reload; the reload read the old
        // stored value over its optimistic cache entry, so put it back
        if (_writeGen != gen && _latest != null) {
          await Prefs.setStringAcked(Prefs.favoriteActivities, _latest!);
        }
      } catch (_) {
        // a newer write/restore may have landed while reload was pending
        if (_writeGen == gen) {
          await Prefs.setStringAcked(Prefs.favoriteActivities, prev);
        }
      }
      notifyListeners();
    }
    return ok;
  }

  /// Backup restore rewrote [Prefs] underneath us: invalidate any older
  /// in-flight write and notify listeners so open screens reflect the restore.
  void reloaded() {
    // a pending rollback reload must reapply the restored value, not a
    // pre-restore toggle (Prefs was reloaded before this call)
    _latest = Prefs.getString(Prefs.favoriteActivities, '');
    _writeGen++;
    notifyListeners();
  }
}
