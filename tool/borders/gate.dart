/// Run on a large remote worker with full Git history after pub get and gen-l10n:
/// dart tool/borders/gate.dart
///
/// Time the whole child process, including dart run's startup and build hooks.
library;

import 'dart:async';
import 'dart:io';

Future<void> main() async {
  const budget = Duration(seconds: 120);
  final wall = Stopwatch()..start();
  final child = await Process.start(Platform.resolvedExecutable, [
    'run',
    'tool/check_borders.dart',
    '--lib',
    'lib',
    '--baseline',
    'test/guards/import_baseline.json',
    '--json',
  ], mode: ProcessStartMode.inheritStdio);
  final timeout = Timer(budget - wall.elapsed, () {
    child.kill(ProcessSignal.sigkill);
  });
  final status = await child.exitCode;
  timeout.cancel();
  wall.stop();
  final seconds = (wall.elapsedMicroseconds / 1e6).toStringAsFixed(3);
  stderr.writeln('[borders] wall=${seconds}s budget=${budget.inSeconds}s');
  if (wall.elapsed > budget) {
    stderr.writeln('[borders] wall time exceeded budget');
    exitCode = 124;
  } else {
    exitCode = status;
  }
}
