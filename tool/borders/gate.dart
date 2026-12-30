/// Optional wall-time gate: dart tool/borders/gate.dart. Set BORDER_WORKER_TYPE
/// to the provisioned machine type. CPU count alone cannot identify the tier.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

bool cleanReport(String text) {
  // dart run can prepend one or more build-hook notices without a newline.
  final json = text.replaceFirst(RegExp(r'^(Running build hooks\.\.\.)+'), '');
  try {
    return switch (jsonDecode(json)) {
      {"violations": []} => true,
      _ => false,
    };
  } on FormatException {
    return false;
  }
}

Future<void> main() async {
  exitCode = 2;
  const budget = Duration(seconds: 120);
  final worker = Platform.environment['BORDER_WORKER_TYPE'] ?? 'unspecified';
  // SIGKILL skips the child’s finally blocks. Give this run its own temp
  // root so cleanup never touches another checker's pin.
  final temp = await Directory.systemTemp.createTemp('border-gate-');
  try {
    final wall = Stopwatch()..start();
    final child = await Process.start(
      Platform.resolvedExecutable,
      [
        'run',
        'tool/check_borders.dart',
        '--lib',
        'lib',
        '--baseline',
        'test/guards/import_baseline.json',
        '--json',
      ],
      environment: {
        for (final key in ['TMPDIR', 'TEMP', 'TMP']) key: temp.path,
      },
    );
    final timeout = Timer(budget - wall.elapsed, () {
      child.kill(ProcessSignal.sigkill);
    });
    final output = StringBuffer();
    final (status, _, _) = await (
      child.exitCode,
      child.stdout.transform(utf8.decoder).forEach((chunk) {
        stdout.write(chunk);
        output.write(chunk);
      }),
      child.stderr.forEach(stderr.add),
    ).wait;
    timeout.cancel();
    wall.stop();
    final seconds = (wall.elapsedMicroseconds / 1e6).toStringAsFixed(3);
    stderr.writeln(
      '[borders] wall=${seconds}s budget=${budget.inSeconds}s '
      'cpus=${Platform.numberOfProcessors} worker=$worker',
    );
    if (wall.elapsed > budget) {
      stderr.writeln('[borders] wall time exceeded budget');
      exitCode = 124;
    } else if (status == 0 && !cleanReport(output.toString())) {
      stderr.writeln('[borders] missing or invalid clean JSON report');
    } else {
      exitCode = status;
    }
  } finally {
    await temp.delete(recursive: true);
  }
}
