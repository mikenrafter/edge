import 'package:flutter_test/flutter_test.dart';
import '../support/resolved_fixture.dart';

void main() {
  for (final construction in [
    'typedef Other = BandBoard; final second=Other._();',
    'final BandBoard second = ._();',
    'typedef Alias = BandBoard; final second=(Alias._)();',
    'typedef Alias = BandBoard; final factory=Alias._; final second=factory();',
  ]) {
    test('R20 resolved constructors: $construction', () async {
      await checkResolvedFixture({
        'band/core/band_board.dart':
            'final class BandBoard { BandBoard._(); } final bandBoard=BandBoard._(); $construction',
      }, true);
    });
  }
  test(
    'R20 private constructor use in a part resolves to the same Board',
    () async {
      await checkResolvedFixture({
        'band/core/band_board.dart':
            "part 'extra.dart'; final class BandBoard { BandBoard._(); } final bandBoard=BandBoard._();",
        'band/core/extra.dart':
            "part of 'band_board.dart'; typedef Alias = BandBoard; final second=(Alias._)();",
      }, true);
    },
  );
  test('R20 one resolved canonical initializer passes', () async {
    await checkResolvedFixture({
      'band/core/band_board.dart':
          'final class BandBoard { BandBoard._(); } final bandBoard=BandBoard._();',
    }, false);
  });
}
