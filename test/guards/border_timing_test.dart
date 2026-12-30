import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import '../../tool/borders/timing.dart';

void main() {
  late File file;
  late List<String> messages;
  late int calls;
  late List<String> reports;
  const clean = '{"violations":[]}';

  setUp(() {
    final dir = Directory.systemTemp.createTempSync('border-times-');
    addTearDown(() => dir.deleteSync(recursive: true));
    file = File('${dir.path}/.dart_tool/times.json');
    messages = [];
    reports = [];
    calls = 0;
  });

  Future<int> check(
    List<int> seconds, {
    int unitMicros = Duration.microsecondsPerSecond,
    bool seed = false,
    String model = 'model A',
    int cores = 8,
    Map<String, String> environment = const {},
    int status = 0,
  }) {
    calls = 0;
    messages.clear();
    reports.clear();
    return runTimedCheck(
      seed: seed,
      file: file,
      environment: environment,
      machine: () => machineKey(model, cores),
      log: messages.add,
      write: reports.add,
      launch: (args, diagnostic) async {
        final micros = seconds[calls++] * unitMicros;
        diagnostic(
          '[borders] total=${(micros / 1e6).toStringAsFixed(6)}s live=1s',
        );
        return (status: status, output: clean);
      },
      run: () async => (
        output: clean,
        wall: Duration(microseconds: seconds[calls++] * unitMicros),
        status: status,
      ),
    );
  }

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

  test('both model and logical CPU count identify a machine', () async {
    expect(await check([100, 1, 1, 1], seed: true), 0);
    expect(await check([1], model: 'model B'), 3);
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
        machine: () => machineKey('model A', 8),
        log: messages.add,
        write: reports.add,
        run: () => fail('seeding reused the current Dart process'),
        launch: (args, diagnostic) async {
          launches.add(args);
          final i = launches.length - 1;
          diagnostic('[borders] total=${[900, 2, 4, 12][i]}.000000s live=1s');
          return (
            status: [3, 3, 4, 0][i],
            output: 'Running build hooks...$clean\n',
          );
        },
      );
      expect(result, 0);
      expect(launches, hasLength(4));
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
        machine: () => machineKey('model A', 8),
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
            machine: () => fail('CI looked up the CPU'),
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
        jsonEncode({machineKey('model A', 8): 0}),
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
