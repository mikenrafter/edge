import 'package:flutter_test/flutter_test.dart';
import '../../tool/borders/timing.dart' as gate;

void main() {
  const clean = '{"violations":[]}\n';
  test('accepts a clean report even after Dart build hooks', () {
    expect(gate.cleanReport(clean), isTrue);
    expect(
      gate.cleanReport('Running build hooks...Running build hooks...$clean'),
      isTrue,
    );
  });

  test('a successful exit alone cannot satisfy the border gate', () {
    for (final text in [
      '',
      '{}',
      '{"violations":null}',
      '{"violations":[{}]}',
      '{"violations":[',
      'noise$clean',
      '$clean$clean',
    ]) {
      expect(gate.cleanReport(text), isFalse, reason: text);
    }
  });
}
