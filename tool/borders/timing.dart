import 'dart:convert';
import 'dart:io';
import 'package:path/path.dart' as p;
import 'environment.dart';

const fullCheckArgs = [
  '--lib',
  'lib',
  '--baseline',
  'test/guards/import_baseline.json',
  '--json',
];

// dart run can prepend one or more build-hook notices without a newline.
String withoutHooks(String text) =>
    text.replaceFirst(RegExp(r'^(Running build hooks\.\.\.)+'), '');

bool cleanReport(String text) {
  final json = withoutHooks(text);
  try {
    return switch (jsonDecode(json)) {
      {"violations": []} => true,
      _ => false,
    };
  } on FormatException {
    return false;
  }
}

typedef CheckerProcess =
    Future<({int status, String output})> Function(
      List<String> args,
      void Function(String) diagnostic,
    );

/// Inherit the caller's working directory and analyzer store unchanged.
Future<({int status, String output})> launchChecker(
  List<String> args,
  void Function(String) diagnostic, {
  bool edges = false,
}) async {
  final child = await Process.start(Platform.resolvedExecutable, [
    'run',
    if (edges) 'tool/check_edges.dart' else 'tool/check_borders.dart',
    ...args,
  ]);
  final (status, output, _) = await (
    child.exitCode,
    child.stdout.transform(utf8.decoder).join(),
    child.stderr
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .forEach(diagnostic),
  ).wait;
  return (status: status, output: output);
}

const seedCommand = 'dart run tool/check_borders.dart --seed';
const edgeSeedCommand = 'dart run tool/check_edges.dart --seed';
const seedName = 'borders_timing_seed.json';
const _coldNotice = '[borders] store was cold, not timed; run again to time it';

const _busyPrefix = '[borders] busy machine';

String? _systemLoad() {
  if (Platform.isLinux) return File('/proc/loadavg').readAsStringSync();
  if (Platform.isMacOS) {
    final result = Process.runSync('sysctl', ['-n', 'vm.loadavg']);
    if (result.exitCode == 0) return result.stdout as String;
  }
  return null;
}

String? _busyMachine(String? Function() readLoad, int cores) {
  // Linux starts with the one-minute average. macOS encloses the
  // three averages in braces. Missing load data keeps timing enabled.
  try {
    final text = readLoad();
    if (text == null) return null;
    final first = RegExp(r'^\s*\{?\s*([^\s}]+)').firstMatch(text);
    final load = double.tryParse(first?[1] ?? '');
    if (load == null || !load.isFinite || load <= cores) return null;
    return '$_busyPrefix (load $load on $cores cores)';
  } on IOException {
    return null;
  } on FormatException {
    return null;
  }
}

bool _isWarm(File marker, String? key) {
  try {
    return key != null && marker.readAsStringSync() == key;
  } on FileSystemException {
    return false;
  }
}

String get seedPath => seedPathFor(Directory.current);

String seedPathFor(Directory root) {
  final git = Process.runSync('git', [
    'rev-parse',
    '--path-format=absolute',
    '--git-common-dir',
  ], workingDirectory: root.path);
  if (git.exitCode != 0) {
    throw const FileSystemException('cannot locate the shared Git directory');
  }
  return p.join((git.stdout as String).trimRight(), seedName);
}

String machineKey(String host, int cores) => '$host ($cores logical CPUs)';

String localMachine() =>
    machineKey(Platform.localHostname, Platform.numberOfProcessors);

Map<String, dynamic> _averages(File file) {
  if (!file.existsSync()) return {};
  final data = jsonDecode(file.readAsStringSync());
  if (data is! Map<String, dynamic> ||
      data.isEmpty ||
      data.values.any(
        (v) => switch (v) {
          {'seconds': num mean, 'memoryOnly': bool _} =>
            !mean.isFinite || mean <= 0,
          _ => true,
        },
      )) {
    throw const FormatException('invalid timing averages');
  }
  return data;
}

