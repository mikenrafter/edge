import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../tool/borders/engine.dart' show resolveTarget;

// These callers either have the strings already or own only data. The
// headless widget writer can use the locale controller without a widget tree.
const _removed = {
  'app_localizations': [
    'health/health_import_state',
    'stress/session_effect',
    'ui2/skeleton/async_section',
  ],
  'decimal_text': [
    'ui2/activity/ghost',
    'ui2/activity/share',
    'ui2/profile/phone_import',
    'ui2/profile/profile',
    'ui2/screens/beats',
    'ui2/screens/blood_pressure',
    'ui2/screens/circadian_detail',
    'ui2/screens/rough_night',
    'widget/widget_service',
  ],
  'display_text': [
    'ui2/screens/driver_breakdown',
    'ui2/screens/log_workout',
    'ui2/screens/nutrition_screen',
  ],
  'date_text': [
    'ui2/screens/health_screen',
    'ui2/screens/readiness_detail',
    'ui2/screens/sleep_detail',
  ],
};

Set<String> _targets(String path, String text) => {
  for (final d in parseString(
    content: text,
  ).unit.directives.whereType<NamespaceDirective>())
    for (final uri in [d.uri, ...d.configurations.map((c) => c.uri)])
      resolveTarget(path, uri.stringValue!),
};

void main() {
  test('presentation callers stay off the retired text routes', () {
    final violations = <String>[];
    for (final entry in _removed.entries) {
      final target = 'lib/l10n/${entry.key}.dart';
      for (final name in entry.value) {
        final path = 'lib/$name.dart';
        final source = File(path).readAsStringSync();
        final targets = _targets(path, source);
        if (targets.contains(target)) violations.add('$path -> $target');
        if (entry.key == 'decimal_text') {
          expect(
            targets,
            contains('lib/l10n/locale_controller.dart'),
            reason: path,
          );
        }
        if (name == 'widget/widget_service') {
          expect(source, isNot(contains('BuildContext')));
        }
      }
    }
    expect(violations, isEmpty);
  });

  test('the parser does not own display precision', () {
    List<String> declarations(String name) =>
        parseString(content: File('lib/l10n/$name.dart').readAsStringSync())
            .unit
            .declarations
            .whereType<FunctionDeclaration>()
            .map((d) => d.name.lexeme)
            .toList();
    expect(declarations('decimal_text'), ['parseTypedNumber']);
    expect(
      declarations('locale_controller').where((n) => n == 'displayFixed'),
      hasLength(1),
    );
  });
}
