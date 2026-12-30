import 'dart:convert';
import 'dart:io';
import 'environment.dart';
import 'gate.dart';

const seedPath = '.dart_tool/borders_timing_seed.json';
const seedCommand = 'dart run tool/check_borders.dart --seed';

String machineKey(String model, int cores) => '$model ($cores logical CPUs)';

String localMachine() {
  String model = '';
  if (Platform.isLinux) {
    final cpu = File('/proc/cpuinfo').readAsStringSync();
    for (final name in ['model name', 'Hardware', 'Processor']) {
      final match = RegExp(
        '^$name[ \\t]*:(.+)',
        multiLine: true,
      ).firstMatch(cpu);
      if (match != null) {
        model = match[1]!.trim();
        break;
      }
    }
  } else if (Platform.isMacOS || Platform.isWindows) {
    final result = Platform.isMacOS
        ? Process.runSync('sysctl', ['-n', 'machdep.cpu.brand_string'])
        : Process.runSync('powershell.exe', [
            '-NoProfile',
            '-Command',
            '(Get-CimInstance Win32_Processor | Select-Object -First 1).Name',
          ]);
    if (result.exitCode == 0) model = (result.stdout as String).trim();
  }
  if (model.isEmpty) {
    throw const FileSystemException('cannot identify CPU model');
  }
  return machineKey(model, Platform.numberOfProcessors);
}

Map<String, num> _averages(File file) {
  if (!file.existsSync()) return {};
  final data = jsonDecode(file.readAsStringSync());
  if (data is! Map<String, dynamic> ||
      data.isEmpty ||
      data.values.any((v) => v is! num || !v.isFinite || v <= 0)) {
    throw const FormatException('invalid timing averages');
  }
  return data.cast<String, num>();
}

void _save(File file, Map<String, num> averages) {
  file.parent.createSync(recursive: true);
  // A cancelled seed must leave the previous calibration usable.
  final temp = file.parent.createTempSync('border-seed-');
  try {
    File('${temp.path}/seed.json')
      ..writeAsStringSync(jsonEncode(averages), flush: true)
      ..renameSync(file.path);
  } finally {
    temp.deleteSync(recursive: true);
  }
}

typedef Measurement = ({Duration wall, int status, String output});

// Use the same stopwatch as an ordinary check. Parent process time also
// includes Dart startup and build hooks, which the local limit excludes.
Future<Measurement> _sample(
  CheckerProcess launch,
  void Function(String) log,
) async {
  final totals = <Duration>[];
  final child = await launch(fullCheckArgs, (line) {
    final match = RegExp(r'^\[borders\] total=(\d+\.\d+)s ').firstMatch(line);
    if (match != null) {
      final seconds = double.parse(match[1]!);
      totals.add(Duration(microseconds: (seconds * 1e6).round()));
    }
    // An old or absent seed is expected during calibration.
    if (!line.endsWith('Run $seedCommand')) log(line);
  });
  final output = withoutHooks(child.output).trim();
  if (child.status == 1 || child.status == 2) {
    return (wall: Duration.zero, status: child.status, output: output);
  }
  // A clean child may have failed only its own timing check.
  if (![0, 3, 4].contains(child.status) ||
      !cleanReport(output) ||
      totals.length != 1 ||
      totals.single <= Duration.zero) {
    throw const FormatException('missing or invalid border seed sample');
  }
  return (wall: totals.single, status: 0, output: output);
}

/// The runner measures only the full check. Never interrupt a verdict to
/// enforce a budget, or let a failing check become a performance baseline.
Future<int> runTimedCheck({
  required bool seed,
  required File file,
  required Map<String, String> environment,
  required String Function() machine,
  required void Function(String) log,
  required Future<Measurement> Function() run,
  required void Function(String) write,
  CheckerProcess launch = launchChecker,
}) async {
  final ci = isCI(environment);
  final calibrating = seed && !ci;
  final count = calibrating ? 3 : 1;
  var total = 0;
  // Sample zero primes the persistent store. Its verdict still matters.
  for (var i = calibrating ? 0 : 1; i <= count; i++) {
    if (calibrating) {
      log(
        i == 0 ? '[borders] seed warm-up' : '[borders] seed sample $i/$count',
      );
    }
    final result = calibrating ? await _sample(launch, log) : await run();
    if (result.status != 0 || i == count) write(result.output);
    if (ci || result.status != 0) return result.status;
    if (i > 0) total += result.wall.inMicroseconds;
  }
  final seconds = total / count / Duration.microsecondsPerSecond;
  int fail(String reason, [int code = 3]) {
    log('[borders] $reason. Run $seedCommand');
    return code;
  }

  try {
    final key = machine();
    Map<String, num> averages;
    try {
      averages = _averages(file);
    } on FormatException {
      if (!seed) return fail('corrupt timing seed in ${file.path}');
      averages = {};
    }
    if (seed) {
      if (seconds <= 0) return fail('invalid timing sample');
      _save(file, averages..[key] = seconds);
      log(
        '[borders] seeded $key mean=${seconds.toStringAsFixed(3)}s in ${file.path}',
      );
      return 0;
    }
    final mean = averages[key];
    if (mean == null) return fail('no timing seed for $key');
    final limit = mean * 1.5;
    final summary =
        'wall=${seconds.toStringAsFixed(3)}s limit=${limit.toStringAsFixed(3)}s (1.5x seed)';
    // Compare in microseconds before converting to seconds so exactly 1.5x
    // passes even when the mean (for example 0.7s) rounds down in binary.
    if (total / 1.5 / Duration.microsecondsPerSecond > mean) {
      return fail('timing regression $summary', 4);
    }
    log('[borders] $summary');
    return 0;
  } on FileSystemException catch (error) {
    return fail('timing seed unavailable (${error.message})');
  } on ProcessException {
    return fail('cannot identify CPU model');
  }
}
