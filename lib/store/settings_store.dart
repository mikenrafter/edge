import 'package:shared_preferences/shared_preferences.dart';

import 'core/settings.dart';
import 'core/tables.dart';

/// The preferences cache changes before a platform write is acknowledged.
/// All gesture bootstraps in this isolate share the pending capture.
final class SettingsStore {
  SettingsStore._(this._prefs);
  final SharedPreferences _prefs;
  static Future<bool>? _capturing;

  static Future<SettingsStore> open() async =>
      SettingsStore._(await SharedPreferences.getInstance());

  void _check(StoredSetting<Object> setting) {
    if (!kFeatureStores.any((f) => f.settings.contains(setting))) {
      throw ArgumentError.value(setting.key, 'setting', 'unregistered key');
    }
  }

  T? read<T extends Object>(StoredSetting<T> setting) {
    _check(setting);
    final value = _prefs.get(setting.key);
    if (value is! String) return null;
    // Keep each physical key visible to the independent backup audits.
    final raw = identical(setting, doubleTapSetting)
        ? _prefs.getString('gesture_double_tap')
        : value;
    if (raw == null) return null;
    try {
      return setting.decode(raw);
    } on FormatException {
      return null;
    } on TypeError {
      return null;
    }
  }

  Future<bool> write<T extends Object>(
    StoredSetting<T> setting,
    T value,
  ) async {
    _check(setting);
    if (!identical(setting, doubleTapSetting)) {
      throw ArgumentError('Recovery snapshots are write-once');
    }
    return _prefs.setString('gesture_double_tap', setting.encode(value));
  }

  /// Only an acknowledged recovery copy permits an automatic reset. If
  /// bootstrap saw no saved choice there is nothing to capture yet.
  Future<bool> captureBeforeReset(String saved) async {
    if (read(doubleTapSetting) != saved) return false;
    final pending = _capturing ??= _capture(saved);
    try {
      return await pending &&
          read(legacyDoubleTap) == saved &&
          read(doubleTapSetting) == saved;
    } finally {
      if (identical(pending, _capturing)) _capturing = null;
    }
  }

  Future<bool> _capture(String saved) async {
    try {
      // An earlier attempt might have failed after updating the cache.
      // Check disk before relying on a cached snapshot, including on retry.
      if (_prefs.containsKey(legacyDoubleTap.key)) {
        await _prefs.reload();
        if (read(doubleTapSetting) != saved) return false;
        if (_prefs.containsKey(legacyDoubleTap.key)) {
          return read(legacyDoubleTap) == saved;
        }
      }
      return await _prefs.setString(
        'gesture_double_tap.capture',
        legacyDoubleTap.encode(saved),
      );
    } catch (_) {
      return false;
    }
  }
}
