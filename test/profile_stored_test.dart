import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/days/core/profile.dart';

void main() {
  test('the stored profile keeps every field it holds', () {
    final p = Profile.fromStored(
        '{"age": 41, "weight_kg": 72.4, "height_cm": 178, "sex": "F", '
        '"resting_hr": 52, "max_hr": 188}');
    expect(p.toMap(), {
      'age': 41,
      'weight_kg': 72.4,
      'height_cm': 178.0,
      'sex': 'f',
      'resting_hr': 52,
      'max_hr': 188,
    });
  });

  // Nothing is guessed for a profile that cannot be read, and a headless sync
  // or a health export does not stop over one.
  for (final (name, raw) in [
    ('nothing stored', null),
    ('an empty text', ''),
    ('text that is not JSON', '{"age": 41'),
    ('JSON that is not a map', '[41]'),
    ('JSON null', 'null'),
    ('a field of the wrong type', '{"age": 41, "weight_kg": "72"}'),
  ]) {
    test('$name reads as an empty profile', () {
      expect(Profile.fromStored(raw).toMap(), isEmpty);
    });
  }
}
