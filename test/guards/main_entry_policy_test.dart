import 'package:flutter_test/flutter_test.dart';

import '../support/main_entry_fixture.dart';

const _root = 'lib/example/reader.dart';
const _caller = 'lib/example/view.dart';

void main() {
  test('undeclared_main_caller_cannot_use_exact_entry', () async {
    final errors = await checkEntries({
      _root: 'class Value {}',
      _caller: "import 'reader.dart';",
      'lib/example/stranger.dart': "import 'reader.dart';",
    });
    expect(errors.map((v) => (v.from, v.to, v.reason)), [
      ('lib/example/stranger.dart', _root, 'undeclared main entry import'),
    ]);
  });
}
