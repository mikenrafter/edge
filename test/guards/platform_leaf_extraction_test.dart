import 'dart:io';
import 'package:flutter_test/flutter_test.dart';

const _base = '78bbfae1ee1685748f7fbabb91fb1b522fcbcb84';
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
      expect(moved.readAsBytesSync(), before.stdout,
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
