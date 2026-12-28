import 'package:flutter_test/flutter_test.dart';
import '../support/import_rules.dart';

void main() {
  test('R8 a second mutable board is rejected', () async {
    expect(
      (await ImportRules({
        'lib/band/core/band_board.dart':
            'final class BandBoard { BandBoard._(); BandBoard(); } final bandBoard=BandBoard._();',
        'lib/days/core/extra.dart':
            "import '../../band/core/band_board.dart'; final extra = BandBoard();",
      }).violations()),
      isNotEmpty,
    );
  });
  test('R8 defining library must contain exactly one construction', () async {
    expect(
      (await ImportRules({
        'lib/band/core/band_board.dart':
            'final class BandBoard { BandBoard._(); } final first = BandBoard._(); final second = BandBoard._();',
      }).violations()),
      isNotEmpty,
    );
    expect(
      (await ImportRules({
        'lib/band/core/band_board.dart':
            'final class BandBoard { BandBoard._(); } final bandBoard = BandBoard._();',
      }).violations()),
      isEmpty,
    );
  });
}
