import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('all ten catalogues have the same message keys', () {
    final catalogues = <String, Set<String>>{};
    for (final file in Directory('lib/l10n').listSync().whereType<File>()) {
      final match = RegExp(r'^app_(.+)\.arb$').firstMatch(file.uri.pathSegments.last);
      if (match == null) continue;
      final arb = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
      // @ entries describe messages and can differ between locales.
      catalogues[match[1]!] = arb.keys.where((k) => !k.startsWith('@')).toSet();
    }
    expect(catalogues.keys, unorderedEquals([
      'de', 'en', 'es', 'fr', 'hi', 'it', 'pt', 'ru', 'th', 'zh',
    ]));
    final english = catalogues['en']!;
    for (final entry in catalogues.entries) {
      expect(english.difference(entry.value), isEmpty, reason: 'missing in ${entry.key}');
      expect(entry.value.difference(english), isEmpty, reason: 'extra in ${entry.key}');
    }
  });
}
