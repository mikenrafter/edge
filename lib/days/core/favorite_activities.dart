// Canonical activity keys in the order the wearer starred them.
import 'dart:convert';

import 'activity_catalogue.dart';

/// Live activity screens only need keys, change notifications and a toggle.
abstract interface class FavoriteActivityKeys {
  List<String> get keys;
  Future<bool> toggle(String key);
  void addListener(void Function() listener);
  void removeListener(void Function() listener);
}

const _maxFavoriteJsonChars = 4096;

List<String> canonicalFavoriteKeys(Iterable<String> keys) {
  final seen = <String>{};
  for (final value in keys) {
    final activity = activityByName(value);
    if (activity != null) seen.add(activity.typeKey);
  }
  return seen.toList();
}

List<String> decodeFavoriteActivities(String raw) {
  if (raw.isEmpty || raw.length > _maxFavoriteJsonChars) return const [];
  try {
    final decoded = jsonDecode(raw);
    if (decoded is! List) return const [];
    return canonicalFavoriteKeys(decoded.whereType<String>());
  } catch (_) {
    return const [];
  }
}

String encodeFavoriteActivities(List<String> keys) => jsonEncode(keys);

/// Toggle [key] in [keys]. Removing drops it in place; adding appends it so
/// earlier favorites keep their slot position.
List<String> toggleFavoriteKey(List<String> keys, String key) {
  final canonical = activityByName(key)?.typeKey;
  if (canonical == null) return keys;
  final current = canonicalFavoriteKeys(keys);
  if (current.contains(canonical)) {
    return [for (final k in current) if (k != canonical) k];
  }
  return [...current, canonical];
}
