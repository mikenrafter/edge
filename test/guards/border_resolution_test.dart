import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import '../support/resolved_fixture.dart';
import '../../tool/borders/resolved.dart';

void main() {
  // The directive graph is identical if the call to owner() is removed.
  test('D0 main owner use needs a slice entry even via export', () async {
    await checkResolvedFixture(
      {
        'unknown.dart': "import 'facade.dart'; void f()=>owner();",
        'facade.dart': "export 'days/days.dart';",
        'days/days.dart': 'void owner() {}',
      },
      true,
      rule: 'owner-visibility',
    );
  });

  test(
    'body resolution preserves parts, namespace identity and board evidence',
    () async {
      final lib = await Directory.systemTemp.createTemp('resolved-border-');
      addTearDown(() => lib.delete(recursive: true));
      for (final entry in {
        'gestures/gestures.dart': 'class Value { int answer()=>42; }',
        'main.dart': "import 'gestures/gestures.dart'; final value=Value();",
        'bridge.dart': "export 'main.dart' show value;",
        'fresh.dart': "import 'bridge.dart' show value; part 'calls.dart';",
        'calls.dart': "part of 'fresh.dart'; int read()=>value.answer();",
        'band/core/band_board.dart':
            "part 'extra.dart'; class BandBoard { BandBoard._(); } "
            'final bandBoard=BandBoard._();',
        'band/core/extra.dart':
            "part of 'band_board.dart'; final second=BandBoard._();",
      }.entries) {
        File('${lib.path}/${entry.key}')
          ..createSync(recursive: true)
          ..writeAsStringSync(entry.value);
      }
      final files = await resolveDirectory(lib.path);
      expect(files['lib/calls.dart']!.libraryPath, 'lib/fresh.dart');
      expect(files['lib/calls.dart']!.typeModules, contains('gestures'));
      expect(files['lib/band/core/band_board.dart']!.boardErrors, isEmpty);
      expect(
        files['lib/band/core/extra.dart']!.boardErrors,
        contains('duplicate BandBoard construction'),
      );
    },
  );
}
