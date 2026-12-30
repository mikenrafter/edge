import 'package:flutter_test/flutter_test.dart';
import '../support/resolved_fixture.dart';

void main() {
  final pair = {
    'from': 'lib/fresh.dart',
    'to': 'lib/gestures/gestures.dart',
    'kind': 'use',
  };
  final pin = {
    'edges': <String, List<String>>{},
    'uses': [pair],
  };
  Map<String, String> tree(bool used) => {
    'main.dart': "import 'gestures/gestures.dart'; final value=Value();",
    'gestures/gestures.dart': 'class Value { int answer()=>42; }',
    'fresh.dart':
        "import 'main.dart' show value; int val()=>${used ? 'value.answer()' : '0'};",
  };
  test('fourth fresh unlisted gestures type use fails', () async {
    await checkResolvedFixture(tree(true), true);
  });
  test('a private import behind a cycle exposes its owner to a part', () async {
    await checkResolvedFixture(
      {
        'gestures/gestures.dart': 'class Value { int answer()=>42; }',
        'main.dart':
            "import 'bridge.dart'; import 'gestures/gestures.dart'; "
            'final value=Value();',
        'bridge.dart': "import 'main.dart'; final exposed=value;",
        'fresh.dart': "import 'bridge.dart'; part 'part.dart';",
        'part.dart': "part of 'fresh.dart'; int read()=>exposed.answer();",
      },
      true,
      from: 'lib/part.dart',
      to: 'lib/gestures/gestures.dart',
      reason: 'library uses owner module gestures',
    );
  });
  test('active immutable type credit authorizes existing use', () async {
    await checkResolvedFixture(tree(true), false, baseline: pin, pinned: pin);
  });
  test('stale type credit cannot survive removal of use', () async {
    await checkResolvedFixture(
      tree(false),
      true,
      baseline: pin,
      pinned: pin,
      rule: 'baseline-addition',
    );
  });
  test('removing use and credit stays clean', () async {
    await checkResolvedFixture(
      tree(false),
      false,
      baseline: {'edges': <String, List<String>>{}, 'uses': []},
      pinned: pin,
    );
  });
  test('revival without its credit fails', () async {
    await checkResolvedFixture(
      tree(true),
      true,
      baseline: {'edges': <String, List<String>>{}, 'uses': []},
      pinned: pin,
    );
  });
  test('recorded retirement cannot be revived', () async {
    await checkResolvedFixture(
      tree(true),
      true,
      baseline: pin,
      pinned: {
        ...pin,
        'retired': [pair],
      },
      rule: 'baseline-addition',
    );
  });
  test('a baseline cannot invent a new immutable type edge', () async {
    await checkResolvedFixture(
      tree(true),
      true,
      baseline: pin,
      pinned: const [],
      rule: 'baseline-addition',
    );
  });
  test('an active pinned public import credit also covers type uses', () async {
    final imported = {
      'edges': {
        'lib/fresh.dart': ['lib/gestures/gestures.dart'],
      },
    };
    await checkResolvedFixture(
      {
        'fresh.dart':
            "import 'gestures/gestures.dart'; int val()=>Value().answer();",
        'gestures/gestures.dart': 'class Value { int answer()=>42; }',
      },
      false,
      baseline: imported,
      pinned: imported,
    );
  });
  test('a library type credit covers the type use in its part', () async {
    final sources = tree(true);
    sources['fresh.dart'] = "import 'main.dart' show value; part 'added.dart';";
    sources['added.dart'] = "part of 'fresh.dart'; int val()=>value.answer();";
    await checkResolvedFixture(sources, false, baseline: pin, pinned: pin);
  });
}
