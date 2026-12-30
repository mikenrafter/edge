import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import '../../tool/borders/check.dart';
import '../../tool/borders/resolved.dart';

void main() {
  test(
    'four shards keep parts, namespace identity and board evidence',
    () async {
      final lib = await Directory.systemTemp.createTemp('sharded-border-');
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
      final empty = Inventory({});
      final serial = await resolveDirectory(lib.path);
      final progress = <String>[];
      final parallel = await resolveDirectory(
        lib.path,
        shards: 4,
        report: progress.add,
      );
      expect(progress.single, endsWith('shards=4'));
      expect(parallel['lib/calls.dart']!.libraryPath, 'lib/fresh.dart');
      expect(parallel['lib/calls.dart']!.typeModules, contains('gestures'));
      expect(parallel['lib/band/core/band_board.dart']!.boardErrors, isEmpty);
      expect(
        parallel['lib/band/core/extra.dart']!.boardErrors,
        contains('duplicate BandBoard construction'),
      );
      expect(
        jsonEncode(checkResolved(parallel, empty, empty).toJson()),
        jsonEncode(checkResolved(serial, empty, empty).toJson()),
      );
    },
  );
}
