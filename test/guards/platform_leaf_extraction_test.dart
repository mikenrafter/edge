import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';

// Main adds preference keys and getBoolOrNull, drops obsolete keys and
// masks Polar recovery. The quit tracker also needs acknowledged removal.
const _base = '73f3bd67658704424880f4d3fbe0644563ce4547';
const _removeAcked = '''  static Future<bool> removeAcked(String key) async {
    try {
      return await _sp?.remove(key) ?? false;
    } catch (_) {
      return false;
    }
  }

''';
const _leaves = ['prefs.dart', 'vitals_only.dart'];

void main() {
  test('U26 preserves both complete platform leaf implementations', () {
    for (final name in _leaves) {
      final before = Process.runSync(
        'git', ['show', '$_base:lib/state/$name'], stdoutEncoding: null,
      );
      expect(before.exitCode, 0, reason: '${before.stderr}');
      final moved = File('lib/platform/$name');
      expect(moved.existsSync(), isTrue, reason: 'U26 moves $name intact');
      var bytes = before.stdout as List<int>;
      if (name == 'prefs.dart') {
        final source = utf8.decode(bytes);
        const marker = '  /// Acknowledged presentation-cache write';
        expect(marker.allMatches(source), hasLength(1));
        bytes = utf8.encode(source.replaceFirst(marker, '$_removeAcked$marker'));
      }
      expect(moved.readAsBytesSync(), bytes,
          reason: 'moving ownership must not change cache or mask behavior');
    }
  });

  test('U26 leaves no state facade for lower callers to import', () {
    for (final name in _leaves) {
      expect(File('lib/state/$name').existsSync(), isFalse,
          reason: 'retarget consumers instead of keeping the state detour');
    }
  });
}