void _save(File file, Map<String, dynamic> averages) {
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
  void Function(String) log, {
  required bool counted,
  required bool edges,
}) async {
  var busy = false;
  final totals = <Duration>[];
  final child = await launch(edges ? const ['--json'] : fullCheckArgs, (line) {
    final match = RegExp(r'^\[borders\] total=(\d+\.\d+)s ').firstMatch(line);
    if (match != null) {
      final seconds = double.parse(match[1]!);
      totals.add(Duration(microseconds: (seconds * 1e6).round()));
    }
    if (line.startsWith(_busyPrefix)) busy = true;
    // An old or absent seed is expected during calibration.
    if (!line.endsWith('Run ${edges ? edgeSeedCommand : seedCommand}') &&
        line != _coldNotice) {
      log(line);
    }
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
  // A counted child can finish under load even if it started idle.
  if (counted && busy) {
    log('[borders] seed unchanged: a sample ran on a busy machine');
    return (wall: Duration.zero, status: 3, output: output);
  }
  return (wall: totals.single, status: 0, output: output);
}

/// The runner measures only the full check. Never interrupt a verdict to
/// enforce a budget, or let a failing check become a performance baseline.
Future<int> runTimedCheck({
  required bool seed,
  File? file,
  Directory? root,
  required Map<String, String> environment,
  required String Function() machine,
  required void Function(String) log,
  required Future<Measurement> Function() run,
  required void Function(String) write,
  CheckerProcess? launch,
  bool edges = false,
  String? Function() readLoad = _systemLoad,
  int? cores,
}) async {
  final ci = isCI(environment);
  launch ??= (args, diagnostic) =>
      launchChecker(args, diagnostic, edges: edges);
  final calibrating = seed && !ci;
  if (calibrating) {
    try {
      file ??= File(seedPath);
      // Probe the same directory that will stage the atomic seed replacement.
      file.parent.createTempSync('border-seed-').deleteSync();
    } on FileSystemException catch (error) {
      log('[borders] timing seed directory not writable: $error');
      return 3;
    }
  }
  // Fixtures and interrupted checks can create the partition without
  // completing a full check. Each seed child manages its own marker.
  final cache = ci || edges ? null : analyzerCachePath(environment, root: root);
  final marker = cache == null || calibrating
      ? null
      : File(p.join(cache, '.full-check'));
  final storeKey = cache == null ? null : analyzerStoreKey(root: root);
  final cold = marker != null && !_isWarm(marker, storeKey);
  int success() {
    if (cache != null && !environment.containsKey('BORDER_ANALYZER_CACHE')) {
      try {
        pruneOldPartitions(cache);
      } on FileSystemException catch (error) {
        log('[borders] could not prune old summaries: ${error.message}');
      }
    }
    return 0;
  }

  String? busyMachine() =>
      ci ? null : _busyMachine(readLoad, cores ?? Platform.numberOfProcessors);

  final count = calibrating ? 3 : 1;
  var total = 0;
  // Sample zero primes the persistent store. Its verdict still matters.
  for (var i = calibrating ? 0 : 1; i <= count; i++) {
    final before = busyMachine();
    if (calibrating) {
      if (before != null) {
        log('$before, seed unchanged. Retry when the machine is idle.');
        return 3;
      }
      log(
        i == 0 ? '[borders] seed warm-up' : '[borders] seed sample $i/$count',
      );
    }
    final result = calibrating
        ? await _sample(launch, log, counted: i > 0, edges: edges)
        : await run();
    final busy = calibrating ? null : busyMachine() ?? before;
    if (result.status != 0 || i == count) write(result.output);
    if (cold &&
        storeKey != null &&
        (result.status == 0 || result.status == 1)) {
      try {
        marker.writeAsStringSync(storeKey);
        if (busy == null) log(_coldNotice);
      } on FileSystemException catch (error) {
        log('[borders] could not write store marker: $error');
      }
    }
    if (busy != null) log('$busy, not timed');
    if (busy != null || cold) {
      return result.status == 0 ? success() : result.status;
    }
    if (ci || result.status != 0) return result.status;
    if (i > 0) total += result.wall.inMicroseconds;
  }
  final seconds = total / count / Duration.microsecondsPerSecond;
  int fail(String reason, [int code = 3]) {
    log('[borders] $reason. Run ${edges ? edgeSeedCommand : seedCommand}');
    return code;
  }

  try {
    file ??= File(seedPath);
    // A syntax scan has no persistent analyzer summaries. Never let a
    // slower analyzer seed set its budget (or inherit its warm marker).
    final key = edges ? 'ast-grep: ${machine()}' : machine();
    Map<String, dynamic> averages;
    try {
      averages = _averages(file);
    } on FormatException {
      if (!seed) return fail('corrupt timing seed in ${file.path}');
      averages = {};
    }
    final previous = averages[key] as Map?;
    final mean = previous?['seconds'] as num?;
    final memoryOnly = cache == null;
    if (seed) {
      final replaced = mean == null ? '' : ' (was ${mean.toStringAsFixed(1)}s)';
      averages[key] = {'seconds': seconds, 'memoryOnly': memoryOnly};
      _save(file, averages);
      log(
        '[borders] seeded $key mean=${seconds.toStringAsFixed(3)}s$replaced in ${file.path}',
      );
      return success();
    }
    if (mean == null) return fail('no timing seed for $key');
    if (previous!['memoryOnly'] != memoryOnly) {
      // A memory-only run always pays the cold cost. A warm run must not
      // inherit the more generous budget of a memory-only calibration.
      if (!memoryOnly) return fail('no store-backed timing seed for $key');
      log('[borders] memory-only run, not timed against a store-backed seed');
      return 0;
    }
    final limit = mean * 1.5;
    final summary =
        'wall=${seconds.toStringAsFixed(3)}s limit=${limit.toStringAsFixed(3)}s (1.5x seed)';
    // Compare in microseconds before converting to seconds so exactly 1.5x
    // passes even when the mean (for example 0.7s) rounds down in binary.
    if (total / 1.5 / Duration.microsecondsPerSecond > mean) {
      return fail('timing regression $summary', 4);
    }
    log('[borders] $summary');
    return success();
  } on FileSystemException catch (error) {
    return fail('timing seed unavailable (${error.message})');
  }
}
