import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import '../../tool/borders/timing.dart';
import '../../tool/borders/environment.dart';

String _idle() => '0.00 0.00 0.00 1/100 123';

void main() {
  late File file;
  late File marker;
  late Directory root;
  late List<String> messages;
  late int calls;
  late List<String> reports;
  const clean = '{"violations":[]}';

  setUp(() {
    final dir = Directory.systemTemp.createTempSync('border-times-');
    addTearDown(() => dir.deleteSync(recursive: true));
    root = dir;
    file = File('${dir.path}/times.json');
    File('${dir.path}/pubspec.lock').writeAsStringSync('lock A');
    File('${dir.path}/.dart_tool/package_config.json')
      ..createSync(recursive: true)
      ..writeAsStringSync('{"flutterVersion":"3.41.6"}');
    final cache = analyzerCachePath({}, root: root)!;
    marker = File(p.join(cache, '.full-check'))
      ..createSync(recursive: true)
      ..writeAsStringSync(p.basename(cache));
    messages = [];
    reports = [];
    calls = 0;
  });

  Future<int> check(
    List<int> seconds, {
    int unitMicros = Duration.microsecondsPerSecond,
    bool seed = false,
    String host = 'host A',
    int cores = 8,
    Map<String, String> environment = const {},
    int status = 0,
    void Function()? duringRun,
    void Function()? onReport,
    String? Function() readLoad = _idle,
    bool busyChild = false,
    bool edges = false,
  }) {
    calls = 0;
    messages.clear();
    reports.clear();
    return runTimedCheck(
      seed: seed,
      edges: edges,
      file: file,
      root: root,
      environment: environment,
      machine: () => machineKey(host, cores),
      readLoad: readLoad,
      cores: cores,
      log: messages.add,
      write: (output) {
        onReport?.call();
        reports.add(output);
      },
      launch: (args, diagnostic) async {
        expect(args, edges ? ['--json'] : fullCheckArgs);
        final micros = seconds[calls++] * unitMicros;
        if (busyChild && calls == 4) {
          diagnostic(
            '[borders] busy machine (load 12.5 on 8 cores), not timed',
          );
        }
        diagnostic(
          '[borders] total=${(micros / 1e6).toStringAsFixed(6)}s live=1s',
        );
        return (status: status, output: clean);
      },
      run: () async {
        duringRun?.call();
        return (
          output: clean,
          wall: Duration(microseconds: seconds[calls++] * unitMicros),
          status: status,
        );
      },
    );
  }

  test(
    'ast-grep has an independent local seed without a cache marker',
    () async {
      expect(await check([90, 60, 60, 60], seed: true), 0);
      marker.deleteSync();
      expect(await check([10], edges: true), 3);
      expect(messages.single, contains(edgeSeedCommand));
      expect(await check([12, 9, 10, 11], edges: true, seed: true), 0);
      expect(await check([15], edges: true), 0);
      expect(await check([16], edges: true), 4);
      expect(await check([16], edges: true, readLoad: () => '9'), 0);
      expect(await check([16], edges: true, environment: {'CI': 'true'}), 0);
      expect(marker.existsSync(), isFalse);
      expect((jsonDecode(file.readAsStringSync()) as Map).length, 2);
    },
  );

  test(
    'an unseeded machine still runs the checker and names the command',
    () async {
      expect(await check([1]), 3);
      expect(calls, 1);
      expect(reports, [clean]);
      expect(
        messages.single,
        contains('dart run tool/check_borders.dart --seed'),
      );
      expect(file.existsSync(), isFalse);
    },
  );

  test(
    'three samples set the mean and exactly 1.5 times that mean passes',
    () async {
      expect(await check([90, 2, 4, 12], seed: true), 0);
      expect(calls, 4);
      expect(await check([9]), 0);
      expect(calls, 1);
      expect(await check([10]), 4);
      expect(reports, [clean]);
      expect(messages.single, contains('--seed'));
      expect(messages.single, contains('1.5'));
      expect(await check([8]), 0);
    },
  );

  test(
    'a fractional mean accepts the limit but not one microsecond over',
    () async {
      expect(
        await check([123, 700000, 700000, 700000], unitMicros: 1, seed: true),
        0,
      );
      expect(await check([1050000], unitMicros: 1), 0);
      expect(await check([1050001], unitMicros: 1), 4);
    },
  );

  const cold = 'store was cold, not timed; run again to time it';
  const memory = {'BORDER_ANALYZER_MEMORY_ONLY': '1'};

  for (final busyAtStart in [true, false]) {
    test(
      'busy at ${busyAtStart ? 'start' : 'end'} skips the wall limit',
      () async {
        expect(await check([1, 1, 1, 1], seed: true), 0);
        var samples = 0;
        String load() {
          expect(calls, samples);
          final start = samples++ == 0;
          if (start != busyAtStart) return _idle();
          return start ? '8.25 0.1 0.2 1/99 9' : '{ 8.25 0.1 0.2 }';
        }

        expect(
          await check(
            [100],
            readLoad: load,
            onReport: () => expect(messages, isEmpty),
          ),
          0,
        );
        expect(samples, 2);
        expect(reports, [clean]);
        expect(
          messages.single,
          '[borders] busy machine (load 8.25 on 8 cores), not timed',
        );
      },
    );
  }

  test('at capacity and unreadable load still enforce the limit', () async {
    expect(await check([1, 1, 1, 1], seed: true), 0);
    for (final load in <String? Function()>[
      () => '8.00 17.0 20.0 4/100 99',
      () => '{ 7.99 9.35 12.00 }',
      () => null,
      () => 'invalid',
      () => throw const FileSystemException('denied'),
    ]) {
      expect(await check([10], readLoad: load), 4);
      expect(messages.single, contains('timing regression'));
    }
  });

  test('busy checks need no seed and keep a failing verdict', () async {
    for (final status in [0, 1, 2]) {
      expect(await check([1], status: status, readLoad: () => '9'), status);
      expect(reports, [clean]);
      expect(messages.single, contains('busy machine'));
    }
  });

  test('busy checks preserve verdicts and complete a cold store', () async {
    for (final status in [0, 1, 2]) {
      marker.deleteSync();
      expect(
        await check([100], status: status, readLoad: () => '10.1'),
        status,
      );
      expect(reports, [clean]);
      expect(messages.single, contains('busy machine'));
      expect(marker.existsSync(), status != 2);
    }
  });

  test('busy before any seed launch leaves the previous seed intact', () async {
    expect(await check([1, 1, 1, 1], seed: true), 0);
    final saved = file.readAsBytesSync();
    for (var stop = 0; stop <= 3; stop++) {
      expect(
        await check(
          [1, 2, 3, 4],
          seed: true,
          readLoad: () => calls == stop ? '8.01' : _idle(),
        ),
        3,
      );
      expect(calls, stop);
      expect(messages.last, contains('busy machine'));
      expect(file.readAsBytesSync(), saved);
    }
  });

  test('a busy final child cannot inflate the seed', () async {
    expect(await check([1, 1, 1, 1], seed: true), 0);
    final saved = file.readAsBytesSync();
    expect(await check([1, 1, 1, 100], seed: true, busyChild: true), 3);
    expect(calls, 4);
    expect(file.readAsBytesSync(), saved);
  });

  test('a partial partition is cold until a full report is written', () async {
    expect(await check([10, 1, 1, 1], seed: true), 0);
    marker.deleteSync();
    expect(
      await check([100], onReport: () => expect(marker.existsSync(), isFalse)),
      0,
    );
    expect(reports, [clean]);
    expect(messages.single, contains(cold));
    expect(marker.readAsStringSync(), p.basename(marker.parent.path));
    expect(await check([100]), 4);
  });

  test('a marker from a different key is cold', () async {
    marker.writeAsStringSync('old key');
    expect(await check([100]), 0);
    expect(messages.single, contains(cold));
    expect(marker.readAsStringSync(), p.basename(marker.parent.path));
  });

  test('an explicit cache becomes cold after a repin', () async {
    final fixed = Directory(p.join(root.path, 'fixed'))..createSync();
    final env = {'BORDER_ANALYZER_CACHE': fixed.path};
    expect(await check([10, 1, 1, 1], seed: true, environment: env), 0);
    expect(await check([100], environment: env), 0);
    expect(messages.single, contains(cold));
    expect(await check([100], environment: env), 4);
    File(p.join(root.path, 'pubspec.lock')).writeAsStringSync('lock B');
    expect(await check([100], environment: env), 0);
    expect(messages.single, contains(cold));
    expect(await check([100], environment: env), 4);
  });

  test(
    'a violation completes the store, an error or interrupt does not',
    () async {
      marker.deleteSync();
      await expectLater(
        check([1], duringRun: () => throw StateError('interrupted')),
        throwsStateError,
      );
      expect(marker.existsSync(), isFalse);
      expect(await check([1], status: 2), 2);
      expect(marker.existsSync(), isFalse);
      expect(await check([1], status: 1), 1);
      expect(marker.readAsStringSync(), p.basename(marker.parent.path));
    },
  );

  test('failure to write the marker leaves the verdict intact', () async {
    marker.deleteSync();
    Directory(marker.path).createSync();
    expect(await check([1]), 0);
    expect(reports, [clean]);
    expect(messages, contains(contains('could not write')));
    expect(messages.join(), isNot(contains('run again')));
  });

  final canBypassPermissions =
      Platform.isWindows ||
      Process.runSync('id', ['-u']).stdout.toString().trim() == '0';
  test('a read-only seed directory fails before warm-up', () async {
    final dir = Directory(p.join(root.path, 'readonly'))..createSync();
    file = File(p.join(dir.path, seedName));
    expect(Process.runSync('chmod', ['555', dir.path]).exitCode, 0);
    try {
      expect(await check([10, 1, 1, 1], seed: true), 3);
      expect(calls, 0);
      expect(messages.single, contains('not writable'));
    } finally {
      Process.runSync('chmod', ['755', dir.path]);
    }
  }, skip: canBypassPermissions);

  test(
    'a cold partition skips the limit once, then times against the old seed',
    () async {
      expect(await check([10, 1, 1, 1], seed: true), 0);
      final old = Directory(analyzerCachePath({}, root: root)!);
      final saved = file.readAsStringSync();
      File('${root.path}/pubspec.lock').writeAsStringSync('lock B');
      final current = Directory(analyzerCachePath({}, root: root)!);
      expect(await check([100], duringRun: () => current.createSync()), 0);
      expect(messages.single, contains(cold));
      expect(reports, [clean]);
      expect(current.existsSync(), isTrue);
      expect(old.existsSync(), isFalse);
      expect(file.readAsStringSync(), saved);
      expect(await check([100]), 4);
    },
  );

  test(
    'a new worktree without a seed reports cold before asking for a seed',
    () async {
      final current = Directory(analyzerCachePath({}, root: root)!);
      current.deleteSync(recursive: true);
      expect(await check([100], duringRun: () => current.createSync()), 0);
      expect(messages.single, contains(cold));
      expect(await check([1]), 3);
    },
  );

  test(
    'a memory-only check does not time against a store-backed mean',
    () async {
      expect(await check([10, 1, 1, 1], seed: true), 0);
      expect(await check([100], environment: memory), 0);
      expect(
        messages.single,
        '[borders] memory-only run, not timed against a store-backed seed',
      );
      expect(reports, [clean]);
    },
  );

  test(
    'a warm store needs its own calibration after a memory-only seed',
    () async {
      expect(await check([10, 1, 1, 1], seed: true, environment: memory), 0);
      expect(await check([1]), 3);
      expect(messages.single, contains('--seed'));
      expect(await check([10], environment: memory), 4);
    },
  );

  test('re-seeding shows the previous mean', () async {
    expect(await check([10, 1, 1, 1], seed: true), 0);
    expect(await check([10, 2, 2, 2], seed: true), 0);
    expect(messages.last, contains('was 1.0s'));
  });

  test('local machine uses hostname and logical CPU count', () {
    expect(
      localMachine(),
      machineKey(Platform.localHostname, Platform.numberOfProcessors),
    );
  });

  test('linked worktrees find the same seed outside .dart_tool', () {
    void git(List<String> args) {
      final result = Process.runSync('git', args);
      expect(result.exitCode, 0, reason: result.stderr.toString());
    }

    final repo = Directory('${root.path}/repo');
    final linked = Directory('${root.path}/linked');
    git(['clone', '-q', '--shared', '--no-checkout', '.', repo.path]);
    git([
      '-C',
      repo.path,
      'worktree',
      'add',
      '-q',
      '--detach',
      '--no-checkout',
      linked.path,
      'HEAD',
    ]);
    final shared = File(seedPathFor(repo));
    shared.writeAsStringSync('shared');
    expect(File(seedPathFor(linked)).readAsStringSync(), 'shared');
    expect(shared.parent.path, '${repo.path}/.git');
  });

  test('both host and logical CPU count identify a machine', () async {
    expect(await check([100, 1, 1, 1], seed: true), 0);
    expect(await check([1], host: 'host B'), 3);
    expect(await check([1], cores: 4), 3);
    expect(await check([100, 2, 2, 2], cores: 4, seed: true), 0);
    expect(await check([2]), 4);
    expect(await check([2], cores: 4), 0);
  });

  test(
    'seed excludes the warm-up, launches three fresh checks and reports once',
    () async {
      final launches = <List<String>>[];
      final result = await runTimedCheck(
        seed: true,
        environment: const {},
        file: file,
        root: root,
        machine: () => machineKey('host A', 8),
        readLoad: _idle,
        log: messages.add,
        write: reports.add,
        run: () => fail('seeding reused the current Dart process'),
        launch: (args, diagnostic) async {
          launches.add(args);
          final i = launches.length - 1;
          if (i == 0) diagnostic('[borders] $cold');
          diagnostic('[borders] total=${[900, 2, 4, 12][i]}.000000s live=1s');
          return (
            status: [3, 3, 4, 0][i],
            output: 'Running build hooks...$clean\n',
          );
        },
      );
      expect(result, 0);
      expect(launches, hasLength(4));
      expect(messages, isNot(contains(contains('run again'))));
      for (final args in launches) {
        expect(args, [
          '--lib',
          'lib',
          '--baseline',
          'test/guards/import_baseline.json',
          '--json',
        ]);
      }
      expect(reports, [clean]);
      expect(await check([9]), 0);
      expect(await check([10]), 4);
    },
  );

  test('missing process timing cannot replace a working seed', () async {
    expect(await check([100, 1, 1, 1], seed: true), 0);
    final saved = file.readAsStringSync();
    await expectLater(
      runTimedCheck(
        seed: true,
        environment: const {},
        file: file,
        root: root,
        machine: () => machineKey('host A', 8),
        readLoad: _idle,
        log: messages.add,
        write: reports.add,
        run: () => fail('expected an independent process'),
        launch: (_, _) async => (status: 0, output: clean),
      ),
      throwsFormatException,
    );
    expect(file.readAsStringSync(), saved);
  });

  for (final key in ['CI', 'GITHUB_ACTIONS']) {
    test('$key skips machine lookup, seeding and timing', () async {
      for (final seed in [false, true]) {
        for (final status in [0, 1]) {
          final result = await runTimedCheck(
            seed: seed,
            environment: {key: ''},
            file: file,
            root: root,
            machine: () => fail('CI looked up the CPU'),
            readLoad: () => fail('CI sampled load'),
            log: messages.add,
            write: reports.add,
            launch: (_, _) => fail('CI launched a seed process'),
            run: () async {
              calls++;
              return (
                wall: const Duration(hours: 1),
                status: status,
                output: clean,
              );
            },
          );
          expect(result, status);
        }
      }
      expect(calls, 4);
      expect(file.existsSync(), isFalse);
    });
  }

  test(
    'invalid JSON and invalid averages fail clearly and can be reseeded',
    () async {
      file.parent.createSync();
      for (final invalid in [
        '{',
        '[]',
        jsonEncode({machineKey('host A', 8): 0}),
        '{"x":"fast"}',
      ]) {
        file.writeAsStringSync(invalid);
        expect(await check([1]), 3);
        expect(messages.single, contains('corrupt'));
        expect(messages.single, contains('--seed'));
      }
      expect(await check([100, 1, 1, 1], seed: true), 0);
      expect(await check([1]), 0);
    },
  );

  test(
    'a failed check cannot overwrite a working seed or hide a violation',
    () async {
      expect(await check([100, 1, 1, 1], seed: true), 0);
      final saved = file.readAsStringSync();
      expect(await check([10], seed: true, status: 1), 1);
      expect(file.readAsStringSync(), saved);
      expect(await check([10], status: 1), 1);
    },
  );
}
